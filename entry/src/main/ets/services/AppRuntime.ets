import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { connection } from '@kit.NetworkKit';
import { notificationManager } from '@kit.NotificationKit';
import { SCHEMA_VERSION, SYNC_FEATURE_TIME_SESSIONS } from '../common/constants';
import { Logger } from '../common/logger';
import { normalizeServerUrl } from '../common/normalize';
import { isQuietTime } from '../common/recurrence';
import { advanceReviewState, parseReviewState, REVIEW_STATE_KEY, ReviewPrefs, ReviewScope, ReviewState } from '../common/review';
import { AppPrefs } from '../data/prefs/AppPrefs';
import { RdbManager } from '../data/rdb/RdbManager';
import { RecordDao } from '../data/rdb/RecordDao';
import { RecurringDao } from '../data/rdb/RecurringDao';
import { SyncMetaDao } from '../data/rdb/SyncMetaDao';
import { TaskDao } from '../data/rdb/TaskDao';
import { TimeSessionDao } from '../data/rdb/TimeSessionDao';
import { TokenVault } from '../data/secret/TokenVault';
import { ChatEventPayload, ChatMessage } from '../models/chatModels';
import { ChatMessageType, SyncStatusCode } from '../models/kinds';
import { HealthResponse, SyncEventPayload, SyncTaskRow, SyncTimeSessionRow, UserInfo } from '../models/syncModels';
import { AuthService } from './auth/AuthService';
import { ChatService } from './chat/ChatService';
import { ApiClient, ApiError } from './http/ApiClient';
import { MIN_REMINDER_NOTIFICATION_ID } from './reminder/ReminderPlanUtils';
import { ReminderQuotaStatus, ReminderScheduler } from './reminder/ReminderScheduler';
import { SseClient, SseListeners } from './sync/SseClient';
import { SyncEngine, SyncHooks, SyncResult } from './sync/SyncEngine';

export interface RuntimeCallbacks {
  onSyncStatusChange?: (status: SyncStatusCode, serverSeq: number, error?: Error) => void;
  onDataChanged?: () => void;
  onServerCapabilitiesChange?: (chatEnabled: boolean, syncFeatures: string[]) => void;
  onSseStateChange?: (connected: boolean) => void;
  onChatEvent?: (event: ChatEventPayload) => void;
  onAuthRequired?: () => void;
  onReminderQuotaChange?: (status: ReminderQuotaStatus) => void;
  onReminderFired?: (title: string, content: string) => void;
  onReviewDue?: (scope: ReviewScope, key: string) => void;
  onForeground?: () => void;
}

class AccountRuntime {
  readonly db: RdbManager;
  readonly meta: SyncMetaDao;
  readonly tasks: TaskDao;
  readonly recurring: RecurringDao;
  readonly records: RecordDao;
  readonly timeSessions: TimeSessionDao;
  readonly reminders: ReminderScheduler;
  readonly sync: SyncEngine;
  seq = 0;
  targetSeq = 0;
  syncFlight: Promise<SyncResult> | null = null;
  chatFlight: Promise<void> | null = null;
  chatCatchUpAgain = false;
  reminderTimer = -1;
  recoveryTimer = -1;
  recoveryDelay = 1000;

  constructor(context: common.UIAbilityContext, prefs: AppPrefs, api: ApiClient, deviceId: string,
    userId: string, hooks: SyncHooks, onLocalChange: () => void, onQuotaChange: (status: ReminderQuotaStatus) => void,
    onReminderFired: (title: string, content: string) => void,
    onReviewDue: (scope: ReviewScope, key: string) => void) {
    this.db = new RdbManager(context, userId);
    this.meta = new SyncMetaDao(this.db);
    this.tasks = new TaskDao(this.db, this.meta, onLocalChange);
    this.recurring = new RecurringDao(this.db, this.meta, onLocalChange);
    this.records = new RecordDao(this.db, this.meta, onLocalChange);
    this.timeSessions = new TimeSessionDao(this.db, this.meta, onLocalChange);
    this.sync = new SyncEngine(api, this.db, this.tasks, this.recurring, this.records, this.timeSessions, this.meta,
      deviceId, () => prefs.getSnapshot().syncFeatures.includes(SYNC_FEATURE_TIME_SESSIONS), hooks);
    this.reminders = new ReminderScheduler(context, prefs, this.tasks, this.recurring, this.meta, onQuotaChange,
      onReminderFired, onReviewDue);
  }
}

