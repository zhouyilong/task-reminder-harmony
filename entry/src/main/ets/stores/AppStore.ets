import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { AppStorageV2 } from '@kit.ArkUI';
import {
  DEFAULT_SERVER_URL, MAX_AGENT_REMINDER_SLOTS, SYNC_FEATURE_RECURRING_REPEAT_OPTIONS,
  SYNC_FEATURE_TASK_REMINDER_OFFSETS
} from '../common/constants';
import { nextReminderCursor, reminderOffsetsToDb } from '../common/due';
import { Logger } from '../common/logger';
import { normalizeProject, normalizeStickyColor, tagsToDb } from '../common/normalize';
import {
  prepareCreateRecurring, prepareResumeRecurring, prepareUpdateRecurring, RecurringDraft, recurringDraftNeedsRepeatOptions
} from '../common/recurrence';
import { formatTimeHM, now, nowString } from '../common/time';
import { QuickAddPayload } from '../components/QuickAddSheet';
import { RecurringUpdatePatch } from '../data/rdb/RecurringDao';
import { TaskUpdatePatch } from '../data/rdb/TaskDao';
import {
  ChatContact, ChatConversationSummary, ChatEventPayload, ChatMessage, SendChatMessageRequest
} from '../models/chatModels';
import {
  SyncStatusCode, SyncStatusCodeValue, TaskStatus, ThemeMode, ThemeModeValue
} from '../models/kinds';
import {
  createDefaultTaskRow, HealthResponse, SyncRecurringTaskRow, SyncReminderRecordRow, SyncTaskRow, UserInfo
} from '../models/syncModels';
import { AppRuntime, RuntimeCallbacks } from '../services/AppRuntime';
import { ReminderQuotaStatus } from '../services/reminder/ReminderScheduler';

const STORE_KEY: string = 'TaskReminderAppStore';

export interface ExtendedQuickAddPayload extends QuickAddPayload {
  reminderOffsets?: number[] | null;
  recurringDraft?: RecurringDraft | null;
}

export interface RouteParamId {
  id: string;
}

export interface ChatContactsRouteParam {
  mode: string;
}

@ObservedV2
export class AppStore {
  @Trace topAvoidVp: number = 36;
  @Trace bottomAvoidVp: number = 16;

  @Trace initialized: boolean = false;
  @Trace loggedIn: boolean = false;
  @Trace mustChangePassword: boolean = false;
  @Trace toastMessage: string = '';

  @Trace userId: string = '';
  @Trace username: string = '';
  @Trace nickname: string = '';
  @Trace role: string = '';
  @Trace serverUrl: string = DEFAULT_SERVER_URL;
  @Trace deviceId: string = '';
  @Trace themeMode: ThemeModeValue = ThemeMode.SYSTEM;
  @Trace chatEnabled: boolean = false;
  @Trace syncFeatures: string[] = [];
  @Trace showCalendarLunar: boolean = true;
  @Trace quietEnabled: boolean = false;
  @Trace quietStart: string = '22:00';
  @Trace quietEnd: string = '07:00';
  @Trace chatNotificationEnabled: boolean = true;
  @Trace chatSoundEnabled: boolean = true;

  @Trace syncStatus: SyncStatusCodeValue = SyncStatusCode.LOCAL;
  @Trace serverSeq: number = 0;
  @Trace sseConnected: boolean = false;
  @Trace lastSyncText: string = '尚未同步';

  @Trace notificationEnabled: boolean = false;
  @Trace agentAvailable: boolean = false;
  @Trace scheduledReminders: number = 0;
  @Trace maxReminderSlots: number = MAX_AGENT_REMINDER_SLOTS;
  @Trace reminderLastError: string = '';

  @Trace tasks: SyncTaskRow[] = [];
  @Trace deletedTasks: SyncTaskRow[] = [];
  @Trace recurrings: SyncRecurringTaskRow[] = [];
  @Trace deletedRecurrings: SyncRecurringTaskRow[] = [];
  @Trace records: SyncReminderRecordRow[] = [];

