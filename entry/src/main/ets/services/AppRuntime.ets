import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { connection } from '@kit.NetworkKit';
import { notificationManager } from '@kit.NotificationKit';
import { chatFileDownload } from '../common/chatFiles';
import {
  ActiveNotificationMeta, chatNotificationGroupName, chatNotificationId, ChatNotificationKey, chatNotificationLabel,
  ChatNotificationTracker, dedupeNotificationKeys, fitNotificationPictureSize, formatChatNotificationText,
  matchAllChatNotifications, matchChatNotificationByMessageId, matchChatNotificationsForConversation,
  shouldAttachNotificationPicture
} from '../common/chatNotification';
import { isMissedCallFor } from '../common/chatCall';
import { INVENTORY_TODO_TAG, SCHEMA_VERSION, SYNC_FEATURE_TIME_SESSIONS } from '../common/constants';
import { inventoryTodoDue, inventoryTodoId, todayYmd, unicodePrefix } from '../common/inventoryLogic';
import { Logger } from '../common/logger';
import { normalizeServerUrl } from '../common/normalize';
import { buildTargetUri } from '../common/notificationTarget';
import { isQuietTime } from '../common/recurrence';
import { advanceReviewState, parseReviewState, REVIEW_STATE_KEY, ReviewPrefs, ReviewScope, ReviewState } from '../common/review';
import { formatDateTime, now } from '../common/time';
import { AppPrefs } from '../data/prefs/AppPrefs';
import { RdbManager } from '../data/rdb/RdbManager';
import { RecordDao } from '../data/rdb/RecordDao';
import { RecurringDao } from '../data/rdb/RecurringDao';
import { SyncMetaDao } from '../data/rdb/SyncMetaDao';
import { TaskDao } from '../data/rdb/TaskDao';
import { TimeSessionDao } from '../data/rdb/TimeSessionDao';
import { TokenVault } from '../data/secret/TokenVault';
import { ChatConversationSummary, ChatEventPayload, ChatFileLimits, ChatMessage } from '../models/chatModels';
import { DriveEventPayload } from '../models/driveModels';
import { FamilyBoardData, FamilyEventPayload } from '../models/familyModels';
import { InventoryEventPayload, InventoryTodoRequest, InventoryTodoResult } from '../models/inventoryModels';
import { ChatMessageType, isAttachmentMessageType, SyncStatusCode, TaskStatus } from '../models/kinds';
import {
  HealthResponse, QrLoginActionResponse, QrLoginScanInfo, SessionInfo, SyncEventPayload, SyncTaskRow,
  SyncTimeSessionRow, UserInfo
} from '../models/syncModels';
import { AuthService } from './auth/AuthService';
import { ChatAvatarManager } from './chat/ChatAvatarManager';
import { DriveService } from './drive/DriveService';
import { ChatFileManager } from './chat/ChatFileManager';
import { ChatService } from './chat/ChatService';
import { ApiClient, ApiError } from './http/ApiClient';
import { ReadingEventPayload } from '../models/readingModels';
import { ReadingCacheManager } from './reading/ReadingCacheManager';
import { ReadingCoverManager } from './reading/ReadingCoverManager';
import { ReadingService } from './reading/ReadingService';
import { InventoryCacheManager } from './inventory/InventoryCacheManager';
import { InventoryPhotoManager } from './inventory/InventoryPhotoManager';
import { InventoryService } from './inventory/InventoryService';
import { FamilyCacheManager } from './family/FamilyCacheManager';
import { FamilyService } from './family/FamilyService';
import { createNotificationWantAgent } from './reminder/NotificationWantAgent';
import { ReminderQuotaStatus, ReminderScheduler } from './reminder/ReminderScheduler';
import { SseClient, SseListeners } from './sync/SseClient';
import { SyncEngine, SyncHooks, SyncResult } from './sync/SyncEngine';
import { WorkbenchService } from './workbench/WorkbenchService';

const SYNC_RETRY_MIN_SECONDS = 5;
const SYNC_RETRY_MAX_SECONDS = 60;
const NOTIFICATION_WANT_URI_KEY = 'ohos.notificationManager.wantUri';