export class AppRuntime {
  private static readonly INSTANCE = new AppRuntime();

  private readonly prefs = new AppPrefs();
  private readonly api = new ApiClient();
  private readonly auth = new AuthService(this.api, this.prefs, new TokenVault(), () => this.handleAuthRequired());
  private readonly chat = new ChatService(this.api);
  private readonly sse = new SseClient(this.api);
  private context: common.UIAbilityContext | null = null;
  private account: AccountRuntime | null = null;
  private netConnection: connection.NetConnection | null = null;
  private callbacks: RuntimeCallbacks = {};
  private lifecycle: Promise<void> = Promise.resolve();
  private ready = false;
  private foreground = true;
  private syncStatus = SyncStatusCode.LOCAL;

  private constructor() {}

  static getInstance(): AppRuntime {
    return AppRuntime.INSTANCE;
  }

  bootstrap(context: common.UIAbilityContext): Promise<void> {
    return this.serialize(async () => {
      if (this.ready) {
        return;
      }
      this.context = context;
      await this.prefs.init(context);
      const settings = this.prefs.getSnapshot();
      this.api.setBaseUrl(settings.serverUrl);
      if (settings.activeUserId.length > 0) {
        await this.openAccount(settings.activeUserId);
      }
      this.ready = true;
      this.observeNetwork();
      this.checkHealth().catch(() => {});
      const account = this.account;
      if (account !== null && this.foreground) {
        this.recover(account);
      } else if (account === null) {
        this.setSyncStatus(SyncStatusCode.LOCAL);
      }
    });
  }

  onForeground(): void {
    this.foreground = true;
    this.observeNetwork();
    const account = this.account;
    if (account !== null) {
      account.reminders.setForeground(true);
      account.recoveryDelay = 1000;
      this.notify(() => this.callbacks.onForeground?.());
      this.recover(account);
      this.checkHealth().catch(() => {});
    }
  }

  onBackground(): void {
    this.foreground = false;
    this.chat.markStreamGap();
    this.sse.disconnect();
    const account = this.account;
    if (account !== null) {
      account.reminders.setForeground(false);
      account.sync.cancelScheduledPush();
      this.cancelRecovery(account);
      account.reminders.reconcile().catch(() => {});
    }
    this.unobserveNetwork();
  }

  async checkHealth(serverUrl: string = this.prefs.getSnapshot().serverUrl): Promise<HealthResponse> {
    const previous = this.prefs.getSnapshot();
    const result = await this.auth.checkHealth(serverUrl);
    const settings = this.prefs.getSnapshot();
    if (normalizeServerUrl(serverUrl) === settings.serverUrl) {
      this.notify(() => this.callbacks.onServerCapabilitiesChange?.(settings.chatEnabled, settings.syncFeatures));
      if (previous.serverUrl === settings.serverUrl && !previous.syncFeatures.includes(SYNC_FEATURE_TIME_SESSIONS) &&
        settings.syncFeatures.includes(SYNC_FEATURE_TIME_SESSIONS)) {
        this.schedulePush();
      }
    }
    return result;
  }