  @Trace conversations: ChatConversationSummary[] = [];
  @Trace activeConversationId: string = '';
  @Trace activeMessages: ChatMessage[] = [];
  @Trace chatUnreadTotal: number = 0;

  @Trace showQuickAdd: boolean = false;
  @Trace quickAddInitialText: string = '';
  @Trace activeTabIndex: number = 0;
  @Trace tasksSegmentIndex: number = 0;

  private appContext: common.UIAbilityContext | null = null;
  private toastTimer: number = -1;

  static obtain(): AppStore {
    const instance = AppStorageV2.connect(AppStore, STORE_KEY, (): AppStore => new AppStore());
    return instance !== undefined ? instance : new AppStore();
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    this.appContext = context;
    const runtime = AppRuntime.getInstance();
    const callbacks: RuntimeCallbacks = {
      onSyncStatusChange: (status: SyncStatusCode, seq: number): void => {
        this.syncStatus = status;
        this.serverSeq = seq;
        if (status === SyncStatusCode.CONNECTED) {
          this.lastSyncText = `${formatTimeHM(now())} 同步`;
        }
      },
      onServerCapabilitiesChange: (chatEnabled: boolean, syncFeatures: string[]): void => {
        const becameAvailable = !this.chatEnabled && chatEnabled;
        this.chatEnabled = chatEnabled;
        this.syncFeatures = syncFeatures;
        if (becameAvailable && this.loggedIn) {
          this.refreshConversations().catch(() => {});
        }
      },
      onDataChanged: (): void => {
        this.reloadLocalData().catch(() => {});
      },
      onSseStateChange: (connected: boolean): void => {
        this.sseConnected = connected;
      },
      onChatEvent: (event: ChatEventPayload): void => {
        this.handleChatEvent(event);
      },
      onAuthRequired: (): void => {
        this.syncStatus = SyncStatusCode.AUTH_REQUIRED;
        this.loggedIn = false;
        this.showToast('登录会话已失效，请重新登录');
      },
      onReminderQuotaChange: (status: ReminderQuotaStatus): void => {
        this.updateReminderQuota(status);
      },
      onReminderFired: (_title: string, content: string): void => {
        this.showToast('提醒：' + content);
      }
    };
    runtime.setCallbacks(callbacks);
    try {
      await runtime.bootstrap(context);
      this.syncPrefsToState();
      this.applyColorMode(this.themeMode);
      if (this.loggedIn) {
        await this.reloadLocalData();
        if (this.chatEnabled) {
          this.refreshConversations().catch(() => {});
        }
      }
    } catch (error) {
      Logger.error('AppStore', `初始化失败: ${(error as Error).message}`);
    } finally {
      this.initialized = true;
    }
  }

  setAvoidAreas(topVp: number, bottomVp: number): void {
    this.topAvoidVp = Math.max(0, topVp);
    this.bottomAvoidVp = Math.max(0, bottomVp);
  }

  showToast(message: string): void {
    this.toastMessage = message;
    if (this.toastTimer >= 0) {
      clearTimeout(this.toastTimer);
    }
    this.toastTimer = setTimeout(() => {
      this.toastTimer = -1;
      this.toastMessage = '';
    }, 2400);
  }

  openQuickAdd(initialText: string = ''): void {
    this.quickAddInitialText = initialText;
    this.showQuickAdd = true;
  }

  closeQuickAdd(): void {
    this.showQuickAdd = false;
    this.quickAddInitialText = '';
  }