export interface RuntimeCallbacks {
  onSyncStatusChange?: (status: SyncStatusCode, serverSeq: number, error?: Error) => void;
  onDataChanged?: () => void;
  onServerCapabilitiesChange?: (chatEnabled: boolean, syncFeatures: string[], chatFeatures: string[],
    chatFileLimits: ChatFileLimits, authFeatures: string[], workbenchFeatures: string[], inventoryFeatures: string[],
    inventoryPhotoMaxBytes: number | null, readingFeatures: string[], familyFeatures: string[]) => void;
  onDriveEvent?: (event: DriveEventPayload | null) => void;
  onReadingEvent?: (event: ReadingEventPayload | null) => void;
  onInventoryEvent?: (event: InventoryEventPayload | null) => void;
  onFamilyEvent?: (event: FamilyEventPayload | null) => void;
  onWorkbenchChanged?: () => void;
  onRecoveryStatusChange?: (reason: string, retryInSeconds: number) => void;
  onSseStateChange?: (connected: boolean) => void;
  onChatEvent?: (event: ChatEventPayload) => void;
  onChatReconnect?: () => void;
  onChatAccountClosed?: () => void;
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
  syncAgain = false;
  chatFlight: Promise<void> | null = null;
  readonly chatNotificationPublications = new Set<Promise<void>>();
  chatCatchUpAgain = false;
  chatRetryTimer = -1;
  reminderTimer = -1;
  recoveryTimer = -1;
  recoveryDelay = SYNC_RETRY_MIN_SECONDS;
  retryDeadline = 0;

  constructor(context: common.UIAbilityContext, prefs: AppPrefs, api: ApiClient, deviceId: string,
    userId: string, hooks: SyncHooks, onLocalChange: () => void, onQuotaChange: (status: ReminderQuotaStatus) => void,
    onReminderFired: (title: string, content: string) => void,
    onReviewDue: (scope: ReviewScope, key: string) => void,
    getFamilyBoards: () => FamilyBoardData[]) {
    this.db = new RdbManager(context, userId);
    this.meta = new SyncMetaDao(this.db);
    this.tasks = new TaskDao(this.db, this.meta, onLocalChange);
    this.recurring = new RecurringDao(this.db, this.meta, onLocalChange);
    this.records = new RecordDao(this.db, this.meta, onLocalChange);
    this.timeSessions = new TimeSessionDao(this.db, this.meta, onLocalChange);
    this.sync = new SyncEngine(api, this.db, this.tasks, this.recurring, this.records, this.timeSessions, this.meta,
      deviceId, () => prefs.getSnapshot().syncFeatures.includes(SYNC_FEATURE_TIME_SESSIONS), hooks);
    this.reminders = new ReminderScheduler(context, prefs, this.tasks, this.recurring, this.records, this.meta,
      onQuotaChange, onReminderFired, onReviewDue, getFamilyBoards);
  }
}

export interface DriveRuntime {
  hasActiveAccount(): boolean;
  getPrefs(): AppPrefs;
  getDriveService(): DriveService;
  getChatFileManager(): ChatFileManager;
}

export class AppRuntime implements DriveRuntime {
  private static readonly INSTANCE = new AppRuntime();