  login(username: string, password: string, serverUrl?: string): Promise<UserInfo> {
    return this.serialize(async (): Promise<UserInfo> => {
      this.requireReady();
      const currentUrl = this.prefs.getSnapshot().serverUrl;
      const normalized = serverUrl === undefined ? currentUrl : normalizeServerUrl(serverUrl);
      if (normalized === null) {
        throw new ApiError(0, 'invalid_server_url', '服务器地址无效');
      }
      const health = await this.checkHealth(normalized);
      if (health.schemaVersion !== SCHEMA_VERSION) {
        throw new ApiError(0, 'unsupported_schema', `不支持服务器同步架构 ${health.schemaVersion}`);
      }
      await this.closeAccount();
      await this.auth.logout();
      this.setSyncStatus(SyncStatusCode.LOCAL);
      await this.prefs.setServerUrl(normalized);
      await this.prefs.setServerCapabilities(normalized, health.chatEnabled === true, health.syncFeatures ?? []);
      const settings = this.prefs.getSnapshot();
      this.notify(() => this.callbacks.onServerCapabilitiesChange?.(settings.chatEnabled, settings.syncFeatures));
      const user = await this.auth.login(username, password);
      try {
        await this.openAccount(user.id);
      } catch (error) {
        await this.auth.logout();
        throw error as Error;
      }
      const account = this.account;
      if (account !== null && this.foreground) {
        this.recover(account);
      }
      return user;
    });
  }

  logout(): Promise<void> {
    return this.serialize(async () => {
      this.requireReady();
      try {
        await this.closeAccount();
      } finally {
        try {
          await this.auth.logout();
        } finally {
          this.setSyncStatus(SyncStatusCode.LOCAL);
          this.notify(() => this.callbacks.onDataChanged?.());
        }
      }
    });
  }

  async syncNow(): Promise<SyncResult> {
    return this.requestSync(this.requireAccount());
  }

  schedulePush(): void {
    if (this.foreground) {
      this.account?.sync.schedulePush();
    }
  }

  async reconcileReminders(): Promise<ReminderQuotaStatus> {
    return this.requireAccount().reminders.reconcile();
  }

  setCallbacks(callbacks: RuntimeCallbacks): void {
    this.callbacks = callbacks;
    const seq = this.account?.seq ?? 0;
    this.notify(() => callbacks.onSyncStatusChange?.(this.syncStatus, seq));
    this.notify(() => callbacks.onSseStateChange?.(this.sse.isConnected()));
    const status = this.account?.reminders.getStatus();
    if (status !== undefined) {
      this.notify(() => callbacks.onReminderQuotaChange?.(status));
    }
  }

  listTimeSessions(): Promise<SyncTimeSessionRow[]> {
    return this.requireAccount().timeSessions.listActive();
  }

  setTaskQuadrant(id: string, priority: number, urgent: boolean): Promise<SyncTaskRow | null> {
    return this.requireAccount().tasks.setQuadrant(id, priority, urgent);
  }

  getReviewPrefs(): ReviewPrefs {
    return this.prefs.getSnapshot().reviewPrefs;
  }

  async saveReviewPrefs(prefs: ReviewPrefs): Promise<void> {
    await this.prefs.setReviewPrefs(prefs);
    await this.account?.reminders.reconcile();
  }

  async getReviewState(): Promise<ReviewState> {
    return parseReviewState(await this.requireAccount().meta.getMeta(REVIEW_STATE_KEY));
  }

  async markReviewShown(scope: ReviewScope, key: string): Promise<ReviewState> {
    const account = this.requireAccount();
    const state = await account.db.transaction(async (tx: relationalStore.Transaction): Promise<ReviewState> => {
      const old = parseReviewState(await account.meta.getMeta(REVIEW_STATE_KEY, tx));
      const updated = advanceReviewState(old, scope, key);
      if (updated !== old) {
        await account.meta.setMeta(REVIEW_STATE_KEY, JSON.stringify(updated), tx);
      }
      return updated;
    });
    if (this.account === account) {
      await account.reminders.reconcile();
    }
    return state;
  }

  isForeground(): boolean {
    return this.foreground;
  }