  syncPrefsToState(): void {
    const snap = AppRuntime.getInstance().getPrefs().getSnapshot();
    this.serverUrl = snap.serverUrl;
    this.deviceId = snap.deviceId;
    this.userId = snap.activeUserId;
    this.username = snap.activeUsername;
    this.nickname = snap.activeNickname.length > 0 ? snap.activeNickname : snap.activeUsername;
    this.role = snap.activeRole;
    this.themeMode = snap.themeMode;
    this.chatEnabled = snap.chatEnabled;
    this.syncFeatures = snap.syncFeatures;
    this.showCalendarLunar = snap.showCalendarLunar;
    this.quietEnabled = snap.quietEnabled;
    this.quietStart = snap.quietStart;
    this.quietEnd = snap.quietEnd;
    this.chatNotificationEnabled = snap.chatNotificationEnabled;
    this.chatSoundEnabled = snap.chatSoundEnabled;
    this.loggedIn = snap.activeUserId.length > 0;
  }

  async checkHealth(serverUrl: string): Promise<HealthResponse> {
    const result = await AppRuntime.getInstance().checkHealth(serverUrl);
    return result;
  }

  async login(serverUrl: string, username: string, password: string): Promise<UserInfo> {
    const user = await AppRuntime.getInstance().login(username, password, serverUrl);
    this.syncPrefsToState();
    this.mustChangePassword = user.mustChangePassword;
    this.loggedIn = true;
    await this.reloadLocalData();
    if (this.chatEnabled) {
      this.refreshConversations().catch(() => {});
    }
    this.showToast('登录成功，正在同步云端数据');
    return user;
  }

  async changePassword(currentPassword: string, newPassword: string): Promise<void> {
    const user = await AppRuntime.getInstance().getAuthService().changePassword(currentPassword, newPassword);
    this.mustChangePassword = user.mustChangePassword;
    this.syncPrefsToState();
    this.showToast('密码已更新');
  }

  async logout(): Promise<void> {
    await AppRuntime.getInstance().logout();
    this.loggedIn = false;
    this.mustChangePassword = false;
    this.tasks = [];
    this.deletedTasks = [];
    this.recurrings = [];
    this.deletedRecurrings = [];
    this.records = [];
    this.conversations = [];
    this.activeMessages = [];
    this.activeConversationId = '';
    this.chatUnreadTotal = 0;
    this.activeTabIndex = 0;
    this.syncPrefsToState();
    this.showToast('已退出登录');
  }

  async syncNow(): Promise<void> {
    if (!this.loggedIn) {
      return;
    }
    try {
      const result = await AppRuntime.getInstance().syncNow();
      this.serverSeq = result.serverSeq;
      this.lastSyncText = `${formatTimeHM(now())} 同步`;
      await this.reloadLocalData();
      if (this.chatEnabled) {
        this.refreshConversations().catch(() => {});
      }
      this.showToast('已完成云端同步');
    } catch (error) {
      this.showToast(`同步失败：${(error as Error).message}`);
    }
  }

  async reloadLocalData(): Promise<void> {
    const runtime = AppRuntime.getInstance();
    if (!runtime.isReady() || !this.loggedIn) {
      return;
    }
    try {
      const taskDao = runtime.getTaskDao();
      const recurringDao = runtime.getRecurringDao();
      const recordDao = runtime.getRecordDao();
      const metaDao = runtime.getSyncMetaDao();
      const activeTasks = await taskDao.list(false);
      const trashTasks = await taskDao.listTrash();
      const activeRec = await recurringDao.list(false);
      const trashRec = await recurringDao.listTrash();
      const activeRecords = await recordDao.list(false);
      this.serverSeq = await metaDao.getServerSeq();
      this.tasks = activeTasks;
      this.deletedTasks = trashTasks;
      this.recurrings = activeRec;
      this.deletedRecurrings = trashRec;
      this.records = activeRecords;
    } catch (error) {
      Logger.warn('AppStore', `刷新本地数据失败: ${(error as Error).message}`);
    }
  }