  private readonly prefs = new AppPrefs();
  private readonly api = new ApiClient();
  private readonly auth = new AuthService(this.api, this.prefs, new TokenVault(), () => this.handleAuthRequired());
  private readonly chat = new ChatService(this.api);
  private readonly workbench = new WorkbenchService(this.api);
  private readonly reading = new ReadingService(this.api);
  private readonly readingCovers = new ReadingCoverManager(this.reading);
  private readonly readingCache = new ReadingCacheManager();
  private readonly inventory = new InventoryService(this.api);
  private readonly inventoryPhotos = new InventoryPhotoManager(this.inventory);
  private readonly inventoryCache = new InventoryCacheManager();
  private readonly family = new FamilyService(this.api);
  private readonly familyCache = new FamilyCacheManager();
  private familyBoardsProvider: () => FamilyBoardData[] = (): FamilyBoardData[] => [];
  private readonly chatAvatars = new ChatAvatarManager(this.chat);
  private readonly drive = new DriveService(this.api);
  private readonly chatFiles = new ChatFileManager(this.chat, this.drive);
  private readonly chatNotifications = new ChatNotificationTracker();
  private readonly sse = new SseClient(this.api);
  private context: common.UIAbilityContext | null = null;
  private account: AccountRuntime | null = null;
  private netConnection: connection.NetConnection | null = null;
  private callbacks: RuntimeCallbacks = {};
  private lifecycle: Promise<void> = Promise.resolve();
  private ready = false;
  private foreground = true;
  private needsNotificationReconcile = false;
  private syncStatus = SyncStatusCode.LOCAL;
  private syncOfflineReason = '';
  private sseOfflineReason = '';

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
      this.chatFiles.init(context.cacheDir);
      this.chatAvatars.init(context.cacheDir);
      this.readingCovers.init(context.cacheDir);
      this.readingCache.init(context.cacheDir);
      this.inventoryPhotos.init(context.cacheDir);
      this.inventoryCache.init(context.cacheDir);
      this.familyCache.init(context.cacheDir);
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
    this.needsNotificationReconcile = true;
    const activeChatId = this.chatNotifications.getActiveConversationId();
    if (activeChatId.length > 0) {
      this.clearChatNotifications(activeChatId).catch(() => {});
    }
    this.observeNetwork();
    const account = this.account;
    if (account !== null) {
      account.reminders.setForeground(true);
      this.notify(() => this.callbacks.onForeground?.());
      this.reconnectNow();
      this.checkHealth().catch(() => {});
    }
  }

  onBackground(): void {
    this.foreground = false;
    this.sse.disconnect();
    const account = this.account;
    if (account !== null) {
      account.reminders.setForeground(false);
      account.sync.cancelScheduledPush();
      this.cancelRecovery(account);
      this.cancelChatRetry(account);
      account.reminders.reconcile().catch(() => {});
    }
    this.unobserveNetwork();
  }

  async checkHealth(serverUrl: string = this.prefs.getSnapshot().serverUrl): Promise<HealthResponse> {
    const previous = this.prefs.getSnapshot();
    const result = await this.auth.checkHealth(serverUrl);
    const settings = this.prefs.getSnapshot();
    if (normalizeServerUrl(serverUrl) === settings.serverUrl) {
      this.notify(() => this.callbacks.onServerCapabilitiesChange?.(settings.chatEnabled, settings.syncFeatures,
        settings.chatFeatures, settings.chatFileLimits, settings.authFeatures, settings.workbenchFeatures,
        settings.inventoryFeatures, settings.inventoryPhotoMaxBytes, settings.readingFeatures,
        settings.familyFeatures));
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
      await this.prefs.setServerCapabilities(normalized, health.chatEnabled === true, health.syncFeatures ?? [],
        health.chatFeatures ?? [], health.chatFileLimits ?? undefined, health.authFeatures, health.workbenchFeatures,
        health.inventoryFeatures, health.inventoryPhotoMaxBytes, health.readingFeatures, health.familyFeatures);
      const settings = this.prefs.getSnapshot();
      this.notify(() => this.callbacks.onServerCapabilitiesChange?.(settings.chatEnabled, settings.syncFeatures,
        settings.chatFeatures, settings.chatFileLimits, settings.authFeatures, settings.workbenchFeatures,
        settings.inventoryFeatures, settings.inventoryPhotoMaxBytes, settings.readingFeatures,
        settings.familyFeatures));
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
    const account = this.requireAccount();
    this.cancelRecovery(account);
    return this.requestSync(account);
  }

  reconnectNow(): void {
    const account = this.account;
    if (account === null || !this.foreground || this.syncStatus === SyncStatusCode.AUTH_REQUIRED) {
      return;
    }
    if (!this.sse.isConnected()) {
      this.sse.disconnect();
    }
    account.recoveryDelay = SYNC_RETRY_MIN_SECONDS;
    this.recover(account);
  }

  schedulePush(): void {
    if (this.foreground && this.account?.retryDeadline === 0) {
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
    this.publishRecoveryStatus();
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

  setTaskPriority(id: string, priority: number): Promise<SyncTaskRow | null> {
    return this.requireAccount().tasks.setPriority(id, priority);
  }

  setTaskUrgent(id: string, urgent: boolean): Promise<SyncTaskRow | null> {
    return this.requireAccount().tasks.setUrgent(id, urgent);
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

  hasActiveAccount(): boolean {
    return this.account !== null && this.syncStatus !== SyncStatusCode.AUTH_REQUIRED;
  }

  getWorkbenchService(): WorkbenchService {
    return this.workbench;
  }

  getReadingService(): ReadingService {
    return this.reading;
  }

  getReadingCoverManager(): ReadingCoverManager {
    return this.readingCovers;
  }

  getReadingCacheManager(): ReadingCacheManager {
    return this.readingCache;
  }

  getInventoryService(): InventoryService {
    return this.inventory;
  }

  getInventoryPhotoManager(): InventoryPhotoManager {
    return this.inventoryPhotos;
  }

  getInventoryCacheManager(): InventoryCacheManager {
    return this.inventoryCache;
  }

  getFamilyService(): FamilyService {
    return this.family;
  }

  getFamilyCacheManager(): FamilyCacheManager {
    return this.familyCache;
  }

  setFamilyBoardsProvider(provider: () => FamilyBoardData[]): void {
    this.familyBoardsProvider = provider;
  }

  async getInventoryTodoStates(requests: ReadonlyArray<InventoryTodoRequest>): Promise<Record<string, 'none' | 'active' | 'done'>> {
    const result: Record<string, 'none' | 'active' | 'done'> = {};
    const account = this.account;
    if (account === null) {
      return result;
    }
    const ref = now();
    for (const req of requests) {
      const dateStr = req.date ?? todayYmd(ref);
      const key = `${req.itemId}:${req.kind}:${dateStr}`;
      const taskId = inventoryTodoId(req.itemId, req.kind, dateStr);
      const row = await account.tasks.getById(taskId);
      if (row === null) {
        result[key] = 'none';
      } else if (row.deletedAt === null && row.status === TaskStatus.PENDING) {
        result[key] = 'active';
      } else {
        result[key] = 'done';
      }
    }
    return result;
  }

  async createInventoryTodo(request: InventoryTodoRequest): Promise<InventoryTodoResult> {
    const account = this.requireAccount();
    if (!['expire', 'warranty', 'lent', 'lowstock', 'shopping'].includes(request.kind)) {
      throw new Error('待办类型无效');
    }
    const title = unicodePrefix(request.title.trim(), 200);
    if (title === '') {
      throw new Error('待办标题不能为空');
    }
    const ref = now();
    const taskId = inventoryTodoId(request.itemId, request.kind, request.date ?? todayYmd(ref));
    const dueAt = inventoryTodoDue(request.kind === 'shopping' ? null : request.date ?? null, ref);
    const created = await account.tasks.createGeneratedTodo(taskId, title, (request.content ?? '').trim(),
      [INVENTORY_TODO_TAG], dueAt, formatDateTime(ref));
    if (this.account !== account) {
      throw new ApiError(0, 'session_changed', '会话已切换');
    }
    const existing = created ?? await account.tasks.getById(taskId);
    if (this.account !== account) {
      throw new ApiError(0, 'session_changed', '会话已切换');
    }
    return { taskId: taskId, created: created !== null, dueAt: existing?.dueAt ?? dueAt };
  }

  getAuthService(): AuthService {
    return this.auth;
  }

  async scanQrLogin(code: string): Promise<QrLoginScanInfo> {
    this.requireAccount();
    return this.auth.scanQrLogin(code);
  }

  async confirmQrLogin(code: string): Promise<QrLoginActionResponse> {
    this.requireAccount();
    return this.auth.confirmQrLogin(code);
  }

  async rejectQrLogin(code: string): Promise<QrLoginActionResponse> {
    this.requireAccount();
    return this.auth.rejectQrLogin(code);
  }

  async listAuthSessions(): Promise<SessionInfo[]> {
    this.requireAccount();
    return this.auth.listSessions();
  }

  async revokeAuthSession(sessionId: string): Promise<void> {
    this.requireAccount();
    return this.auth.revokeSession(sessionId);
  }

  getChatService(): ChatService {
    return this.chat;
  }

  getChatAvatarManager(): ChatAvatarManager {
    return this.chatAvatars;
  }

  getDriveService(): DriveService {
    return this.drive;
  }

  getChatFileManager(): ChatFileManager {
    return this.chatFiles;
  }

  setActiveChatConversation(conversationId: string | null, lastMessageId?: number): void {
    this.chat.setActiveConversation(conversationId, lastMessageId);
    this.chatNotifications.setActiveConversation(conversationId);
    if (conversationId) {
      this.clearChatNotifications(conversationId).catch(() => {});
    }
  }

  private async cancelChatNotificationForMessage(conversationId: string, messageId: number): Promise<void> {
    const account = this.account;
    const entry = this.chatNotifications.consumeMessage(conversationId, messageId);
    const keys: ChatNotificationKey[] = entry === null ? [] : [entry];
    try {
      const active = await this.listActiveNotificationMeta();
      keys.push(...matchChatNotificationByMessageId(active, conversationId, messageId));
    } catch {
      // 系统列表暂不可用时，仍可取消本次会话已记录的通知。
    }
    await this.cancelChatNotificationKeys(keys, account);
  }

  async clearChatNotifications(conversationId: string, upToMessageId?: number): Promise<void> {
    if (conversationId.length === 0) {
      return;
    }
    const account = this.account;
    const keys: ChatNotificationKey[] = this.chatNotifications.consumeConversation(conversationId, upToMessageId);
    if (upToMessageId === undefined) {
      try {
        await notificationManager.cancelGroup(chatNotificationGroupName(conversationId));
      } catch {
        // Individual cancellations also cover devices where the group is already absent.
      }
    }
    if (this.account !== account) {
      return;
    }
    try {
      const active = await this.listActiveNotificationMeta();
      keys.push(...matchChatNotificationsForConversation(active, conversationId, upToMessageId));
    } catch {
      // Cancel tracked notifications even if the system list is unavailable.
    }
    await this.cancelChatNotificationKeys(keys, account);
  }

  async reconcileChatReadWatermarks(conversations: ChatConversationSummary[]): Promise<void> {
    const account = this.account;
    const readConversations = conversations.filter((item: ChatConversationSummary): boolean => item.lastReadMsgId > 0);
    const keys: ChatNotificationKey[] = [];
    for (const conversation of readConversations) {
      keys.push(...this.chatNotifications.consumeConversation(conversation.id, conversation.lastReadMsgId));
    }
    if (keys.length === 0 && (!this.needsNotificationReconcile || readConversations.length === 0)) {
      return;
    }
    this.needsNotificationReconcile = false;
    try {
      const active = await this.listActiveNotificationMeta();
      for (const conversation of readConversations) {
        keys.push(...matchChatNotificationsForConversation(active, conversation.id, conversation.lastReadMsgId));
      }
    } catch {
      if (this.account === account) {
        this.needsNotificationReconcile = true;
      }
    }
    await this.cancelChatNotificationKeys(keys, account);
  }

  async clearAllChatNotifications(): Promise<void> {
    const account = this.account;
    const keys: ChatNotificationKey[] = this.chatNotifications.consumeAll();
    this.chatNotifications.reset();
    this.needsNotificationReconcile = false;
    try {
      keys.push(...matchAllChatNotifications(await this.listActiveNotificationMeta()));
    } catch {
      // Fall back to notifications tracked during this session.
    }
    await this.cancelChatNotificationKeys(keys, account);
  }

  private async listActiveNotificationMeta(): Promise<ActiveNotificationMeta[]> {
    const active = await notificationManager.getActiveNotifications();
    return active.map((request: notificationManager.NotificationRequest): ActiveNotificationMeta => {
      const extraInfo = request.extraInfo as Record<string, Object> | undefined;
      const wantUri = extraInfo?.[NOTIFICATION_WANT_URI_KEY];
      return {
        id: request.id ?? -1,
        label: request.label ?? '',
        groupName: request.groupName ?? '',
        wantUri: typeof wantUri === 'string' ? wantUri : ''
      };
    });
  }

  private async cancelChatNotificationKeys(keys: ChatNotificationKey[], account: AccountRuntime | null): Promise<void> {
    for (const key of dedupeNotificationKeys(keys)) {
      if (this.account !== account) {
        return;
      }
      try {
        await notificationManager.cancel(key.id, key.label);
      } catch {
        // The notification may already have been dismissed or cleared by its group.
      }
    }
  }

  catchUpActiveChat(): Promise<void> {
    const account = this.account;
    return account === null ? Promise.resolve() : this.catchUpChat(account, false);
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
          this.syncOfflineReason = error.message || '云端同步失败';
          this.setSyncStatus(SyncStatusCode.OFFLINE, error);
          this.scheduleRecovery(account);
          this.publishRecoveryStatus();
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
    }, (): FamilyBoardData[] => this.familyBoardsProvider());
    await account.db.open();
    try {
      account.seq = await account.meta.getServerSeq();
    } catch (error) {
      await account.db.close();
      throw error as Error;
    }
    this.account = account;
    this.needsNotificationReconcile = true;
    account.reminders.setForeground(this.foreground);
    this.queueReminders(account);
    this.notify(() => this.callbacks.onDataChanged?.());
  }

  private async closeAccount(): Promise<void> {
    const account = this.account;
    this.account = null;
    this.chatFiles.resetSession();
    this.chatAvatars.resetSession();
    this.readingCovers.resetSession();
    this.inventoryPhotos.resetSession();
    this.syncOfflineReason = '';
    this.sseOfflineReason = '';
    this.sse.disconnect();
    this.setActiveChatConversation(null);
    if (account === null) {
      await this.clearAllChatNotifications();
      return;
    }
    this.notify(() => this.callbacks.onChatAccountClosed?.());
    account.reminders.setForeground(false);
    account.sync.stop();
    this.cancelRecovery(account);
    this.cancelChatRetry(account);
    if (account.reminderTimer >= 0) {
      clearTimeout(account.reminderTimer);
      account.reminderTimer = -1;
    }
    try {
      // Finish any in-flight publication and its rollback before another account can publish.
      await Promise.all(Array.from(account.chatNotificationPublications));
      await this.clearAllChatNotifications();
      await account.reminders.cancelAll();
    } finally {
      await account.db.close();
    }
  }

  private recover(account: AccountRuntime): void {
    if (this.account !== account || !this.foreground || this.syncStatus === SyncStatusCode.AUTH_REQUIRED) {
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
      onStateChange: (connected: boolean, reason?: string) => {
        this.notify(() => this.callbacks.onSseStateChange?.(connected));
        if (this.account !== account) {
          return;
        }
        if (connected || reason !== undefined) {
          this.sseOfflineReason = connected ? '' : reason ?? '';
          this.publishRecoveryStatus();
        }
        if (connected) {
          if (account.retryDeadline === 0) {
            this.requestSync(account).catch(() => {});
          }
          this.catchUpChat(account);
          this.notify(() => this.callbacks.onChatReconnect?.());
          this.notify(() => this.callbacks.onWorkbenchChanged?.());
          this.notify(() => this.callbacks.onDriveEvent?.(null));
          this.notify(() => this.callbacks.onReadingEvent?.(null));
          this.notify(() => this.callbacks.onInventoryEvent?.(null));
          this.notify(() => this.callbacks.onFamilyEvent?.(null));
        }
      },
      onSyncEvent: (event: SyncEventPayload) => {
        if (this.account === account && event.deviceId !== settings.deviceId && event.serverSeq > account.seq) {
          account.targetSeq = Math.max(account.targetSeq, event.serverSeq);
          if (account.retryDeadline === 0) {
            this.requestSync(account).catch(() => {});
          }
        }
      },
      onResync: () => {
        if (this.account === account) {
          if (account.retryDeadline === 0) {
            if (account.syncFlight === null) {
              this.requestSync(account).catch(() => {});
            } else {
              account.syncAgain = true;
            }
          }
          this.catchUpChat(account);
          this.notify(() => this.callbacks.onChatReconnect?.());
          this.notify(() => this.callbacks.onWorkbenchChanged?.());
          this.notify(() => this.callbacks.onDriveEvent?.(null));
          this.notify(() => this.callbacks.onReadingEvent?.(null));
          this.notify(() => this.callbacks.onInventoryEvent?.(null));
          this.notify(() => this.callbacks.onFamilyEvent?.(null));
        }
      },
      onDriveEvent: (event: DriveEventPayload) => {
        if (this.account === account) {
          this.notify(() => this.callbacks.onDriveEvent?.(event));
        }
      },
      onReadingEvent: (event: ReadingEventPayload) => {
        if (this.account === account) {
          this.notify(() => this.callbacks.onReadingEvent?.(event));
        }
      },
      onInventoryEvent: (event: InventoryEventPayload) => {
        if (this.account === account) {
          this.notify(() => this.callbacks.onInventoryEvent?.(event));
        }
      },
      onFamilyEvent: (event: FamilyEventPayload) => {
        if (this.account === account) {
          this.notify(() => this.callbacks.onFamilyEvent?.(event));
        }
      },
      onWorkbenchEvent: (_catalogVersion: number) => {
        if (this.account === account) {
          this.notify(() => this.callbacks.onWorkbenchChanged?.());
        }
      },
      onChatEvent: (data: string) => {
        if (this.account === account && this.prefs.getSnapshot().chatEnabled) {
          const event = this.chat.parseEvent(data);
          if (event !== null && this.chat.recordEvent(event)) {
            if (event.type === 'message_recalled' && event.conversationId && event.messageId !== undefined &&
              Number.isSafeInteger(event.messageId) && event.messageId > 0) {
              this.cancelChatNotificationForMessage(event.conversationId, event.messageId).catch(() => {});
            } else if (event.type === 'messages_hidden' && event.conversationId && event.messageIds !== undefined) {
              for (const hiddenId of event.messageIds) {
                if (Number.isSafeInteger(hiddenId) && hiddenId > 0) {
                  this.cancelChatNotificationForMessage(event.conversationId, hiddenId).catch(() => {});
                }
              }
            } else if (event.type === 'conversation_read' && event.userId === settings.activeUserId &&
              event.conversationId && event.lastReadMsgId !== undefined) {
              this.clearChatNotifications(event.conversationId, event.lastReadMsgId).catch(() => {});
            } else if (event.type === 'conversation_cleared' && event.conversationId &&
              event.clearedBeforeId !== undefined) {
              this.clearChatNotifications(event.conversationId, event.clearedBeforeId).catch(() => {});
            }
            this.notify(() => this.callbacks.onChatEvent?.(event));
            if (event.type === 'message_created') {
              const publication = this.publishChatNotification(account, event).catch(() => {});
              account.chatNotificationPublications.add(publication);
              publication.then(() => {
                account.chatNotificationPublications.delete(publication);
              });
            }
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
    account.syncAgain = false;
    const flight = account.sync.syncNow();
    account.syncFlight = flight;
    flight.then((result: SyncResult) => {
      account.syncFlight = null;
      if (this.account === account && this.foreground && (account.syncAgain || account.targetSeq > result.serverSeq)) {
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
      account.recoveryDelay = SYNC_RETRY_MIN_SECONDS;
      this.syncOfflineReason = '';
      this.cancelRecovery(account);
      this.setSyncStatus(SyncStatusCode.CONNECTED);
      this.queueReminders(account);
    }
  }

  private catchUpChat(account: AccountRuntime, tryAgain: boolean = true): Promise<void> {
    if (this.account !== account || !this.foreground || !this.prefs.getSnapshot().chatEnabled) {
      return Promise.resolve();
    }
    if (account.chatFlight !== null) {
      account.chatCatchUpAgain = account.chatCatchUpAgain || tryAgain;
      return account.chatFlight;
    }
    this.cancelChatRetry(account);
    const flight = this.chat.catchUpActiveConversation((message: ChatMessage): boolean => {
      if (this.account !== account || !this.foreground) {
        return false;
      }
      const event: ChatEventPayload = { type: 'message_created', conversationId: message.conversationId,
        message: message };
      this.notify(() => this.callbacks.onChatEvent?.(event));
      return true;
    });
    const finish = (): void => {
      account.chatFlight = null;
      if (account.chatCatchUpAgain) {
        account.chatCatchUpAgain = false;
        this.catchUpChat(account);
      }
    };
    account.chatFlight = flight.then(finish, (error: Error) => {
      finish();
      if (this.account === account && this.foreground && account.chatFlight === null &&
        account.chatRetryTimer < 0 && error instanceof ApiError &&
        (error.code === 'network_error' || error.statusCode >= 500 || error.statusCode === 429)) {
        account.chatRetryTimer = setTimeout(() => {
          account.chatRetryTimer = -1;
          this.catchUpChat(account);
        }, SYNC_RETRY_MIN_SECONDS * 1000);
      }
    });
    return account.chatFlight;
  }

  private scheduleRecovery(account: AccountRuntime): void {
    if (this.account !== account || !this.foreground || account.retryDeadline > 0) {
      return;
    }
    account.sync.cancelScheduledPush();
    account.retryDeadline = Date.now() + account.recoveryDelay * 1000;
    account.recoveryDelay = Math.min(SYNC_RETRY_MAX_SECONDS, account.recoveryDelay * 2);
    this.tickRecovery(account);
  }

  private tickRecovery(account: AccountRuntime): void {
    const remaining = account.retryDeadline - Date.now();
    if (remaining <= 0) {
      this.recover(account);
      return;
    }
    this.publishRecoveryStatus();
    account.recoveryTimer = setTimeout(() => {
      account.recoveryTimer = -1;
      this.tickRecovery(account);
    }, Math.min(1000, remaining));
  }

  private cancelRecovery(account: AccountRuntime): void {
    if (account.recoveryTimer >= 0) {
      clearTimeout(account.recoveryTimer);
      account.recoveryTimer = -1;
    }
    account.retryDeadline = 0;
    this.publishRecoveryStatus();
  }

  private cancelChatRetry(account: AccountRuntime): void {
    if (account.chatRetryTimer >= 0) {
      clearTimeout(account.chatRetryTimer);
      account.chatRetryTimer = -1;
    }
  }

  private publishRecoveryStatus(): void {
    const deadline = this.account?.retryDeadline ?? 0;
    const seconds = Math.max(0, Math.ceil((deadline - Date.now()) / 1000));
    this.notify(() => this.callbacks.onRecoveryStatusChange?.(this.syncOfflineReason || this.sseOfflineReason, seconds));
  }

  private async decodeNotificationPicture(message: ChatMessage): Promise<image.PixelMap | null> {
    const attachment = message.attachment;
    if (!attachment) {
      return null;
    }
    const target = chatFileDownload(attachment, true);
    let path = this.chatFiles.getCachedFilePath(target.sha256) ?? this.chatFiles.getCachedFilePath(attachment.sha256);
    if (path === null) {
      if (!target.thumbnail && attachment.size > 2 * 1024 * 1024) {
        return null;
      }
      path = await this.chatFiles.ensureDownloadedFile(message.conversationId, message.id, target);
    }
    const source = image.createImageSource(path);
    try {
      const size = (await source.getImageInfo()).size;
      const fit = fitNotificationPictureSize(size.width, size.height);
      const options: image.DecodingOptions = { desiredSize: { width: fit.width, height: fit.height } };
      return await source.createPixelMap(options);
    } finally {
      await source.release().catch(() => {});
    }
  }

  private notificationPicture(message: ChatMessage): Promise<image.PixelMap | null> {
    return new Promise<image.PixelMap | null>((resolve: (value: image.PixelMap | null) => void): void => {
      let expired = false;
      const timer = setTimeout(() => {
        expired = true;
        resolve(null);
      }, 2500);
      this.decodeNotificationPicture(message).then((picture: image.PixelMap | null): void => {
        clearTimeout(timer);
        // 超时后仍可能完成解码，此时通知已回退为文本，像素图由此处释放。
        if (expired) {
          picture?.release().catch(() => {});
        } else {
          resolve(picture);
        }
      }).catch(() => {
        clearTimeout(timer);
        resolve(null);
      });
    });
  }

  private async publishChatNotification(account: AccountRuntime, event: ChatEventPayload): Promise<void> {
    const message = event.message;
    const settings = this.prefs.getSnapshot();
    if (!this.foreground || this.account !== account || event.type !== 'message_created' ||
      message === undefined || (message.msgType !== ChatMessageType.TEXT && !isAttachmentMessageType(message.msgType) &&
        !isMissedCallFor(message, settings.activeUserId)) ||
      message.recalledAt !== null || message.senderId === settings.activeUserId ||
      event.muted || !settings.chatNotificationEnabled ||
      (settings.quietEnabled && isQuietTime(settings.quietStart, settings.quietEnd))) {
      return;
    }
    const conversationId = message.conversationId;
    const clearRev = this.chatNotifications.getClearRevision(conversationId);
    if (this.chatNotifications.shouldSuppress(conversationId, message.id, clearRev)) {
      return;
    }
    const notificationEnabled = await notificationManager.isNotificationEnabled();
    if (!notificationEnabled || this.account !== account || !this.foreground ||
      this.chatNotifications.shouldSuppress(conversationId, message.id, clearRev)) {
      return;
    }
    const context = this.context;
    if (context === null) {
      return;
    }
    const id = chatNotificationId(message.id);
    const label = chatNotificationLabel(message.id);
    const targetUri = buildTargetUri({ kind: 'chat', id: conversationId });
    const agent = await createNotificationWantAgent(context, targetUri, id);
    if (this.account !== account || !this.foreground ||
      this.chatNotifications.shouldSuppress(conversationId, message.id, clearRev)) {
      return;
    }
    const title = event.conversationName || '轻醒 · 聊天';
    const text = formatChatNotificationText(message, settings.chatShowContent);
    const content: notificationManager.NotificationContent = {
      notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
      normal: { title: title, text: text }
    };
    const request: notificationManager.NotificationRequest = {
      id: id,
      wantAgent: agent,
      label: label,
      groupName: chatNotificationGroupName(conversationId),
      appMessageId: `chat:${settings.activeUserId}:${message.id}`,
      notificationSlotType: settings.chatSoundEnabled ? notificationManager.SlotType.SOCIAL_COMMUNICATION :
        notificationManager.SlotType.CONTENT_INFORMATION,
      content: content
    };
    const picture = shouldAttachNotificationPicture(message, settings.chatShowContent)
      ? await this.notificationPicture(message) : null;
    try {
      if (this.account !== account || !this.foreground ||
        this.chatNotifications.shouldSuppress(conversationId, message.id, clearRev)) {
        return;
      }
      if (picture !== null) {
        request.content = {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_PICTURE,
          picture: { title: title, text: text, briefText: text, expandedTitle: title, picture: picture }
        };
      }
      try {
        await notificationManager.publish(request);
      } catch (error) {
        if (picture === null || this.account !== account || !this.foreground ||
          this.chatNotifications.shouldSuppress(conversationId, message.id, clearRev)) {
          return;
        }
        request.content = content;
        await notificationManager.publish(request);
      }
    } finally {
      await picture?.release().catch(() => {});
    }
    if (this.account !== account ||
      !this.chatNotifications.recordPublished(conversationId, { id: id, label: label, messageId: message.id }, clearRev)) {
      await notificationManager.cancel(id, label).catch(() => {});
    }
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
          this.reconnectNow();
        }
      });
      monitor.on('netUnavailable', () => {
        if (this.netConnection === monitor && this.foreground && this.account !== null) {
          this.syncOfflineReason = '网络不可用';
          this.sse.disconnect();
          this.setSyncStatus(SyncStatusCode.OFFLINE);
          this.scheduleRecovery(this.account);
          this.publishRecoveryStatus();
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
    this.syncOfflineReason = '';
    this.sseOfflineReason = '';
    if (account !== null) {
      this.cancelRecovery(account);
      this.cancelChatRetry(account);
    }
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