  getPrefs(): AppPrefs {
    return this.prefs;
  }

  getAuthService(): AuthService {
    return this.auth;
  }

  getChatService(): ChatService {
    return this.chat;
  }

  getTaskDao(): TaskDao {
    return this.requireAccount().tasks;
  }

  getRecurringDao(): RecurringDao {
    return this.requireAccount().recurring;
  }

  getRecordDao(): RecordDao {
    return this.requireAccount().records;
  }

  getSyncMetaDao(): SyncMetaDao {
    return this.requireAccount().meta;
  }

  getReminderScheduler(): ReminderScheduler {
    return this.requireAccount().reminders;
  }

  isReady(): boolean {
    return this.ready;
  }

  private async openAccount(userId: string): Promise<void> {
    const context = this.context;
    if (context === null) {
      throw new Error('运行时尚未初始化');
    }
    const settings = this.prefs.getSnapshot();
    const hooks: SyncHooks = {
      onStart: () => {
        if (this.account === account) {
          this.setSyncStatus(SyncStatusCode.SYNCING);
        }
      },
      onApplied: () => {
        if (this.account === account) {
          this.dataChanged(account);
        }
      },
      onFinish: (result: SyncResult) => this.finishSync(account, result),
      onError: (error: Error) => {
        if (this.account === account && this.syncStatus !== SyncStatusCode.AUTH_REQUIRED) {
          this.setSyncStatus(SyncStatusCode.OFFLINE, error);
          this.retryRecovery(account, error);
        }
      }
    };
    const account = new AccountRuntime(context, this.prefs, this.api, settings.deviceId, userId, hooks, () => {
      if (this.account === account) {
        this.dataChanged(account);
        this.schedulePush();
      }
    }, (status: ReminderQuotaStatus) => {
      if (this.account === account) {
        this.notify(() => this.callbacks.onReminderQuotaChange?.(status));
      }
    }, (title: string, content: string) => {
      if (this.account === account && this.foreground) {
        this.notify(() => this.callbacks.onReminderFired?.(title, content));
      }
    }, (scope: ReviewScope, key: string) => {
      if (this.account === account && this.foreground) {
        this.notify(() => this.callbacks.onReviewDue?.(scope, key));
      }
    });
    await account.db.open();
    try {
      account.seq = await account.meta.getServerSeq();
    } catch (error) {
      await account.db.close();
      throw error as Error;
    }
    this.account = account;
    account.reminders.setForeground(this.foreground);
    this.queueReminders(account);
    this.notify(() => this.callbacks.onDataChanged?.());
  }

  private async closeAccount(): Promise<void> {
    const account = this.account;
    this.account = null;
    this.sse.disconnect();
    this.chat.setActiveConversation(null);
    if (account === null) {
      return;
    }
    account.reminders.setForeground(false);
    account.sync.stop();
    this.cancelRecovery(account);
    if (account.reminderTimer >= 0) {
      clearTimeout(account.reminderTimer);
      account.reminderTimer = -1;
    }
    try {
      await account.reminders.cancelAll();
    } finally {
      await account.db.close();
    }
  }

  private recover(account: AccountRuntime): void {
    if (this.account !== account || !this.foreground) {
      return;
    }
    this.cancelRecovery(account);
    this.connectEvents(account);
    this.requestSync(account).catch(() => {});
    this.catchUpChat(account);
    this.queueReminders(account);
  }