  async addQuickTask(payload: QuickAddPayload): Promise<void> {
    const options = payload as ExtendedQuickAddPayload;
    const draft = options.recurringDraft;
    if (draft !== null && draft !== undefined) {
      await this.createRecurring(draft);
      return;
    }
    const row = createDefaultTaskRow();
    row.description = payload.title.trim();
    row.reminderTime = payload.reminderTime;
    row.dueAt = payload.dueAt;
    const offsets = options.reminderOffsets;
    if (row.dueAt !== null && offsets !== null && offsets !== undefined) {
      row.reminderTime = nextReminderCursor(row.dueAt, offsets) ?? row.reminderTime;
      if (this.supportsSyncFeature(SYNC_FEATURE_TASK_REMINDER_OFFSETS)) {
        row.reminderOffsets = reminderOffsetsToDb(offsets);
      }
    }
    row.priority = payload.priority;
    row.urgent = payload.urgent;
    row.tags = tagsToDb(payload.tags);
    row.project = normalizeProject(payload.project);
    await AppRuntime.getInstance().getTaskDao().insert(row);
    await this.reloadLocalData();
    this.showToast('已创建待办');
  }

  async toggleTaskComplete(task: SyncTaskRow): Promise<void> {
    const nextDone = task.status !== TaskStatus.COMPLETED;
    const patch: TaskUpdatePatch = {
      status: nextDone ? TaskStatus.COMPLETED : TaskStatus.PENDING,
      completedAt: nextDone ? nowString() : null
    };
    await AppRuntime.getInstance().getTaskDao().update(task.id, patch);
    await this.reloadLocalData();
  }

  async updateTask(taskId: string, patch: TaskUpdatePatch): Promise<void> {
    await AppRuntime.getInstance().getTaskDao().update(taskId, patch);
    await this.reloadLocalData();
  }

  async deleteTask(taskId: string): Promise<void> {
    await AppRuntime.getInstance().getTaskDao().softDelete(taskId);
    await this.reloadLocalData();
    this.showToast('已移入回收站');
  }

  async restoreTask(taskId: string): Promise<void> {
    await AppRuntime.getInstance().getTaskDao().restore(taskId);
    await this.reloadLocalData();
    this.showToast('已恢复待办');
  }

  async permanentlyDeleteTask(taskId: string): Promise<void> {
    await AppRuntime.getInstance().getTaskDao().permanentlyDelete(taskId);
    await this.reloadLocalData();
    this.showToast('已标记永久删除');
  }

  async createSticky(title: string, content: string, color: string): Promise<SyncTaskRow> {
    const row = createDefaultTaskRow();
    row.description = title.trim().length > 0 ? title.trim() : '新建便签';
    row.stickyContent = content;
    row.stickyColor = normalizeStickyColor(color);
    await AppRuntime.getInstance().getTaskDao().insert(row);
    await this.reloadLocalData();
    return row;
  }

  async saveSticky(taskId: string, title: string, content: string, color: string): Promise<void> {
    const patch: TaskUpdatePatch = {
      description: title.trim().length > 0 ? title.trim() : '未命名便签',
      stickyContent: content,
      stickyColor: normalizeStickyColor(color)
    };
    await AppRuntime.getInstance().getTaskDao().update(taskId, patch);
    await this.reloadLocalData();
  }

  getRecurringById(id: string): SyncRecurringTaskRow | null {
    return this.recurrings.find((row: SyncRecurringTaskRow): boolean => row.id === id) ?? null;
  }

  supportsSyncFeature(feature: string): boolean {
    return this.syncFeatures.includes(feature);
  }

  private requireRecurringSupport(draft: RecurringDraft): void {
    if (recurringDraftNeedsRepeatOptions(draft) && !this.supportsSyncFeature(SYNC_FEATURE_RECURRING_REPEAT_OPTIONS)) {
      throw new Error('当前服务端版本不支持该功能，请先将服务端升级到 v3.2.0');
    }
  }

  async createRecurring(draft: RecurringDraft): Promise<SyncRecurringTaskRow> {
    this.requireRecurringSupport(draft);
    const prepared = prepareCreateRecurring(draft);
    const row = prepared.row;
    if (row === null) {
      throw new Error(prepared.error ?? '无法创建循环提醒');
    }
    await AppRuntime.getInstance().getRecurringDao().insert(row);
    await this.reloadLocalData();
    this.showToast('已创建循环提醒');
    return row;
  }

  async updateRecurring(id: string, draft: RecurringDraft): Promise<void> {
    this.requireRecurringSupport(draft);
    const dao = AppRuntime.getInstance().getRecurringDao();
    const existing = await dao.getById(id) ?? this.getRecurringById(id);
    if (existing === null || existing.deletedAt !== null) {
      throw new Error('循环提醒不存在');
    }
    const prepared = prepareUpdateRecurring(existing, draft);
    const row = prepared.row;
    if (row === null) {
      throw new Error(prepared.error ?? '无法保存循环提醒');
    }
    const patch: RecurringUpdatePatch = {
      description: row.description,
      repeatMode: row.repeatMode,
      intervalMinutes: row.intervalMinutes,
      startTime: row.startTime,
      endTime: row.endTime,
      scheduleTime: row.scheduleTime,
      scheduleWeekday: row.scheduleWeekday,
      scheduleWeekdays: row.scheduleWeekdays,
      scheduleDay: row.scheduleDay,
      cronExpression: row.cronExpression,
      tags: row.tags,
      endsOn: row.endsOn,
      remainingCount: row.remainingCount,
      repeatOptions: row.repeatOptions,
      nextTrigger: row.nextTrigger,
      isPaused: row.isPaused
    };
    if (!await dao.update(id, patch)) {
      throw new Error('循环提醒不存在或当前不可编辑');
    }
    await this.reloadLocalData();
    this.showToast('已保存循环提醒');
  }

  async toggleRecurringPause(item: SyncRecurringTaskRow): Promise<void> {
    const dao = AppRuntime.getInstance().getRecurringDao();
    const patch: RecurringUpdatePatch = { isPaused: !item.isPaused };
    if (item.isPaused) {
      const existing = await dao.getById(item.id) ?? item;
      const prepared = prepareResumeRecurring(existing);
      if (prepared.row === null) {
        this.showToast(prepared.error ?? '无法恢复循环提醒');
        return;
      }
      patch.nextTrigger = prepared.row.nextTrigger;
    }
    const updated = await dao.update(item.id, patch);
    if (!updated) {
      this.showToast('该循环模式当前版本仅支持只读展示');
      return;
    }
    await this.reloadLocalData();
    if (item.isPaused) {
      this.showToast('已恢复循环提醒');
    }
  }

  async deleteRecurring(id: string): Promise<void> {
    await AppRuntime.getInstance().getRecurringDao().softDelete(id);
    await this.reloadLocalData();
    this.showToast('已移入回收站');
  }

  async restoreRecurring(id: string): Promise<void> {
    await AppRuntime.getInstance().getRecurringDao().restore(id);
    await this.reloadLocalData();
    this.showToast('已恢复循环提醒');
  }

  async permanentlyDeleteRecurring(id: string): Promise<void> {
    await AppRuntime.getInstance().getRecurringDao().permanentlyDelete(id);
    await this.reloadLocalData();
    this.showToast('已标记永久删除');
  }

  async deleteRecord(id: string): Promise<void> {
    await AppRuntime.getInstance().getRecordDao().softDelete(id);
    await this.reloadLocalData();
  }

  async setShowCalendarLunar(show: boolean): Promise<void> {
    await AppRuntime.getInstance().getPrefs().setShowCalendarLunar(show);
    this.showCalendarLunar = show;
  }

  async setThemeMode(mode: ThemeModeValue): Promise<void> {
    await AppRuntime.getInstance().getPrefs().setThemeMode(mode);
    this.themeMode = mode;
    this.applyColorMode(mode);
  }