  private connectEvents(account: AccountRuntime): void {
    const settings = this.prefs.getSnapshot();
    const listeners: SseListeners = {
      onStateChange: (connected: boolean) => {
        this.notify(() => this.callbacks.onSseStateChange?.(connected));
        if (connected && this.account === account) {
          this.requestSync(account).catch(() => {});
          this.catchUpChat(account);
        } else if (!connected) {
          this.chat.markStreamGap();
        }
      },
      onSyncEvent: (event: SyncEventPayload) => {
        if (this.account === account && event.deviceId !== settings.deviceId && event.serverSeq > account.seq) {
          account.targetSeq = Math.max(account.targetSeq, event.serverSeq);
          this.requestSync(account).catch(() => {});
        }
      },
      onResync: () => {
        if (this.account === account) {
          account.sync.syncNow().catch(() => {});
          this.chat.markStreamGap();
          this.catchUpChat(account);
        }
      },
      onChatEvent: (data: string) => {
        if (this.account === account && this.prefs.getSnapshot().chatEnabled) {
          const event = this.chat.parseEvent(data);
          if (event !== null && this.chat.recordEvent(event)) {
            this.notify(() => this.callbacks.onChatEvent?.(event));
            this.publishChatNotification(account, event).catch(() => {});
          }
        }
      }
    };
    this.sse.connect(listeners);
  }

  private requestSync(account: AccountRuntime): Promise<SyncResult> {
    if (account.syncFlight !== null) {
      return account.syncFlight;
    }
    const flight = account.sync.syncNow();
    account.syncFlight = flight;
    flight.then((result: SyncResult) => {
      account.syncFlight = null;
      if (this.account === account && this.foreground && account.targetSeq > result.serverSeq) {
        this.requestSync(account).catch(() => {});
      }
    }, () => {
      account.syncFlight = null;
    });
    return flight;
  }

  private finishSync(account: AccountRuntime, result: SyncResult): void {
    if (this.account === account) {
      account.seq = result.serverSeq;
      this.setSyncStatus(SyncStatusCode.CONNECTED);
    }
  }

  private catchUpChat(account: AccountRuntime): void {
    if (this.account !== account || !this.foreground || !this.prefs.getSnapshot().chatEnabled) {
      return;
    }
    if (account.chatFlight !== null) {
      account.chatCatchUpAgain = true;
      return;
    }
    const flight = this.chat.catchUpActiveConversation((message: ChatMessage): boolean => {
      if (this.account !== account || !this.foreground) {
        return false;
      }
      const event: ChatEventPayload = { type: 'message_created', conversationId: message.conversationId,
        message: message };
      this.notify(() => this.callbacks.onChatEvent?.(event));
      return true;
    }, this.sse.isConnected());
    account.chatFlight = flight;
    const finish = (): void => {
      account.chatFlight = null;
      if (account.chatCatchUpAgain) {
        account.chatCatchUpAgain = false;
        this.catchUpChat(account);
      }
    };
    flight.then(finish, (error: Error) => {
      finish();
      this.retryRecovery(account, error);
    });
  }

  private retryRecovery(account: AccountRuntime, error: Error): void {
    if (this.account !== account || !this.foreground || account.recoveryTimer >= 0 ||
      !(error instanceof ApiError) || (error.code !== 'network_error' && error.statusCode < 500 &&
      error.statusCode !== 429)) {
      return;
    }
    account.recoveryTimer = setTimeout(() => {
      account.recoveryTimer = -1;
      this.recover(account);
    }, account.recoveryDelay);
    account.recoveryDelay = Math.min(30000, account.recoveryDelay * 2);
  }

  private cancelRecovery(account: AccountRuntime): void {
    if (account.recoveryTimer >= 0) {
      clearTimeout(account.recoveryTimer);
      account.recoveryTimer = -1;
    }
  }