  async setQuietHours(enabled: boolean, start: string, end: string): Promise<void> {
    await AppRuntime.getInstance().getPrefs().setQuietHours(enabled, start, end);
    this.quietEnabled = enabled;
    this.quietStart = start;
    this.quietEnd = end;
    if (this.loggedIn) {
      AppRuntime.getInstance().reconcileReminders().catch(() => {});
    }
  }

  async setChatNotification(enabled: boolean, soundEnabled: boolean): Promise<void> {
    await AppRuntime.getInstance().getPrefs().setChatNotification(enabled, soundEnabled);
    this.chatNotificationEnabled = enabled;
    this.chatSoundEnabled = soundEnabled;
  }

  async requestNotificationAndReconcile(): Promise<void> {
    if (!this.loggedIn) {
      return;
    }
    const scheduler = AppRuntime.getInstance().getReminderScheduler();
    const enabled = await scheduler.checkAndRequestNotification();
    const requestError = enabled ? null : scheduler.getStatus().lastError;
    const status = await scheduler.reconcile();
    this.updateReminderQuota(status);
    if (!status.notificationEnabled) {
      this.reminderLastError = status.lastError ?? requestError ?? '';
      this.showToast(this.reminderLastError || '请先在系统设置中开启通知权限');
    } else if (this.reminderLastError.length > 0) {
      this.showToast(`已开启通知，将使用前台提醒。${this.reminderLastError}`);
    } else if (!status.agentAvailable) {
      this.showToast('已开启通知，将使用前台提醒');
    } else {
      this.showToast(`已开启通知，当前有 ${status.scheduledCount} 条系统提醒待触发`);
    }
  }

  private updateReminderQuota(status: ReminderQuotaStatus): void {
    this.notificationEnabled = status.notificationEnabled;
    this.agentAvailable = status.agentAvailable;
    this.scheduledReminders = status.scheduledCount;
    this.maxReminderSlots = status.maxSlots;
    this.reminderLastError = status.lastError ?? '';
  }

  async refreshConversations(): Promise<void> {
    if (!this.loggedIn || !this.chatEnabled) {
      return;
    }
    try {
      const list = await AppRuntime.getInstance().getChatService().listConversations();
      this.conversations = list;
      this.recomputeUnreadTotal();
    } catch (error) {
      Logger.warn('AppStore', `加载聊天会话失败: ${(error as Error).message}`);
    }
  }

  async openConversation(conversationId: string): Promise<void> {
    this.activeConversationId = conversationId;
    this.activeMessages = [];
    const chat = AppRuntime.getInstance().getChatService();
    chat.setActiveConversation(conversationId, 0);
    const page = await chat.listMessages(conversationId, { limit: 50 });
    this.activeMessages = page.messages;
    if (page.messages.length > 0) {
      const lastId = page.messages[page.messages.length - 1].id;
      chat.setActiveConversation(conversationId, lastId);
      chat.markRead(conversationId, lastId).then(() => {
        this.refreshConversations().catch(() => {});
      }).catch(() => {});
    }
  }

  closeActiveConversation(): void {
    this.activeConversationId = '';
    AppRuntime.getInstance().getChatService().setActiveConversation(null);
  }

  async sendChatMessage(conversationId: string, content: string, replyToId: number | null): Promise<ChatMessage> {
    const req: SendChatMessageRequest = {
      content: content,
      replyToId: replyToId
    };
    const msg = await AppRuntime.getInstance().getChatService().sendMessage(conversationId, req);
    this.appendMessageUnique(msg);
    this.refreshConversations().catch(() => {});
    return msg;
  }

  async recallChatMessage(conversationId: string, messageId: number): Promise<void> {
    const recalled = await AppRuntime.getInstance().getChatService().recallMessage(conversationId, messageId);
    const next: ChatMessage[] = [];
    for (let i = 0; i < this.activeMessages.length; i++) {
      const item = this.activeMessages[i];
      next.push(item.id === recalled.id ? recalled : item);
    }
    this.activeMessages = next;
    this.refreshConversations().catch(() => {});
  }

  async listChatContacts(): Promise<ChatContact[]> {
    return AppRuntime.getInstance().getChatService().listContacts();
  }

  async openDirectChat(peerUserId: string): Promise<ChatConversationSummary> {
    const summary = await AppRuntime.getInstance().getChatService().openDirect(peerUserId);
    await this.refreshConversations();
    return summary;
  }

  async createGroupChat(name: string, memberIds: string[]): Promise<ChatConversationSummary> {
    const summary = await AppRuntime.getInstance().getChatService().createGroup(name, memberIds);
    await this.refreshConversations();
    return summary;
  }

  getTaskById(id: string): SyncTaskRow | null {
    for (let i = 0; i < this.tasks.length; i++) {
      if (this.tasks[i].id === id) {
        return this.tasks[i];
      }
    }
    return null;
  }

  getConversationById(id: string): ChatConversationSummary | null {
    for (let i = 0; i < this.conversations.length; i++) {
      if (this.conversations[i].id === id) {
        return this.conversations[i];
      }
    }
    return null;
  }

  private handleChatEvent(event: ChatEventPayload): void {
    if (event.type === 'message_created' && event.message !== undefined) {
      if (event.conversationId === this.activeConversationId) {
        this.appendMessageUnique(event.message);
        AppRuntime.getInstance().getChatService().markRead(this.activeConversationId, event.message.id).catch(() => {});
      }
      this.refreshConversations().catch(() => {});
    } else if (event.type === 'message_recalled' && event.messageId !== undefined) {
      if (event.conversationId === this.activeConversationId) {
        const updated: ChatMessage[] = [];
        for (let i = 0; i < this.activeMessages.length; i++) {
          const item = this.activeMessages[i];
          if (item.id === event.messageId) {
            const copy: ChatMessage = {
              id: item.id,
              conversationId: item.conversationId,
              senderId: item.senderId,
              senderName: item.senderName,
              msgType: item.msgType,
              content: '',
              replyToId: item.replyToId,
              replyTo: item.replyTo,
              clientMsgId: item.clientMsgId,
              createdAt: item.createdAt,
              recalledAt: event.recalledAt ?? nowString(),
              recalledBy: event.recalledBy ?? null
            };
            updated.push(copy);
          } else {
            updated.push(item);
          }
        }
        this.activeMessages = updated;
      }
      this.refreshConversations().catch(() => {});
    } else {
      this.refreshConversations().catch(() => {});
    }
  }

  private appendMessageUnique(msg: ChatMessage): void {
    for (let i = 0; i < this.activeMessages.length; i++) {
      if (this.activeMessages[i].id === msg.id) {
        return;
      }
    }
    const next: ChatMessage[] = [];
    for (let i = 0; i < this.activeMessages.length; i++) {
      next.push(this.activeMessages[i]);
    }
    next.push(msg);
    this.activeMessages = next;
  }

  private recomputeUnreadTotal(): void {
    let sum = 0;
    for (let i = 0; i < this.conversations.length; i++) {
      if (!this.conversations[i].muted) {
        sum += this.conversations[i].unreadCount;
      }
    }
    this.chatUnreadTotal = sum;
  }

  private applyColorMode(mode: ThemeModeValue): void {
    if (this.appContext === null) {
      return;
    }
    try {
      let colorMode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
      if (mode === ThemeMode.LIGHT) {
        colorMode = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
      } else if (mode === ThemeMode.DARK) {
        colorMode = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      }
      this.appContext.getApplicationContext().setColorMode(colorMode);
    } catch (error) {
      Logger.warn('AppStore', `切换外观主题失败: ${(error as Error).message}`);
    }
  }
}