  private async publishChatNotification(account: AccountRuntime, event: ChatEventPayload): Promise<void> {
    const message = event.message;
    const settings = this.prefs.getSnapshot();
    if (!this.foreground || this.account !== account || event.type !== 'message_created' ||
      message === undefined || message.msgType !== ChatMessageType.TEXT || message.senderId === settings.activeUserId ||
      event.muted || !settings.chatNotificationEnabled ||
      (settings.quietEnabled && isQuietTime(settings.quietStart, settings.quietEnd))) {
      return;
    }
    if (!await notificationManager.isNotificationEnabled() || this.account !== account || !this.foreground) {
      return;
    }
    const content: notificationManager.NotificationContent = {
      notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
      normal: { title: event.conversationName || '轻醒 · 聊天', text: '收到一条新消息' }
    };
    const request: notificationManager.NotificationRequest = {
      id: message.id % MIN_REMINDER_NOTIFICATION_ID,
      label: `chat:${message.id}`,
      appMessageId: `chat:${settings.activeUserId}:${message.id}`,
      notificationSlotType: settings.chatSoundEnabled ? notificationManager.SlotType.SOCIAL_COMMUNICATION :
        notificationManager.SlotType.CONTENT_INFORMATION,
      content: content
    };
    await notificationManager.publish(request);
  }

  private dataChanged(account: AccountRuntime): void {
    this.notify(() => this.callbacks.onDataChanged?.());
    this.queueReminders(account);
  }

  private queueReminders(account: AccountRuntime): void {
    if (account.reminderTimer >= 0) {
      return;
    }
    account.reminderTimer = setTimeout(() => {
      account.reminderTimer = -1;
      if (this.account === account) {
        account.reminders.reconcile().catch(() => {});
      }
    }, 200);
  }

  private observeNetwork(): void {
    if (!this.ready || !this.foreground || this.netConnection !== null) {
      return;
    }
    try {
      const monitor = connection.createNetConnection();
      this.netConnection = monitor;
      monitor.on('netAvailable', () => {
        const account = this.account;
        if (this.netConnection === monitor && this.foreground && account !== null) {
          if (!this.sse.isConnected()) {
            this.sse.disconnect();
          }
          account.recoveryDelay = 1000;
          this.recover(account);
        }
      });
      monitor.on('netUnavailable', () => {
        if (this.netConnection === monitor && this.foreground && this.account !== null) {
          this.setSyncStatus(SyncStatusCode.OFFLINE);
        }
      });
      monitor.register((error: BusinessError) => {
        if (error && this.netConnection === monitor) {
          this.netConnection = null;
          Logger.warn('AppRuntime', '网络状态监听注册失败');
        }
      });
    } catch (error) {
      this.netConnection = null;
      Logger.warn('AppRuntime', '网络状态监听不可用');
    }
  }

  private unobserveNetwork(): void {
    const monitor = this.netConnection;
    this.netConnection = null;
    try {
      monitor?.unregister(() => {});
    } catch (error) {
      Logger.warn('AppRuntime', '网络状态监听注销失败');
    }
  }

  private handleAuthRequired(): void {
    const account = this.account;
    this.setSyncStatus(SyncStatusCode.AUTH_REQUIRED);
    this.sse.disconnect();
    this.notify(() => this.callbacks.onAuthRequired?.());
    this.serialize(async () => {
      if (this.account === account && this.prefs.getSnapshot().activeUserId.length === 0) {
        await this.closeAccount();
        this.notify(() => this.callbacks.onDataChanged?.());
      }
    }).catch(() => {});
  }

  private setSyncStatus(status: SyncStatusCode, error?: Error): void {
    this.syncStatus = status;
    const seq = this.account?.seq ?? 0;
    this.notify(() => this.callbacks.onSyncStatusChange?.(status, seq, error));
  }

  private serialize<T>(operation: () => Promise<T>): Promise<T> {
    const result = this.lifecycle.then(operation);
    this.lifecycle = result.then(() => {}, () => {});
    return result;
  }

  private requireReady(): void {
    if (!this.ready) {
      throw new Error('运行时尚未初始化');
    }
  }

  private requireAccount(): AccountRuntime {
    if (this.account === null) {
      throw new ApiError(401, 'auth_required', '请登录后访问本地账号数据');
    }
    return this.account;
  }

  private notify(callback: () => void): void {
    try {
      callback();
    } catch (error) {
      Logger.warn('AppRuntime', '运行时回调执行失败');
    }
  }
}
