import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { AppStorageV2 } from '@kit.ArkUI';
import { WorkbenchTarget } from '../common/attentionLogic';
import { AvatarCropState, AvatarImageSize } from '../common/avatarCrop';
import {
  calculateUploadProgress, canFallbackToOriginal, canForwardChatMessage, chatDownloadKey, ChatFileDownload, chatFileDownload,
  formatChatDraftPreview, formatTypingText, isSha256Hex, normalizeChatFileLimits, sortChatConversations
} from '../common/chatFiles';
import {
  addPendingChatMessage, applyChatRecall, ChatRecall, ChatVisibility, failedPendingChatMessages, mergeChatMessages,
  recallChatReply, removePendingChatById, setPendingChatStatus, updatePendingChatAttachment, updatePendingChatUploadProgress
} from '../common/chatHistory';
import {
  AUTH_FEATURE_QR_LOGIN, CHAT_FEATURE_AVATARS, CHAT_FEATURE_CALLS, CHAT_FEATURE_CONVERSATION_PIN, CHAT_FEATURE_FAVORITES,
  CHAT_FEATURE_DELETE_FOR_EVERYONE, CHAT_FEATURE_DRIVE, CHAT_FEATURE_DRIVE_SHARE, CHAT_FEATURE_FILES,
  CHAT_FEATURE_HIDE, CHAT_FEATURE_PINS, CHAT_FEATURE_SEARCH, CHAT_FEATURE_TYPING, DEFAULT_SERVER_URL,
  FAMILY_FEATURE_CORE,
  INVENTORY_FEATURE_CORE, INVENTORY_FEATURE_PURCHASE, MAX_AGENT_REMINDER_SLOTS, READING_FEATURE_CORE,
  SYNC_FEATURE_RECURRING_REPEAT_OPTIONS, SYNC_FEATURE_TASK_NOTE,
  SYNC_FEATURE_TASK_REMINDER_OFFSETS, SYNC_FEATURE_TIME_SESSIONS, TYPING_DISPLAY_MS, TYPING_SEND_INTERVAL_MS,
  WORKBENCH_DEFAULT_MAX_TABS, WORKBENCH_FEATURE_CATALOG, WORKBENCH_FEATURE_PREFS, WORKBENCH_MAX_RECENT,
  WORKBENCH_PROTOCOL_VERSION
} from '../common/constants';
import { resolveDriveSendKind } from '../common/driveLogic';
import { nextReminderCursor, reminderOffsetsToDb } from '../common/due';
import { focusSecondsByTask, FocusSummary, summarizeFocus } from '../common/focusStats';
import { pushRecentEmoji } from '../common/emoji';
import { isChinaWorkday } from '../common/holidays';
import { Logger } from '../common/logger';
import { normalizeMessageContent, normalizeProject, normalizeStickyColor, tagsToDb } from '../common/normalize';
import { NotificationTarget, parseTargetUri } from '../common/notificationTarget';
import { formatQrLoginError, parseQrLoginContent } from '../common/qrLogin';
import { readingReminderDraft } from '../common/readingLogic';
import { quadrantChange, quadrantDefaults, QuadrantKey } from '../common/quadrant';
import {
  advanceReviewState, buildReviewData, DEFAULT_REVIEW_PREFS, isReviewEmpty, parseReviewState, pendingReview,
  ReviewBuildInput, ReviewData, ReviewPrefs, ReviewRequest, ReviewScope, ReviewState
} from '../common/review';
import {
  isQuietTime, prepareCreateRecurring, prepareResumeRecurring, prepareUpdateRecurring, RecurringDraft,
  recurringDraftNeedsRepeatOptions, recurringForDisplay, weekMondayOf
} from '../common/recurrence';
import { addDays, formatDate, formatTimeHM, generateUuidV4, now, parseBusinessDateTime, parseUtcIso } from '../common/time';
import {
  createBuiltinWorkbenchCatalog, nextActiveAfterCloseWorkbenchTab, normalizeWorkbenchFavorites, normalizeWorkbenchMaxTabs,
  openWorkbenchTab, pushWorkbenchRecent, REGISTERED_WORKBENCH_APP_KEYS, resolveWorkbenchFavorites, toggleWorkbenchFavorite,
  touchWorkbenchTab, trimWorkbenchTabs, visibleWorkbenchApps, workbenchCategoryTabs
} from '../common/workbenchCatalog';
import { QuickAddPayload } from '../components/QuickAddSheet';
import { RecurringUpdatePatch } from '../data/rdb/RecurringDao';
import { TaskDao, TaskUpdatePatch } from '../data/rdb/TaskDao';
import {
  ChatAttachment, ChatAttachmentPreparation, ChatContact, ChatConversationDetail, ChatConversationSummary,
  ChatEventPayload, ChatFavorite, ChatFavoritePage, ChatFavoriteQuery, ChatFileLimits, ChatMessage, ChatMessagePage,
  ChatPinnedMessage, ChatReplyPreview, ChatSearchPage, ChatUploadedFile, PendingChatAttachment, PendingChatMessage,
  SendChatMessageRequest
} from '../models/chatModels';
import { DriveEventPayload, DriveNode } from '../models/driveModels';
import { FamilyEventPayload } from '../models/familyModels';
import { ReadingDailyReminderRequest, ReadingEventPayload } from '../models/readingModels';
import { InventoryEventPayload, InventoryTodoRequest, InventoryTodoResult } from '../models/inventoryModels';
import {
  ChatConversationKind, ChatMessageType, SyncStatusCode, SyncStatusCodeValue, TaskStatus, ThemeMode, ThemeModeValue
} from '../models/kinds';
import {
  createDefaultTaskRow, HealthResponse, QrLoginScanInfo, SessionInfo, SyncRecurringTaskRow, SyncReminderRecordRow,
  SyncTaskRow, SyncTimeSessionRow, UserInfo
} from '../models/syncModels';
import { WorkbenchAppInfo, WorkbenchCatalog, WorkbenchCatalogSource, WorkbenchCategory, WorkbenchCategoryTab }
  from '../models/workbenchModels';
import { AppRuntime, RuntimeCallbacks } from '../services/AppRuntime';
import { EncodedAvatar } from '../services/chat/ChatAvatarManager';
import { ApiError } from '../services/http/ApiClient';
import { ReminderQuotaStatus } from '../services/reminder/ReminderScheduler';
import { checkedWorkbenchCatalog } from '../services/workbench/WorkbenchService';
import { AttentionStore } from './AttentionStore';
import { CallStore } from './CallStore';
import { DownloadStore } from './DownloadStore';
import { DriveStore } from './DriveStore';
import { FamilyStore } from './FamilyStore';
import { ReadingStore } from './ReadingStore';
import { InventoryStore } from './InventoryStore';

const STORE_KEY: string = 'TaskReminderAppStore';
const CHAT_PAGE_SIZE = 50;
const ACTIVE_CHAT_LIMIT = 200;
const CHAT_POLL_INTERVAL_MS = 30000;
const CHAT_LIST_REFRESH_DELAY_MS = 250;

interface StoredWorkbenchCatalog {
  catalog: WorkbenchCatalog;
  prefsSupported: boolean;
}

interface StoredWorkbenchFavorites {
  favorites: string[];
  isSet: boolean;
  dirty: boolean;
}

interface StoredWorkbenchAppState {
  appKey: string;
  fieldKey: string;
  value: string;
}

class WorkbenchSession {
  readonly scope: string;
  readonly cloud: boolean;
  readonly appStateCache = new Map<string, StoredWorkbenchAppState>();
  recent: string[] = [];
  cache: StoredWorkbenchCatalog | null = null;
  loaded: boolean = false;
  restoreFlight: Promise<void> = Promise.resolve();
  loadFlight: Promise<void> | null = null;
  reloadRequested: boolean = false;
  prefsQueue: Promise<void> = Promise.resolve();
  favoritesRevision: number = 0;
  favoritesDirty: boolean = false;

  constructor(scope: string, cloud: boolean) {
    this.scope = scope;
    this.cloud = cloud;
  }
}

interface ChatTyper {
  name: string;
  timer: number;
}


export interface ExtendedQuickAddPayload extends QuickAddPayload {
  reminderOffsets?: number[] | null;
  recurringDraft?: RecurringDraft | null;
}

export interface RouteParamId {
  id: string;
}

export interface ChatThreadRouteParam {
  id: string;
  messageId?: number;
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
  @Trace chatFeatures: string[] = [];
  @Trace chatFileLimits: ChatFileLimits = normalizeChatFileLimits();
  @Trace recentEmojis: string[] = [];
  @Trace syncFeatures: string[] = [];
  @Trace authFeatures: string[] = [];
  @Trace authSessions: SessionInfo[] = [];
  @Trace loadingAuthSessions: boolean = false;

  @Trace workbenchFeatures: string[] = [];
  @Trace readingFeatures: string[] = [];
  @Trace inventoryFeatures: string[] = [];
  @Trace inventoryPhotoMaxBytes: number | null = null;
  @Trace familyFeatures: string[] = [];
  @Trace workbenchTargetVersion: number = 0;
  @Trace workbenchAppBadges: Record<string, number> = {};
  @Trace workbenchBadgeVersion: number = 0;
  @Trace workbenchCatalog: WorkbenchCatalog = createBuiltinWorkbenchCatalog();
  @Trace workbenchSource: WorkbenchCatalogSource = 'builtin';
  @Trace workbenchPrefsSupported: boolean = false;
  @Trace workbenchFavorites: string[] = [];
  @Trace workbenchFavoritesSet: boolean = false;
  @Trace workbenchRecent: string[] = [];
  @Trace workbenchMaxTabs: number = WORKBENCH_DEFAULT_MAX_TABS;
  @Trace workbenchOpenTabs: string[] = [];
  @Trace private activeWorkbenchKey: string = '';
  @Trace workbenchLoading: boolean = false;
  @Trace workbenchLoadError: string = '';
  @Trace workbenchPrefsError: string = '';
  @Trace workbenchAppStateVersion: number = 0;
  @Trace showCalendarLunar: boolean = true;
  @Trace showCalendarFamily: boolean = true;
  private readonly pendingWorkbenchTargets = new Map<string, WorkbenchTarget>();
  @Trace quietEnabled: boolean = false;
  @Trace quietStart: string = '22:00';
  @Trace quietEnd: string = '07:00';
  @Trace chatNotificationEnabled: boolean = true;
  @Trace chatSoundEnabled: boolean = true;
  @Trace chatShowContent: boolean = false;
  @Trace chatEffectsEnabled: boolean = true;

  @Trace syncStatus: SyncStatusCodeValue = SyncStatusCode.LOCAL;
  @Trace serverSeq: number = 0;
  @Trace sseConnected: boolean = false;
  @Trace lastSyncText: string = '尚未同步';
  @Trace syncOfflineReason: string = '';
  @Trace syncRetryInSeconds: number = 0;

  @Trace notificationEnabled: boolean = false;
  @Trace agentAvailable: boolean = false;
  @Trace scheduledReminders: number = 0;
  @Trace maxReminderSlots: number = MAX_AGENT_REMINDER_SLOTS;
  @Trace reminderLastError: string = '';
  @Trace reminderStatus: ReminderQuotaStatus = {
    notificationEnabled: false, agentAvailable: false, scheduledCount: 0,
    maxSlots: MAX_AGENT_REMINDER_SLOTS, lastError: null
  };
  @Trace pendingTarget: NotificationTarget | null = null;

  @Trace tasks: SyncTaskRow[] = [];
  @Trace deletedTasks: SyncTaskRow[] = [];
  @Trace recurrings: SyncRecurringTaskRow[] = [];
  @Trace private recurringAsOf: Date = now();

  @Computed
  get recurringSchedule(): SyncRecurringTaskRow[] {
    const ref = this.recurringAsOf;
    return this.recurrings.map((row: SyncRecurringTaskRow): SyncRecurringTaskRow => recurringForDisplay(row, ref));
  }

  @Trace deletedRecurrings: SyncRecurringTaskRow[] = [];
  @Trace records: SyncReminderRecordRow[] = [];
  @Trace timeSessions: SyncTimeSessionRow[] = [];
  @Trace reviewPrefs: ReviewPrefs = DEFAULT_REVIEW_PREFS;
  @Trace reviewState: ReviewState = parseReviewState(null);
  @Trace activeReviewRequest: ReviewRequest | null = null;

  @Trace conversations: ChatConversationSummary[] = [];
  @Trace activeConversationId: string = '';
  @Trace activeMessages: ChatMessage[] = [];
  @Trace activePendingMessages: PendingChatMessage[] = [];
  @Trace chatAttachmentPreparation: ChatAttachmentPreparation | null = null;
  @Trace activeHasNewer: boolean = false;
  @Trace activeHasOlder: boolean = false;
  @Trace chatUnreadTotal: number = 0;
  @Trace chatDraftRevision: number = 0;
  @Trace activeTypingText: string = '';
  @Trace activePins: ChatPinnedMessage[] = [];
  // 刚到达或刚发出的消息（不含历史与补拉），会话页据此触发特效。
  @Trace liveChatMessage: ChatMessage | null = null;
  // 收藏有变化（含其他设备）时递增，收藏页据此刷新。
  @Trace chatFavoritesVersion: number = 0;
  @Trace myAvatar: string | null = null;
  @Trace avatarCacheRevision: number = 0;
  @Trace avatarMapRevision: number = 0;
  @Trace chatFileCacheRevision: number = 0;
  @Trace chatCacheSizeBytes: number = 0;
  @Trace chatCacheFileCount: number = 0;
  @Trace private downloadingChatHashes: string[] = [];

  @Trace showQuickAdd: boolean = false;
  @Trace quickAddInitialText: string = '';
  @Trace activeTabIndex: number = 0;
  @Trace tasksSegmentIndex: number = 0;

  private appContext: common.UIAbilityContext | null = null;
  private toastTimer: number = -1;
  private dataAccount: TaskDao | null = null;
  private localDataRevision = 0;
  private authAccountRevision = 0;
  private revokedDuringAuthSessionRefresh: Set<string> | null = null;
  private workbenchOpened = false;
  private workbenchTabUsage: string[] = [];
  private workbenchMaxTabsWrites: number = 0;
  private workbenchSession: WorkbenchSession | null = null;
  private needsReviewCheck = true;
  private pendingOffworkReview: ReviewRequest | null = null;
  private readonly chatVisibility = new Map<string, ChatVisibility>();
  private readonly chatDrafts = new Map<string, string>();
  private readonly pendingChat = new Map<string, PendingChatMessage[]>();
  private readonly chatDeliveries = new Map<string, Promise<void>>();
  private chatPreparationRevision = 0;
  private readonly sendingChatIds = new Set<string>();
  private readonly chatDownloads = new Map<string, number>();
  private readonly chatTypers = new Map<string, Map<string, ChatTyper>>();
  private readonly chatTypingSentAt = new Map<string, number>();
  private readonly chatRecalls = new Map<number, ChatRecall>();
  private readonly conversationReconciliations = new Set<string>();
  private readonly pendingConversationReconciliations = new Set<string>();
  private recentEmojiWrites = 0;
  private chatListRefreshTimer = -1;
  private chatListRefreshRunning = false;
  private chatListRefreshRequested = false;
  private readonly userAvatars = new Map<string, string | null>();
  private readonly avatarVersions = new Map<string, number>();
  private avatarVersion = 0;
  private avatarRefresh: Promise<void> | null = null;
  private chatSessionRevision = 0;
  private activeConversationToken = 0;
  private chatPollTimer = -1;
  private pinsRevision = 0;
  private chatPollWindow = -1;
  private conversationListRevision = 0;
  private chatWindowRevision = 0;
  private chatRevalidationRevision = 0;
  private activeBeforeId = 0;
  private activeNewestEventId = 0;
  private keepOlderChatHistory = false;
  private loadingChatAround = false;
  private loadingOlderChat = false;
  private latestChatEvents: ChatMessage[] | null = null;

  static obtain(): AppStore {
    const instance = AppStorageV2.connect(AppStore, STORE_KEY, (): AppStore => new AppStore());
    return instance !== undefined ? instance : new AppStore();
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    this.appContext = context;
    CallStore.obtain().init(context, {
      currentUserId: (): string => this.userId,
      shouldRing: (muted: boolean): boolean =>
        !muted && !(this.quietEnabled && isQuietTime(this.quietStart, this.quietEnd)),
      showToast: (message: string): void => this.showToast(message)
    });
    const runtime = AppRuntime.getInstance();
    const callbacks: RuntimeCallbacks = {
      onSyncStatusChange: (status: SyncStatusCode, seq: number): void => {
        this.syncStatus = status;
        this.serverSeq = seq;
        if (status === SyncStatusCode.CONNECTED) {
          this.lastSyncText = `${formatTimeHM(now())} 同步`;
        }
      },
      onServerCapabilitiesChange: (chatEnabled: boolean, syncFeatures: string[], chatFeatures: string[],
        chatFileLimits: ChatFileLimits, authFeatures: string[], workbenchFeatures: string[], inventoryFeatures: string[],
        inventoryPhotoMaxBytes: number | null, readingFeatures: string[], familyFeatures: string[]): void => {
        const becameAvailable = !this.chatEnabled && chatEnabled;
        const hadAvatars = this.canChatAvatars;
        const hadDrive = this.supportsChatDrive();
        this.chatEnabled = chatEnabled;
        this.syncFeatures = syncFeatures;
        this.chatFeatures = chatFeatures;
        if (hadDrive && !this.supportsChatDrive()) {
          DriveStore.obtain().reset();
        }
        this.chatFileLimits = chatFileLimits;
        this.authFeatures = authFeatures;
        this.workbenchFeatures = workbenchFeatures;
        const hadReading = this.supportsReadingFeature(READING_FEATURE_CORE);
        this.readingFeatures = readingFeatures;
        if (hadReading && !this.supportsReadingFeature(READING_FEATURE_CORE)) {
          this.clearReadingSession();
        } else if (!hadReading && this.loggedIn && this.supportsReadingFeature(READING_FEATURE_CORE)) {
          ReadingStore.obtain().init().catch(() => {});
        }
        const hadInventory = this.supportsInventoryFeature(INVENTORY_FEATURE_CORE);
        this.inventoryFeatures = inventoryFeatures;
        this.inventoryPhotoMaxBytes = inventoryPhotoMaxBytes;
        if (hadInventory && !this.supportsInventoryFeature(INVENTORY_FEATURE_CORE)) {
          this.clearInventorySession();
        } else if (!hadInventory && this.loggedIn && this.supportsInventoryFeature(INVENTORY_FEATURE_CORE)) {
          InventoryStore.obtain().init().catch(() => {});
        }
        const hadFamily = this.supportsFamilyFeature(FAMILY_FEATURE_CORE);
        this.familyFeatures = familyFeatures;
        if (hadFamily && !this.supportsFamilyFeature(FAMILY_FEATURE_CORE)) {
          this.clearFamilySession();
        } else if (!hadFamily && this.loggedIn && this.supportsFamilyFeature(FAMILY_FEATURE_CORE)) {
          FamilyStore.obtain().init().catch(() => {});
        }
        if (this.loggedIn) {
          AttentionStore.obtain().notifyAppChanged('all');
        }
        if (!this.canChatTyping) {
          this.clearChatTyping();
        }
        if ((becameAvailable || (!hadAvatars && this.canChatAvatars)) && this.loggedIn) {
          this.refreshConversations().catch(() => {});
        }
      },
      onDriveEvent: (event: DriveEventPayload | null): void => {
        if (this.loggedIn && this.supportsChatDrive()) {
          DriveStore.obtain().handleDriveEvent(event);
        }
      },
      onReadingEvent: (event: ReadingEventPayload | null): void => {
        ReadingStore.obtain().handleEvent(event).catch(() => {});
        AttentionStore.obtain().notifyAppChanged('reading');
      },
      onInventoryEvent: (event: InventoryEventPayload | null): void => {
        InventoryStore.obtain().handleEvent(event).catch(() => {});
        FamilyStore.obtain().handleInventoryEvent(event);
        AttentionStore.obtain().notifyAppChanged('inventory');
      },
      onFamilyEvent: (event: FamilyEventPayload | null): void => {
        FamilyStore.obtain().handleFamilyEvent(event);
        AttentionStore.obtain().notifyAppChanged('family');
      },
      onWorkbenchChanged: (): void => {
        if (this.workbenchOpened) {
          this.loadWorkbench(true).catch(() => {});
        }
      },
      onRecoveryStatusChange: (reason: string, retryInSeconds: number): void => {
        this.syncOfflineReason = reason;
        this.syncRetryInSeconds = retryInSeconds;
      },
      onDataChanged: (): void => {
        this.reloadLocalData().catch(() => {});
      },
      onSseStateChange: (connected: boolean): void => {
        this.sseConnected = connected;
        if (!connected) {
          this.clearChatTyping();
        }
      },
      onChatEvent: (event: ChatEventPayload): void => {
        this.handleChatEvent(event);
      },
      onChatReconnect: (): void => {
        this.refreshConversations().catch(() => {});
        this.revalidateActiveChat().catch(() => {});
        this.loadActivePins(this.activeConversationId).catch(() => {});
        this.chatFavoritesVersion++;
        if (this.canChatCall) {
          CallStore.obtain().checkRinging().catch(() => {});
        }
        this.retryFailedPendingChatMessages();
      },
      onChatAccountClosed: (): void => {
        this.clearFamilySession();
        this.clearInventorySession();
        this.clearReadingSession();
        AttentionStore.obtain().reset();
        DownloadStore.obtain().reset();
        this.clearWorkbenchSession();
        this.clearChatSession();
        this.clearAuthSessions();
      },
      onAuthRequired: (): void => {
        this.syncStatus = SyncStatusCode.AUTH_REQUIRED;
        this.loggedIn = false;
        this.clearWorkbenchSession();
        this.clearLocalData();
        this.showToast('登录会话已失效，请重新登录');
      },
      onReminderQuotaChange: (status: ReminderQuotaStatus): void => {
        this.updateReminderQuota(status);
      },
      onReminderFired: (_title: string, content: string): void => {
        this.recurringAsOf = now();
        this.showToast('提醒：' + content);
      },
      onForeground: (): void => {
        this.recurringAsOf = now();
        this.checkPendingReview();
        if (this.loggedIn) {
          AttentionStore.obtain().onForeground();
        }
      },
      onReviewDue: (scope: ReviewScope, key: string): void => {
        this.pendingOffworkReview = { scope: scope, key: key };
        this.evaluatePendingReview();
      }
    };
    runtime.setCallbacks(callbacks);
    try {
      await runtime.bootstrap(context);
      this.syncPrefsToState();
      this.refreshChatCacheStats().catch(() => {});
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
    if (this.serverUrl !== snap.serverUrl || this.userId !== snap.activeUserId) {
      this.clearAuthSessions();
      this.clearInventorySession();
      this.clearReadingSession();
    }
    this.serverUrl = snap.serverUrl;
    this.deviceId = snap.deviceId;
    this.userId = snap.activeUserId;
    this.username = snap.activeUsername;
    this.nickname = snap.activeNickname.length > 0 ? snap.activeNickname : snap.activeUsername;
    this.role = snap.activeRole;
    this.themeMode = snap.themeMode;
    this.chatEnabled = snap.chatEnabled;
    this.chatFeatures = snap.chatFeatures;
    this.chatFileLimits = snap.chatFileLimits;
    if (this.recentEmojiWrites === 0) {
      this.recentEmojis = snap.recentEmojis;
    }
    this.syncFeatures = snap.syncFeatures;
    this.authFeatures = snap.authFeatures;
    this.workbenchFeatures = snap.workbenchFeatures;
    if (this.workbenchMaxTabsWrites === 0) {
      this.applyWorkbenchMaxTabs(snap.workbenchMaxTabs);
    }
    if (this.supportsReadingFeature(READING_FEATURE_CORE) && !snap.readingFeatures.includes(READING_FEATURE_CORE)) {
      this.clearReadingSession();
    }
    this.readingFeatures = snap.readingFeatures;
    this.inventoryFeatures = snap.inventoryFeatures;
    this.inventoryPhotoMaxBytes = snap.inventoryPhotoMaxBytes;
    this.familyFeatures = snap.familyFeatures;
    this.showCalendarLunar = snap.showCalendarLunar;
    this.showCalendarFamily = snap.showCalendarFamily;
    this.quietEnabled = snap.quietEnabled;
    this.quietStart = snap.quietStart;
    this.quietEnd = snap.quietEnd;
    this.chatNotificationEnabled = snap.chatNotificationEnabled;
    this.chatSoundEnabled = snap.chatSoundEnabled;
    this.chatShowContent = snap.chatShowContent;
    this.chatEffectsEnabled = snap.chatEffectsEnabled;
    this.reviewPrefs = snap.reviewPrefs;
    this.loggedIn = snap.activeUserId.length > 0;
    if (this.loggedIn && this.supportsReadingFeature(READING_FEATURE_CORE)) {
      ReadingStore.obtain().init().catch(() => {});
    }
    if (this.loggedIn && this.supportsInventoryFeature(INVENTORY_FEATURE_CORE)) {
      InventoryStore.obtain().init().catch(() => {});
    }
    if (this.loggedIn && this.supportsFamilyFeature(FAMILY_FEATURE_CORE)) {
      FamilyStore.obtain().setOnBoardsChanged((): void => {
        AttentionStore.obtain().recomputeNow();
      });
      FamilyStore.obtain().init().catch(() => {});
    }
    if (this.loggedIn) {
      this.loadWorkbench().catch(() => {});
      AttentionStore.obtain().init().catch(() => {});
    } else if (this.workbenchOpened) {
      this.loadWorkbench().catch(() => {});
    }
  }

  supportsWorkbenchFeature(feature: string): boolean {
    return this.workbenchFeatures.includes(feature);
  }

  supportsReadingFeature(feature: string): boolean {
    return this.readingFeatures.includes(feature);
  }

  supportsInventoryFeature(feature: string): boolean {
    return this.inventoryFeatures.includes(feature);
  }

  supportsFamilyFeature(feature: string): boolean {
    return this.familyFeatures.includes(feature);
  }

  getWorkbenchAppBadge(key: string): number {
    if (key === 'inventory' || key === 'reading' || key === 'family') {
      return AttentionStore.obtain().getBadgeCount(key);
    }
    const count = this.workbenchAppBadges[key];
    return typeof count === 'number' ? count : 0;
  }

  setWorkbenchAppBadge(key: string, count: number): void {
    if (!/^[a-z0-9][a-z0-9-]*$/.test(key)) {
      return;
    }
    const next = Number.isFinite(count) ? Math.max(0, Math.floor(count)) : 0;
    if (this.getWorkbenchAppBadge(key) === next) {
      return;
    }
    const badges: Record<string, number> = {};
    for (const appKey of Object.keys(this.workbenchAppBadges)) {
      if (appKey !== key) {
        badges[appKey] = this.workbenchAppBadges[appKey];
      }
    }
    if (next > 0) {
      badges[key] = next;
    }
    this.workbenchAppBadges = badges;
    this.workbenchBadgeVersion++;
  }

  async createInventoryTodo(request: InventoryTodoRequest): Promise<InventoryTodoResult> {
    const result = await AppRuntime.getInstance().createInventoryTodo(request);
    await this.reloadLocalData();
    return result;
  }

  private clearInventorySession(): void {
    InventoryStore.obtain().reset();
    this.setWorkbenchAppBadge('inventory', 0);
  }

  private clearReadingSession(): void {
    ReadingStore.obtain().reset();
    this.setWorkbenchAppBadge('reading', 0);
  }

  private clearFamilySession(): void {
    FamilyStore.obtain().reset();
    this.setWorkbenchAppBadge('family', 0);
  }

  async createReadingDailyReminder(request: ReadingDailyReminderRequest): Promise<SyncRecurringTaskRow> {
    return this.createRecurring(readingReminderDraft(request));
  }

  loadWorkbench(force: boolean = false): Promise<void> {
    this.workbenchOpened = true;
    const session = this.ensureWorkbenchSession();
    if (session.loadFlight !== null) {
      session.reloadRequested = session.reloadRequested || force;
      return session.loadFlight;
    }
    if (session.loaded && !force) {
      return Promise.resolve();
    }
    const flight = this.runWorkbenchLoad(session).finally(() => {
      session.loadFlight = null;
      if (this.workbenchSession === session) {
        this.workbenchLoading = false;
      }
    });
    session.loadFlight = flight;
    return flight;
  }

  getVisibleWorkbenchApps(): WorkbenchAppInfo[] {
    return visibleWorkbenchApps(this.workbenchCatalog.apps, REGISTERED_WORKBENCH_APP_KEYS, WORKBENCH_PROTOCOL_VERSION);
  }

  getWorkbenchAppByKey(key: string): WorkbenchAppInfo | null {
    return this.getVisibleWorkbenchApps().find((app: WorkbenchAppInfo): boolean => app.key === key) ?? null;
  }

  getWorkbenchCategoryName(categoryKey: string): string {
    return this.workbenchCatalog.categories.find((category: WorkbenchCategory): boolean =>
      category.key === categoryKey)?.name ?? '其他';
  }

  getWorkbenchCategoryTabs(): WorkbenchCategoryTab[] {
    return workbenchCategoryTabs(this.workbenchCatalog.categories, this.getVisibleWorkbenchApps());
  }

  getEffectiveWorkbenchFavorites(): string[] {
    return this.workbenchFavoritesSet ? this.workbenchFavorites.slice() :
      this.getVisibleWorkbenchApps().filter((app: WorkbenchAppInfo): boolean => app.featured)
        .map<string>((app: WorkbenchAppInfo): string => app.key);
  }

  getFavoriteWorkbenchApps(): WorkbenchAppInfo[] {
    return resolveWorkbenchFavorites(this.getEffectiveWorkbenchFavorites(), this.getVisibleWorkbenchApps());
  }

  getRecentWorkbenchApps(): WorkbenchAppInfo[] {
    return resolveWorkbenchFavorites(this.workbenchRecent, this.getVisibleWorkbenchApps());
  }

  isWorkbenchFavorite(key: string): boolean {
    return this.getEffectiveWorkbenchFavorites().includes(key);
  }

  async setWorkbenchFavorites(keys: string[]): Promise<void> {
    const favorites = normalizeWorkbenchFavorites(keys);
    const session = this.ensureWorkbenchSession();
    await session.restoreFlight;
    await this.applyWorkbenchFavorites(session, favorites);
  }

  async toggleWorkbenchFavoriteApp(key: string): Promise<void> {
    const session = this.ensureWorkbenchSession();
    await session.restoreFlight;
    if (this.workbenchSession === session) {
      await this.applyWorkbenchFavorites(session, toggleWorkbenchFavorite(this.getEffectiveWorkbenchFavorites(), key));
    }
  }

  private updateWorkbenchTabs(tabs: string[]): void {
    this.workbenchOpenTabs = tabs;
    this.workbenchTabUsage = this.workbenchTabUsage.filter((key: string): boolean => tabs.includes(key));
  }

  private applyWorkbenchMaxTabs(maxTabs: number): void {
    this.workbenchMaxTabs = normalizeWorkbenchMaxTabs(maxTabs);
    if (this.workbenchOpenTabs.length > this.workbenchMaxTabs) {
      this.updateWorkbenchTabs(trimWorkbenchTabs(this.workbenchOpenTabs, this.workbenchMaxTabs,
        this.workbenchTabUsage, this.workbenchActiveApp || null));
    }
  }

  async setWorkbenchMaxTabs(maxTabs: number): Promise<void> {
    this.applyWorkbenchMaxTabs(maxTabs);
    this.workbenchMaxTabsWrites++;
    try {
      await AppRuntime.getInstance().getPrefs().setWorkbenchMaxTabs(this.workbenchMaxTabs);
    } finally {
      this.workbenchMaxTabsWrites--;
    }
  }

  resetWorkbenchSettings(): Promise<void> {
    return this.setWorkbenchMaxTabs(WORKBENCH_DEFAULT_MAX_TABS);
  }

  get workbenchActiveApp(): string {
    return this.activeWorkbenchKey;
  }

  // 兼容标签栏直接赋值切换应用，同步记录使用顺序。
  set workbenchActiveApp(key: string) {
    if (key === '') {
      this.goWorkbenchHome();
    } else {
      this.activateWorkbenchApp(key);
    }
  }

  activateWorkbenchApp(key: string): void {
    if (this.workbenchOpenTabs.includes(key)) {
      this.activeWorkbenchKey = key;
      this.workbenchTabUsage = touchWorkbenchTab(this.workbenchTabUsage, key);
    }
  }

  openWorkbenchApp(key: string, target?: WorkbenchTarget): void {
    const session = this.ensureWorkbenchSession();
    if (this.getWorkbenchAppByKey(key) === null) {
      return;
    }
    if (target !== undefined) {
      this.pendingWorkbenchTargets.set(key, target);
      this.workbenchTargetVersion++;
    }
    this.updateWorkbenchTabs(openWorkbenchTab(this.workbenchOpenTabs, key, this.workbenchMaxTabs,
      this.workbenchTabUsage));
    this.activateWorkbenchApp(key);
    session.recent = pushWorkbenchRecent(session.recent, key);
    this.workbenchRecent = session.recent;
    session.restoreFlight.then(() => this.writeWorkbenchJson(session, 'recent', JSON.stringify(session.recent)))
      .catch(() => Logger.warn('AppStore', '保存工作台最近使用失败'));
  }

  openWorkbenchTarget(target: WorkbenchTarget): void {
    this.activeTabIndex = 2;
    this.openWorkbenchApp(target.app, target);
  }

  peekWorkbenchTarget(appKey: string): WorkbenchTarget | null {
    return this.pendingWorkbenchTargets.get(appKey) ?? null;
  }

  consumeWorkbenchTarget(appKey: string): WorkbenchTarget | null {
    const target = this.pendingWorkbenchTargets.get(appKey) ?? null;
    if (target !== null) {
      this.pendingWorkbenchTargets.delete(appKey);
    }
    return target;
  }

  closeWorkbenchApp(key: string): void {
    const next = nextActiveAfterCloseWorkbenchTab(this.workbenchOpenTabs, key,
      this.workbenchActiveApp || null) ?? '';
    this.updateWorkbenchTabs(this.workbenchOpenTabs.filter((item: string): boolean => item !== key));
    this.workbenchActiveApp = next;
  }

  goWorkbenchHome(): void {
    this.activeWorkbenchKey = '';
  }

  getWorkbenchAppState(appKey: string, fieldKey: string, fallback: string = ''): string {
    // 读入恢复后的状态或本机更新时，让调用方重新取值。
    return this.workbenchAppStateVersion > 0 ?
      this.workbenchSession?.appStateCache.get(this.workbenchAppStateKey(appKey, fieldKey))?.value ?? fallback : fallback;
  }

  setWorkbenchAppState(appKey: string, fieldKey: string, value: string): void {
    const session = this.ensureWorkbenchSession();
    const key = this.workbenchAppStateKey(appKey, fieldKey);
    const entry: StoredWorkbenchAppState = { appKey: appKey, fieldKey: fieldKey, value: value };
    session.appStateCache.set(key, entry);
    this.workbenchAppStateVersion++;
    session.restoreFlight.then(() => this.writeWorkbenchJson(session, 'appState',
      JSON.stringify(Array.from(session.appStateCache.values()))))
      .catch(() => Logger.warn('AppStore', '保存工作台应用状态失败'));
  }

  private workbenchAppStateKey(appKey: string, fieldKey: string): string {
    return JSON.stringify([appKey, fieldKey]);
  }

  private ensureWorkbenchSession(): WorkbenchSession {
    const runtime = AppRuntime.getInstance();
    const settings = runtime.getPrefs().getSnapshot();
    const cloud = runtime.hasActiveAccount() && settings.activeUserId !== '';
    const scope = cloud ? JSON.stringify([settings.serverUrl, settings.activeUserId]) : 'local';
    const current = this.workbenchSession;
    if (current !== null && current.scope === scope) {
      return current;
    }
    this.clearWorkbenchSession();
    const session = new WorkbenchSession(scope, cloud);
    this.workbenchSession = session;
    this.workbenchPrefsSupported = cloud && settings.workbenchFeatures.includes(WORKBENCH_FEATURE_PREFS);
    session.restoreFlight = this.restoreWorkbenchSession(session);
    return session;
  }

  private clearWorkbenchSession(): void {
    if (this.workbenchSession === null) {
      return;
    }
    this.workbenchSession = null;
    this.workbenchCatalog = createBuiltinWorkbenchCatalog();
    this.workbenchSource = 'builtin';
    this.workbenchPrefsSupported = false;
    this.workbenchFavorites = [];
    this.workbenchFavoritesSet = false;
    this.workbenchRecent = [];
    this.workbenchOpenTabs = [];
    this.workbenchTabUsage = [];
    this.goWorkbenchHome();
    this.workbenchLoading = false;
    this.workbenchLoadError = '';
    this.workbenchPrefsError = '';
    this.workbenchAppStateVersion++;
  }

  private async readWorkbenchJson<T>(session: WorkbenchSession, name: string): Promise<T | null> {
    try {
      const raw = await AppRuntime.getInstance().getPrefs().readWorkbenchJson(session.scope, name);
      return raw === '' ? null : JSON.parse(raw) as T | null;
    } catch {
      return null;
    }
  }

  private writeWorkbenchJson(session: WorkbenchSession, name: string, raw: string): Promise<void> {
    return AppRuntime.getInstance().getPrefs().writeWorkbenchJson(session.scope, name, raw);
  }

  private async restoreWorkbenchSession(session: WorkbenchSession): Promise<void> {
    const stored = await this.readWorkbenchJson<StoredWorkbenchFavorites>(session, 'favorites');
    const cache = await this.readWorkbenchJson<StoredWorkbenchCatalog>(session, 'catalog');
    const recent = normalizeWorkbenchFavorites(await this.readWorkbenchJson<string[]>(session, 'recent'));
    const appState = await this.readWorkbenchJson<StoredWorkbenchAppState[]>(session, 'appState');
    for (let index = session.recent.length - 1; index >= 0; index--) {
      const key = session.recent[index];
      const prior = recent.indexOf(key);
      if (prior >= 0) {
        recent.splice(prior, 1);
      }
      recent.unshift(key);
    }
    session.recent = recent.slice(0, WORKBENCH_MAX_RECENT);
    if (Array.isArray(appState)) {
      for (const entry of appState) {
        if (entry && typeof entry.appKey === 'string' && typeof entry.fieldKey === 'string' &&
          typeof entry.value === 'string') {
          const key = this.workbenchAppStateKey(entry.appKey, entry.fieldKey);
          if (!session.appStateCache.has(key)) {
            session.appStateCache.set(key, entry);
          }
        }
      }
    }
    const catalog = checkedWorkbenchCatalog(cache?.catalog);
    if (catalog !== null) {
      session.cache = { catalog: catalog, prefsSupported: cache?.prefsSupported === true };
    }
    if (this.workbenchSession === session) {
      session.favoritesDirty = stored?.dirty === true && Array.isArray(stored.favorites);
      this.workbenchFavoritesSet = stored?.isSet === true && Array.isArray(stored.favorites);
      this.workbenchFavorites = normalizeWorkbenchFavorites(stored?.favorites);
      this.workbenchRecent = session.recent;
      this.workbenchAppStateVersion++;
      if (session.cache !== null && !session.loaded) {
        this.workbenchCatalog = session.cache.catalog;
        this.workbenchSource = 'cache';
        this.workbenchPrefsSupported = session.cache.prefsSupported;
      }
    }
  }

  private async runWorkbenchLoad(session: WorkbenchSession): Promise<void> {
    this.workbenchLoading = true;
    await session.restoreFlight;
    while (this.workbenchSession === session) {
      session.reloadRequested = false;
      await this.refreshWorkbenchCatalog(session);
      if (!session.reloadRequested) {
        break;
      }
    }
  }

  private async refreshWorkbenchCatalog(session: WorkbenchSession): Promise<void> {
    const runtime = AppRuntime.getInstance();
    try {
      let catalog = createBuiltinWorkbenchCatalog();
      let source: WorkbenchCatalogSource = 'builtin';
      let prefsSupported = false;
      if (session.cloud) {
        const settings = runtime.getPrefs().getSnapshot();
        const health = await runtime.checkHealth(settings.serverUrl);
        if (this.workbenchSession !== session) {
          return;
        }
        const features = health.workbenchFeatures ?? [];
        prefsSupported = features.includes(WORKBENCH_FEATURE_PREFS);
        if (features.includes(WORKBENCH_FEATURE_CATALOG)) {
          catalog = await runtime.getWorkbenchService().getCatalog();
          source = 'server';
        }
      }
      if (this.workbenchSession !== session) {
        return;
      }
      this.workbenchCatalog = catalog;
      this.workbenchSource = source;
      this.workbenchPrefsSupported = prefsSupported;
      this.workbenchLoadError = '';
      const cache: StoredWorkbenchCatalog = { catalog: catalog, prefsSupported: prefsSupported };
      session.cache = cache;
      if (session.cloud) {
        this.writeWorkbenchJson(session, 'catalog', JSON.stringify(cache))
          .catch(() => Logger.warn('AppStore', '保存工作台目录缓存失败'));
      }
    } catch (error) {
      if (this.workbenchSession !== session) {
        return;
      }
      const cache = session.cache;
      this.workbenchCatalog = cache?.catalog ?? createBuiltinWorkbenchCatalog();
      this.workbenchSource = cache !== null ? 'cache' : 'builtin';
      this.workbenchPrefsSupported = cache?.prefsSupported ?? this.supportsWorkbenchFeature(WORKBENCH_FEATURE_PREFS);
      this.workbenchLoadError = cache !== null ? '暂时连不上云端服务，显示的是上次的应用目录' :
        '加载工作台目录失败，已显示内置应用：' + (error as Error).message;
    }
    session.loaded = true;
    const visible = this.getVisibleWorkbenchApps().map<string>((app: WorkbenchAppInfo): string => app.key);
    this.updateWorkbenchTabs(this.workbenchOpenTabs.filter((key: string): boolean => visible.includes(key)));
    if (!visible.includes(this.workbenchActiveApp)) {
      this.goWorkbenchHome();
    }
    if (this.workbenchLoadError === '') {
      await this.syncWorkbenchFavorites(session);
    }
  }

  private persistWorkbenchFavorites(session: WorkbenchSession): Promise<void> {
    const stored: StoredWorkbenchFavorites = {
      favorites: this.workbenchFavorites,
      isSet: this.workbenchFavoritesSet,
      dirty: session.favoritesDirty
    };
    return this.writeWorkbenchJson(session, 'favorites', JSON.stringify(stored));
  }

  private async applyWorkbenchFavorites(session: WorkbenchSession, favorites: string[]): Promise<void> {
    if (this.workbenchSession !== session) {
      return;
    }
    this.workbenchFavorites = favorites;
    this.workbenchFavoritesSet = true;
    session.favoritesDirty = session.cloud;
    session.favoritesRevision++;
    try {
      await this.persistWorkbenchFavorites(session);
      if (this.workbenchSession === session) {
        this.workbenchPrefsError = this.workbenchPrefsSupported && this.workbenchLoadError !== '' ?
          '常用应用已保存在本机，连上云端后再同步' : '';
        await this.syncWorkbenchFavorites(session);
      }
    } catch {
      if (this.workbenchSession === session) {
        this.workbenchPrefsError = '保存工作台常用应用失败';
      }
    }
  }

  private syncWorkbenchFavorites(session: WorkbenchSession): Promise<void> {
    const sync = session.prefsQueue.then(async () => {
      if (this.workbenchSession !== session || !this.workbenchPrefsSupported || this.workbenchSource === 'cache' ||
        this.workbenchLoadError !== '') {
        return;
      }
      const revision = session.favoritesRevision;
      const dirty = session.favoritesDirty;
      const service = AppRuntime.getInstance().getWorkbenchService();
      try {
        const saved = dirty ? await service.savePrefs(this.workbenchFavorites) : await service.getPrefs();
        if (this.workbenchSession !== session || revision !== session.favoritesRevision) {
          return;
        }
        this.workbenchFavorites = normalizeWorkbenchFavorites(saved.favorites);
        this.workbenchFavoritesSet = dirty || Boolean(saved.updatedAt);
        session.favoritesDirty = false;
        await this.persistWorkbenchFavorites(session);
        if (this.workbenchSession === session && revision === session.favoritesRevision) {
          this.workbenchPrefsError = '';
        }
      } catch (error) {
        if (this.workbenchSession === session && revision === session.favoritesRevision) {
          this.workbenchPrefsError = (dirty ? '常用应用已保存在本机，连上云端后再同步：' : '常用应用同步失败：') +
            (error as Error).message;
        }
      }
    });
    session.prefsQueue = sync;
    return sync;
  }

  async checkHealth(serverUrl: string): Promise<HealthResponse> {
    const result = await AppRuntime.getInstance().checkHealth(serverUrl);
    return result;
  }

  get canQrLogin(): boolean {
    return this.supportsAuthFeature(AUTH_FEATURE_QR_LOGIN);
  }

  supportsAuthFeature(feature: string): boolean {
    return this.authFeatures.includes(feature);
  }

  async ensureQrLoginSupported(): Promise<boolean> {
    if (this.canQrLogin) {
      return true;
    }
    try {
      await AppRuntime.getInstance().checkHealth(this.serverUrl);
    } catch (error) {
      // Keep the last known capabilities if the server is unreachable.
    }
    return this.canQrLogin;
  }

  async scanQrLogin(rawOrCode: string): Promise<QrLoginScanInfo> {
    const parsed = parseQrLoginContent(rawOrCode);
    if (!parsed.ok) {
      throw new Error(parsed.errorMessage);
    }
    const accountRevision = this.authAccountRevision;
    const supported = await this.ensureQrLoginSupported();
    if (accountRevision !== this.authAccountRevision) {
      throw new Error('会话已切换');
    }
    if (!supported) {
      throw new Error('服务器版本过旧，暂不支持扫码登录');
    }
    try {
      const result = await AppRuntime.getInstance().scanQrLogin(parsed.code);
      if (accountRevision !== this.authAccountRevision) {
        throw new Error('会话已切换');
      }
      return result;
    } catch (error) {
      if (error instanceof ApiError) {
        throw new Error(formatQrLoginError(error.statusCode, error.message));
      }
      throw error as Error;
    }
  }

  async confirmQrLogin(code: string): Promise<void> {
    try {
      await AppRuntime.getInstance().confirmQrLogin(code);
    } catch (error) {
      if (error instanceof ApiError) {
        throw new Error(formatQrLoginError(error.statusCode, error.message));
      }
      throw error as Error;
    }
  }

  async rejectQrLogin(code: string): Promise<void> {
    await AppRuntime.getInstance().rejectQrLogin(code);
  }

  async refreshAuthSessions(): Promise<SessionInfo[]> {
    const accountRevision = this.authAccountRevision;
    const revokedIds = new Set<string>();
    this.revokedDuringAuthSessionRefresh = revokedIds;
    this.loadingAuthSessions = true;
    try {
      const sessions = await AppRuntime.getInstance().listAuthSessions();
      if (this.revokedDuringAuthSessionRefresh !== revokedIds || !this.isCurrentAuthAccount(accountRevision)) {
        return [];
      }
      const activeSessions = sessions.filter((session: SessionInfo): boolean => !revokedIds.has(session.id));
      activeSessions.sort((left: SessionInfo, right: SessionInfo): number => {
        if (left.isCurrent !== right.isCurrent) {
          return left.isCurrent ? -1 : 1;
        }
        const leftTime = parseUtcIso(left.lastUsedAt)?.getTime() ?? Number.MIN_SAFE_INTEGER;
        const rightTime = parseUtcIso(right.lastUsedAt)?.getTime() ?? Number.MIN_SAFE_INTEGER;
        return rightTime - leftTime;
      });
      this.authSessions = activeSessions;
      return activeSessions;
    } finally {
      if (this.revokedDuringAuthSessionRefresh === revokedIds) {
        this.revokedDuringAuthSessionRefresh = null;
        this.loadingAuthSessions = false;
      }
    }
  }

  async revokeAuthSession(sessionId: string): Promise<void> {
    const accountRevision = this.authAccountRevision;
    await AppRuntime.getInstance().revokeAuthSession(sessionId);
    if (this.isCurrentAuthAccount(accountRevision)) {
      this.revokedDuringAuthSessionRefresh?.add(sessionId);
      this.authSessions = this.authSessions.filter((session: SessionInfo): boolean => session.id !== sessionId);
    }
  }

  private isCurrentAuthAccount(revision: number): boolean {
    const snap = AppRuntime.getInstance().getPrefs().getSnapshot();
    return revision === this.authAccountRevision && this.loggedIn &&
      snap.activeUserId === this.userId && snap.serverUrl === this.serverUrl;
  }

  private clearAuthSessions(): void {
    this.authAccountRevision++;
    this.revokedDuringAuthSessionRefresh = null;
    this.authSessions = [];
    this.loadingAuthSessions = false;
  }

  async login(serverUrl: string, username: string, password: string): Promise<UserInfo> {
    const user = await AppRuntime.getInstance().login(username, password, serverUrl);
    this.clearLocalData();
    this.syncPrefsToState();
    this.updateReminderQuota(AppRuntime.getInstance().getReminderScheduler().getStatus());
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
    this.checkPendingReview();
    this.showToast('密码已更新');
  }

  async logout(): Promise<void> {
    await AppRuntime.getInstance().logout();
    this.loggedIn = false;
    this.mustChangePassword = false;
    this.clearLocalData();
    this.pendingTarget = null;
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

  reconnectNow(): void {
    AppRuntime.getInstance().reconnectNow();
  }

  setPendingTarget(uri: string): void {
    this.pendingTarget = parseTargetUri(uri);
  }

  consumePendingTarget(): NotificationTarget | null {
    const target = this.pendingTarget;
    this.pendingTarget = null;
    return target;
  }

  async reloadLocalData(): Promise<void> {
    const runtime = AppRuntime.getInstance();
    if (!runtime.isReady() || !this.loggedIn) {
      return;
    }
    const revision = ++this.localDataRevision;
    try {
      if (runtime.getPrefs().getSnapshot().activeUserId !== this.userId) {
        return;
      }
      const taskDao = runtime.getTaskDao();
      const recurringDao = runtime.getRecurringDao();
      const recordDao = runtime.getRecordDao();
      const metaDao = runtime.getSyncMetaDao();
      const activeTasks = await taskDao.list(false);
      const trashTasks = await taskDao.listTrash();
      const activeRec = await recurringDao.list(false);
      const trashRec = await recurringDao.listTrash();
      const activeRecords = await recordDao.list(false);
      if (revision !== this.localDataRevision || !this.isCurrentDataAccount(taskDao)) {
        return;
      }
      const sessions = await runtime.listTimeSessions();
      const state = await runtime.getReviewState();
      const seq = await metaDao.getServerSeq();
      if (revision !== this.localDataRevision || !this.isCurrentDataAccount(taskDao)) {
        return;
      }
      this.serverSeq = seq;
      this.tasks = activeTasks;
      this.deletedTasks = trashTasks;
      this.recurringAsOf = now();
      this.recurrings = activeRec;
      this.deletedRecurrings = trashRec;
      this.records = activeRecords;
      this.timeSessions = sessions;
      this.reviewState = this.dataAccount === taskDao ?
        advanceReviewState(advanceReviewState(this.reviewState, 'day', state.daily), 'week', state.weekly) : state;
      this.dataAccount = taskDao;
      if (this.needsReviewCheck || this.pendingOffworkReview !== null) {
        this.evaluatePendingReview();
      }
      AttentionStore.obtain().recomputeNow();
    } catch (error) {
      Logger.warn('AppStore', `刷新本地数据失败: ${(error as Error).message}`);
    }
  }

  private clearLocalData(): void {
    this.clearFamilySession();
    this.clearReadingSession();
    this.clearInventorySession();
    AttentionStore.obtain().reset();
    DownloadStore.obtain().reset();
    this.clearChatSession();
    this.clearAuthSessions();
    this.updateReminderQuota({
      notificationEnabled: false, agentAvailable: false, scheduledCount: 0,
      maxSlots: MAX_AGENT_REMINDER_SLOTS, lastError: null
    });
    this.localDataRevision++;
    this.dataAccount = null;
    this.tasks = [];
    this.deletedTasks = [];
    this.recurrings = [];
    this.deletedRecurrings = [];
    this.records = [];
    this.timeSessions = [];
    this.reviewState = parseReviewState(null);
    this.activeReviewRequest = null;
    this.needsReviewCheck = true;
    this.pendingOffworkReview = null;
  }

  private isCurrentDataAccount(dao: TaskDao): boolean {
    const runtime = AppRuntime.getInstance();
    try {
      return this.loggedIn && runtime.getPrefs().getSnapshot().activeUserId === this.userId &&
        runtime.getTaskDao() === dao;
    } catch (error) {
      return false;
    }
  }

  supportsTimeSessions(): boolean {
    return this.supportsSyncFeature(SYNC_FEATURE_TIME_SESSIONS);
  }

  getTaskFocusSeconds(taskId: string): number {
    return focusSecondsByTask(this.timeSessions).get(taskId) ?? 0;
  }

  getFocusSummary(refDate: Date = now()): FocusSummary {
    const titles = new Map<string, string>();
    for (const task of this.tasks) {
      titles.set(task.id, task.description);
    }
    return summarizeFocus(this.timeSessions, titles, refDate);
  }

  @Computed
  get activeReviewData(): ReviewData | null {
    const request = this.activeReviewRequest;
    return request === null ? null : this.buildReview(request, now());
  }

  getActiveReviewData(): ReviewData | null {
    return this.activeReviewData;
  }

  async moveTaskQuadrant(task: SyncTaskRow, target: QuadrantKey): Promise<boolean> {
    // Re-read the row so a stale card cannot move it using obsolete priority or urgency.
    const runtime = AppRuntime.getInstance();
    const dao = runtime.getTaskDao();
    const current = await dao.getById(task.id);
    if (current === null || current.deletedAt !== null || current.status === TaskStatus.COMPLETED ||
      !this.isCurrentDataAccount(dao)) {
      return false;
    }
    const patch = quadrantChange(current, target);
    if (patch === null || await runtime.setTaskQuadrant(current.id, patch.priority, patch.urgent) === null) {
      return false;
    }
    await this.reloadLocalData();
    return true;
  }

  async createQuadrantTask(target: QuadrantKey, description: string): Promise<SyncTaskRow> {
    const title = description.trim();
    if (title === '') {
      throw new Error('待办内容不能为空');
    }
    const row = createDefaultTaskRow();
    const defaults = quadrantDefaults(target);
    row.description = title;
    row.priority = defaults.priority;
    row.urgent = defaults.urgent;
    const dao = AppRuntime.getInstance().getTaskDao();
    await dao.insert(row);
    const saved = await dao.getById(row.id);
    await this.reloadLocalData();
    return saved ?? row;
  }

  async saveReviewPrefs(prefs: ReviewPrefs): Promise<void> {
    const runtime = AppRuntime.getInstance();
    await runtime.saveReviewPrefs(prefs);
    this.reviewPrefs = runtime.getReviewPrefs();
  }

  openReview(request: ReviewRequest): void {
    if (/^\d{4}-\d{2}-\d{2}$/.test(request.key) &&
      parseBusinessDateTime(request.key + 'T00:00:00') !== null) {
      this.activeReviewRequest = { scope: request.scope, key: request.key };
    }
  }

  openManualReview(scope: ReviewScope = 'day'): void {
    const ref = now();
    const key = scope === 'week' ? weekMondayOf(addDays(ref, -7)) : formatDate(ref);
    this.openReview({ scope: scope, key: key });
  }

  async dismissActiveReview(markRead: boolean): Promise<void> {
    const request = this.activeReviewRequest;
    if (request === null) {
      return;
    }
    const account = this.dataAccount;
    if (markRead && account !== null && this.isCurrentDataAccount(account)) {
      const state = await AppRuntime.getInstance().markReviewShown(request.scope, request.key);
      if (this.isCurrentDataAccount(account)) {
        this.reviewState = advanceReviewState(advanceReviewState(this.reviewState, 'day', state.daily),
          'week', state.weekly);
      }
    }
    if (this.activeReviewRequest === request) {
      this.activeReviewRequest = null;
    }
  }

  checkPendingReview(): void {
    this.needsReviewCheck = true;
    this.evaluatePendingReview();
  }

  evaluatePendingReview(): void {
    const account = this.dataAccount;
    if (account === null || !this.isCurrentDataAccount(account) || this.mustChangePassword ||
      !AppRuntime.getInstance().isForeground() || this.activeReviewRequest !== null) {
      return;
    }
    const ref = now();
    const today = formatDate(ref);
    const prefs = this.reviewPrefs;
    const offworkAt = parseBusinessDateTime(today + 'T' + prefs.offworkTime);
    const allowOffwork = offworkAt !== null && (!this.quietEnabled ||
      (!isQuietTime(this.quietStart, this.quietEnd, ref) && !isQuietTime(this.quietStart, this.quietEnd, offworkAt)));
    const workday = isChinaWorkday(ref);

    const timed = this.pendingOffworkReview;
    if (timed !== null) {
      if (timed.key !== today || timed.key <= this.reviewState.daily ||
        !allowOffwork || (!workday && prefs.workdaysOnly)) {
        this.pendingOffworkReview = null;
      } else if (!isReviewEmpty(this.buildReview(timed, ref))) {
        this.openReview(timed);
        this.pendingOffworkReview = null;
        this.needsReviewCheck = false;
        return;
      }
    }

    const effective: ReviewPrefs = {
      onFirstOpen: prefs.onFirstOpen, weekly: prefs.weekly, workdaysOnly: prefs.workdaysOnly,
      offworkTime: allowOffwork ? prefs.offworkTime : ''
    };
    let state = this.reviewState;
    // Empty sections are skipped for this check only and can become eligible as data arrives.
    for (let index = 0; index < 3; index++) {
      const request = pendingReview(effective, state, ref, workday);
      if (request === null) {
        return;
      }
      if (!isReviewEmpty(this.buildReview(request, ref))) {
        this.openReview(request);
        this.needsReviewCheck = false;
        return;
      }
      state = advanceReviewState(state, request.scope, request.key);
    }
  }

  private buildReview(request: ReviewRequest, ref: Date): ReviewData {
    const input: ReviewBuildInput = {
      now: ref, tasks: this.tasks, recurringTasks: this.recurrings, records: this.records, sessions: this.timeSessions
    };
    return buildReviewData(request, input);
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
      status: nextDone ? TaskStatus.COMPLETED : TaskStatus.PENDING
    };
    await AppRuntime.getInstance().getTaskDao().update(task.id, patch);
    await this.reloadLocalData();
  }

  async updateTask(taskId: string, patch: TaskUpdatePatch): Promise<void> {
    await AppRuntime.getInstance().getTaskDao().update(taskId, patch);
    await this.reloadLocalData();
  }

  async setTaskPriority(taskId: string, priority: number): Promise<SyncTaskRow | null> {
    const row = await AppRuntime.getInstance().setTaskPriority(taskId, priority);
    if (row !== null) {
      await this.reloadLocalData();
    }
    return row;
  }

  async setTaskUrgent(taskId: string, urgent: boolean): Promise<SyncTaskRow | null> {
    const row = await AppRuntime.getInstance().setTaskUrgent(taskId, urgent);
    if (row !== null) {
      await this.reloadLocalData();
    }
    return row;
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

  supportsTaskNote(): boolean {
    return this.supportsSyncFeature(SYNC_FEATURE_TASK_NOTE);
  }

  async createSticky(title: string, content: string, color: string, isNote: boolean = false): Promise<SyncTaskRow> {
    const row = createDefaultTaskRow();
    const trimmedTitle = title.trim();
    row.description = trimmedTitle || (isNote ? '新建记事' : '新建便签');
    row.stickyContent = content;
    row.stickyColor = normalizeStickyColor(color);
    row.isNote = isNote ? true : null;
    await AppRuntime.getInstance().getTaskDao().insert(row);
    await this.reloadLocalData();
    return row;
  }

  async setTaskNote(taskId: string, isNote: boolean): Promise<boolean> {
    const changed = await AppRuntime.getInstance().getTaskDao().setNote(taskId, isNote);
    if (changed) {
      await this.reloadLocalData();
    }
    return changed;
  }

  async updateStickyDue(taskId: string, dueAt: string | null): Promise<void> {
    await AppRuntime.getInstance().getTaskDao().update(taskId, { dueAt: dueAt });
    await this.reloadLocalData();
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

  async setShowCalendarFamily(show: boolean): Promise<void> {
    await AppRuntime.getInstance().getPrefs().setShowCalendarFamily(show);
    this.showCalendarFamily = show;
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

  async setChatShowContent(enabled: boolean): Promise<void> {
    await AppRuntime.getInstance().getPrefs().setChatShowContent(enabled);
    this.chatShowContent = enabled;
  }

  async setChatEffectsEnabled(enabled: boolean): Promise<void> {
    await AppRuntime.getInstance().getPrefs().setChatEffectsEnabled(enabled);
    this.chatEffectsEnabled = enabled;
  }

  async requestNotificationAndReconcile(): Promise<void> {
    if (!this.loggedIn) {
      return;
    }
    const scheduler = AppRuntime.getInstance().getReminderScheduler();
    const enabled = await scheduler.checkAndRequestNotification();
    const requestError = enabled ? null : scheduler.getStatus().lastError;
    const status = await scheduler.reconcile();
    if (!status.notificationEnabled && status.lastError === null) {
      status.lastError = requestError;
    }
    this.updateReminderQuota(status);
    if (!status.notificationEnabled) {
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
    this.reminderStatus = status;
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
    const session = this.chatSessionRevision;
    const revision = ++this.conversationListRevision;
    const avatarVersion = ++this.avatarVersion;
    this.refreshMyAvatarAndContacts().catch(() => {});
    try {
      const list = await AppRuntime.getInstance().getChatService().listConversations();
      if (session !== this.chatSessionRevision || revision !== this.conversationListRevision ||
        !this.loggedIn || !this.chatEnabled) {
        return;
      }
      for (const conversation of list) {
        if (conversation.peer !== null && this.canChatAvatars) {
          const peer = conversation.peer;
          this.storeUserAvatar(peer.id, peer.avatar ?? null, avatarVersion);
          peer.avatar = this.getUserAvatarHash(peer.id);
        }
        this.applyConversationVisibility(conversation);
      }
      this.conversations = sortChatConversations(list);
      this.updateActiveTypingText();
      AppRuntime.getInstance().reconcileChatReadWatermarks(list).catch(() => {});
      this.recomputeUnreadTotal();
    } catch (error) {
      Logger.warn('AppStore', `加载聊天会话失败: ${(error as Error).message}`);
    }
  }

  @Computed
  get canHideChat(): boolean {
    return this.chatEnabled && this.chatFeatures.includes(CHAT_FEATURE_HIDE);
  }

  @Computed
  get canDeleteChatForEveryone(): boolean {
    return this.chatEnabled && this.chatFeatures.includes(CHAT_FEATURE_DELETE_FOR_EVERYONE);
  }

  @Computed
  get canSearchChat(): boolean {
    return this.chatEnabled && this.chatFeatures.includes(CHAT_FEATURE_SEARCH);
  }

  supportsChatDrive(): boolean {
    return this.chatEnabled && this.chatFeatures.includes(CHAT_FEATURE_DRIVE);
  }

  @Computed
  get canUseDrive(): boolean {
    return this.supportsChatDrive();
  }

  @Computed
  get canUseDriveShare(): boolean {
    return this.supportsChatDrive() && this.chatFeatures.includes(CHAT_FEATURE_DRIVE_SHARE);
  }

  @Computed
  get canUseInventoryPurchase(): boolean {
    return this.inventoryFeatures.includes(INVENTORY_FEATURE_PURCHASE);
  }

  @Computed
  get canSendChatFiles(): boolean {
    return this.chatEnabled && this.chatFeatures.includes(CHAT_FEATURE_FILES);
  }

  @Computed
  get activeChatUpload(): PendingChatMessage | null {
    return this.activePendingMessages.find((item: PendingChatMessage): boolean =>
      item.attachment !== null && item.status === 'sending') ??
      this.activePendingMessages.find((item: PendingChatMessage): boolean =>
        item.attachment !== null && item.status === 'queued') ?? null;
  }

  @Computed
  get activeChatPendingAttachmentCount(): number {
    return this.activePendingMessages.filter((item: PendingChatMessage): boolean =>
      item.attachment !== null && item.status !== 'failed').length;
  }

  @Computed
  get canChatTyping(): boolean {
    return this.chatEnabled && this.chatFeatures.includes(CHAT_FEATURE_TYPING);
  }

  @Computed
  get canPinChatMessage(): boolean {
    return this.chatEnabled && this.chatFeatures.includes(CHAT_FEATURE_PINS);
  }

  @Computed
  get canPinChatConversation(): boolean {
    return this.chatEnabled && this.chatFeatures.includes(CHAT_FEATURE_CONVERSATION_PIN);
  }

  @Computed
  get canFavoriteChat(): boolean {
    return this.chatEnabled && this.chatFeatures.includes(CHAT_FEATURE_FAVORITES);
  }

  // 服务端配置了中继才会声明 chat.calls。
  @Computed
  get canChatCall(): boolean {
    return this.chatEnabled && this.chatFeatures.includes(CHAT_FEATURE_CALLS);
  }

  async loadActivePins(conversationId: string): Promise<void> {
    if (!this.canPinChatMessage || conversationId !== this.activeConversationId) {
      return;
    }
    const session = this.chatSessionRevision;
    const revision = ++this.pinsRevision;
    const pins = await AppRuntime.getInstance().getChatService().listPins(conversationId);
    if (session === this.chatSessionRevision && revision === this.pinsRevision &&
      conversationId === this.activeConversationId) {
      this.activePins = pins;
    }
  }

  async setChatPin(conversationId: string, messageId: number, pinned: boolean): Promise<void> {
    await AppRuntime.getInstance().getChatService().setPin(conversationId, messageId, pinned);
    await this.loadActivePins(conversationId);
  }

  async setConversationPinned(conversationId: string, pinned: boolean): Promise<void> {
    await this.updateConversationPreference(conversationId, pinned, undefined);
  }

  async setConversationMuted(conversationId: string, muted: boolean): Promise<void> {
    await this.updateConversationPreference(conversationId, undefined, muted);
  }

  private async updateConversationPreference(conversationId: string, pinned: boolean | undefined,
    muted: boolean | undefined): Promise<void> {
    const session = this.chatSessionRevision;
    const summary = await AppRuntime.getInstance().getChatService().updateConversation(conversationId,
      { pinned: pinned, muted: muted });
    if (session === this.chatSessionRevision) {
      this.applyConversationVisibility(summary);
      this.upsertConversation(summary);
    }
  }

  listChatFavorites(query: ChatFavoriteQuery): Promise<ChatFavoritePage> {
    return AppRuntime.getInstance().getChatService().listFavorites(query);
  }

  async addChatFavorite(conversationId: string, messageId: number): Promise<ChatFavorite> {
    const favorite = await AppRuntime.getInstance().getChatService().addFavorite(conversationId, messageId);
    this.chatFavoritesVersion++;
    return favorite;
  }

  async removeChatFavorite(favoriteId: number): Promise<void> {
    await AppRuntime.getInstance().getChatService().removeFavorite(favoriteId);
    this.chatFavoritesVersion++;
  }

  getChatDraft(conversationId: string): string {
    return this.chatDrafts.get(conversationId) ?? '';
  }

  setChatDraft(conversationId: string, text: string): void {
    if (conversationId.length === 0) {
      return;
    }
    if (text.trim().length === 0) {
      if (this.chatDrafts.delete(conversationId)) {
        this.chatDraftRevision++;
      }
    } else if (this.chatDrafts.get(conversationId) !== text) {
      this.chatDrafts.set(conversationId, text);
      this.chatDraftRevision++;
    }
  }

  // 列表读取版本号，让 V2 跟踪未加 @Trace 的草稿 Map。
  hasChatDraft(conversationId: string): boolean {
    const _rev = this.chatDraftRevision;
    return this.chatDrafts.has(conversationId);
  }

  getChatDraftPreview(conversationId: string): string {
    const _rev = this.chatDraftRevision;
    return formatChatDraftPreview(this.getChatDraft(conversationId));
  }

  async openConversation(conversationId: string): Promise<void> {
    this.closeActiveConversation();
    this.activeConversationToken++;
    this.activeConversationId = conversationId;
    this.updateActiveTypingText();
    this.activePendingMessages = this.pendingChat.get(conversationId) ?? [];
    AppRuntime.getInstance().setActiveChatConversation(conversationId, 0);
    this.startChatPolling();
    this.loadActivePins(conversationId).catch(() => {});
    await this.backToLatestChat(conversationId);
  }

  getActiveConversationToken(): number {
    return this.activeConversationToken;
  }

  closeActiveConversation(conversationId?: string, token?: number): void {
    if ((conversationId !== undefined && conversationId !== this.activeConversationId) ||
      (token !== undefined && token !== this.activeConversationToken)) {
      return;
    }
    this.stopChatPolling();
    this.clearChatTyping();
    this.chatWindowRevision++;
    this.activeConversationId = '';
    this.activeMessages = [];
    this.activePendingMessages = [];
    this.pinsRevision++;
    this.activePins = [];
    this.liveChatMessage = null;
    this.activeHasOlder = false;
    this.activeHasNewer = false;
    this.activeBeforeId = 0;
    this.activeNewestEventId = 0;
    this.keepOlderChatHistory = false;
    this.loadingChatAround = false;
    this.loadingOlderChat = false;
    this.latestChatEvents = null;
    AppRuntime.getInstance().setActiveChatConversation(null);
  }

  onActiveConversationShown(conversationId: string, token?: number): void {
    if (!conversationId || conversationId !== this.activeConversationId ||
      (token !== undefined && token !== this.activeConversationToken)) {
      return;
    }
    this.startChatPolling();
    AppRuntime.getInstance().clearChatNotifications(conversationId).catch(() => {});
  }

  startChatPolling(): void {
    if (this.chatPollTimer < 0 && this.activeConversationId.length > 0) {
      this.chatPollTimer = setInterval(() => {
        this.pollActiveChatNow().catch(() => {});
      }, CHAT_POLL_INTERVAL_MS);
    }
  }

  stopChatPolling(): void {
    if (this.chatPollTimer >= 0) {
      clearInterval(this.chatPollTimer);
      this.chatPollTimer = -1;
    }
  }

  async pollActiveChatNow(): Promise<void> {
    const runtime = AppRuntime.getInstance();
    const window = this.chatWindowRevision;
    if (!this.loggedIn || !this.chatEnabled || !runtime.isForeground() || !this.activeConversationId ||
      this.activeHasNewer || this.loadingChatAround || this.latestChatEvents !== null || this.chatPollWindow === window) {
      return;
    }
    this.chatPollWindow = window;
    try {
      await runtime.catchUpActiveChat();
      if (window === this.chatWindowRevision && !this.activeHasNewer && runtime.isForeground()) {
        await this.refreshConversations();
      }
    } finally {
      if (this.chatPollWindow === window) {
        this.chatPollWindow = -1;
      }
    }
  }

  private clearChatSession(): void {
    DriveStore.obtain().reset();
    CallStore.obtain().reset();
    this.chatSessionRevision++;
    this.myAvatar = null;
    this.userAvatars.clear();
    this.avatarVersions.clear();
    this.avatarVersion = 0;
    this.avatarRefresh = null;
    this.avatarMapRevision = 0;
    this.avatarCacheRevision = 0;
    this.chatPreparationRevision++;
    this.chatAttachmentPreparation = null;
    this.chatDeliveries.clear();
    this.chatDrafts.clear();
    this.chatDraftRevision++;
    this.chatVisibility.clear();
    this.chatRecalls.clear();
    this.chatTypingSentAt.clear();
    this.chatDownloads.clear();
    this.downloadingChatHashes = [];
    this.conversationReconciliations.clear();
    this.pendingConversationReconciliations.clear();
    this.chatListRefreshRunning = false;
    this.chatListRefreshRequested = false;
    if (this.chatListRefreshTimer >= 0) {
      clearTimeout(this.chatListRefreshTimer);
      this.chatListRefreshTimer = -1;
    }
    for (const queue of this.pendingChat.values()) {
      for (const pending of queue) {
        this.cleanupPendingChatAttachment(pending);
      }
    }
    this.pendingChat.clear();
    this.closeActiveConversation();
    this.conversations = [];
    this.chatUnreadTotal = 0;
  }

  async hideChatMessages(conversationId: string, ids: number[], forEveryone: boolean = false): Promise<void> {
    const session = this.chatSessionRevision;
    const result = await AppRuntime.getInstance().getChatService().hideMessages(conversationId, ids, forEveryone);
    if (session === this.chatSessionRevision) {
      this.applyChatVisibilityChange(conversationId, result.messageIds);
      await this.refreshConversations();
    }
  }

  async clearChatConversation(conversationId: string): Promise<void> {
    const session = this.chatSessionRevision;
    const result = await AppRuntime.getInstance().getChatService().clearConversation(conversationId);
    if (session === this.chatSessionRevision) {
      this.applyChatVisibilityChange(conversationId, [], result.clearedBeforeId);
      await this.refreshConversations();
    }
  }

  async searchChatMessages(conversationId: string, keyword: string, beforeId?: number): Promise<ChatSearchPage> {
    const session = this.chatSessionRevision;
    const chat = AppRuntime.getInstance().getChatService();
    let cursor = beforeId;
    while (true) {
      const page = await chat.searchMessages(conversationId, keyword, cursor);
      if (session !== this.chatSessionRevision) {
        throw new ApiError(0, 'session_changed', '聊天会话已结束');
      }
      const messages = this.visibleChatMessages(page.messages);
      const nextCursor = page.messages[page.messages.length - 1]?.id;
      if (messages.length > 0 || !page.hasMore || nextCursor === undefined ||
        (cursor !== undefined && nextCursor >= cursor)) {
        return { messages: messages, hasMore: page.hasMore && messages.length > 0 };
      }
      cursor = nextCursor;
    }
  }

  async loadChatAround(conversationId: string, messageId: number): Promise<void> {
    if (conversationId !== this.activeConversationId) {
      return;
    }
    const revision = ++this.chatWindowRevision;
    this.latestChatEvents = null;
    this.loadingOlderChat = false;
    this.loadingChatAround = true;
    const newestBeforeRequest = this.activeNewestEventId;
    try {
      const page = await AppRuntime.getInstance().getChatService().listMessages(conversationId,
        { aroundId: messageId, limit: CHAT_PAGE_SIZE });
      if (revision === this.chatWindowRevision) {
        this.setChatWindow(page);
        const newestInPage = page.messages[page.messages.length - 1]?.id ?? 0;
        this.activeHasNewer = page.hasNewer ||
          (this.activeNewestEventId > newestBeforeRequest && this.activeNewestEventId > newestInPage);
      }
    } finally {
      if (revision === this.chatWindowRevision) {
        this.loadingChatAround = false;
      }
    }
  }

  async backToLatestChat(conversationId: string): Promise<void> {
    if (conversationId !== this.activeConversationId) {
      return;
    }
    const revision = ++this.chatWindowRevision;
    this.loadingOlderChat = false;
    this.loadingChatAround = false;
    this.latestChatEvents = [];
    const runtime = AppRuntime.getInstance();
    const chat = runtime.getChatService();
    try {
      const page = await chat.listMessages(conversationId, { limit: CHAT_PAGE_SIZE });
      if (revision !== this.chatWindowRevision) {
        return;
      }
      this.setChatWindow(page);
      const newestInPage = page.messages[page.messages.length - 1]?.id ?? 0;
      const buffered = this.visibleChatMessages((this.latestChatEvents ?? [])
        .filter((message: ChatMessage): boolean => message.id > newestInPage));
      this.mergeActiveChat(buffered);
      const lastId = this.activeMessages[this.activeMessages.length - 1]?.id ?? 0;
      if (lastId > 0) {
        runtime.clearChatNotifications(conversationId, lastId).catch(() => {});
        chat.markRead(conversationId, lastId).then(() => this.refreshConversations()).catch(() => {});
      }
    } finally {
      if (revision === this.chatWindowRevision) {
        this.latestChatEvents = null;
      }
    }
  }

  async loadOlderChat(conversationId: string): Promise<void> {
    if (conversationId !== this.activeConversationId || !this.activeHasOlder || this.activeBeforeId === 0 ||
      this.loadingOlderChat || this.loadingChatAround || this.latestChatEvents !== null) {
      return;
    }
    const revision = this.chatWindowRevision;
    this.loadingOlderChat = true;
    try {
      const page = await AppRuntime.getInstance().getChatService().listMessages(conversationId,
        { beforeId: this.activeBeforeId, limit: CHAT_PAGE_SIZE });
      if (revision === this.chatWindowRevision) {
        const oldest = page.messages[0]?.id ?? 0;
        const messages = this.visibleChatMessages(page.messages);
        this.keepOlderChatHistory = this.keepOlderChatHistory || messages.length > 0;
        this.activeHasOlder = this.hasOlderChat(conversationId, oldest, page.hasMore);
        this.activeBeforeId = oldest;
        this.mergeActiveChat(messages);
      }
    } finally {
      if (revision === this.chatWindowRevision) {
        this.loadingOlderChat = false;
      }
    }
  }

  private setChatWindow(page: ChatMessagePage): void {
    this.keepOlderChatHistory = false;
    this.activeBeforeId = page.messages[0]?.id ?? 0;
    this.activeHasOlder = this.hasOlderChat(this.activeConversationId, this.activeBeforeId, page.hasMore);
    this.activeHasNewer = page.hasNewer;
    for (const message of page.messages) {
      this.confirmPendingChatMessage(message);
    }
    this.activeMessages = this.visibleChatMessages(page.messages);
  }

  async enqueueChatMessage(conversationId: string, content: string, replyToId: number | null,
    replyTo: ChatReplyPreview | null = null): Promise<void> {
    const normalized = normalizeMessageContent(content);
    if (normalized === null) {
      throw new ApiError(0, 'invalid_message', '消息须包含 1 至 4000 个字符');
    }
    const pending: PendingChatMessage = {
      clientMsgId: generateUuidV4(),
      conversationId: conversationId,
      content: normalized,
      msgType: ChatMessageType.TEXT,
      attachment: null,
      replyToId: replyToId,
      replyTo: replyTo,
      createdAt: now().toISOString(),
      status: 'queued',
      errorMessage: ''
    };
    await this.addChatDelivery(pending);
  }

  async forwardChatMessage(targetConversationId: string, source: ChatMessage): Promise<void> {
    if (!this.loggedIn || !this.chatEnabled) {
      throw new ApiError(0, 'chat_unavailable', '聊天会话不可用');
    }
    if (this.getConversationById(targetConversationId) === null) {
      throw new ApiError(0, 'conversation_not_found', '目标会话不存在');
    }
    if (!canForwardChatMessage(source, this.canSendChatFiles)) {
      throw new ApiError(0, 'cannot_forward', '该消息当前无法转发');
    }
    if (source.msgType === ChatMessageType.TEXT) {
      await this.enqueueChatMessage(targetConversationId, source.content, null, null);
      return;
    }

    const attachment = source.attachment;
    if (!attachment) {
      throw new ApiError(0, 'cannot_forward', '该消息当前无法转发');
    }
    await this.deliverExistingFile(targetConversationId, attachment, attachment.name,
      source.msgType === ChatMessageType.IMAGE ? 'image' : 'file', null, null);
  }

  // 与本地附件相同，返回进入发送队列的数量。重试沿用原 fileId 和 clientMsgId。
  async sendDriveNodesToConversation(conversationId: string, nodes: DriveNode[], replyToId: number | null = null,
    replyTo: ChatReplyPreview | null = null): Promise<number> {
    if (!this.loggedIn || !this.canUseDrive || !this.canSendChatFiles) {
      throw new ApiError(0, 'chat_files_unavailable', '当前会话暂不支持发送微盘文件');
    }
    if (this.getConversationById(conversationId) === null) {
      throw new ApiError(0, 'conversation_not_found', '目标会话不存在');
    }
    let queued = 0;
    for (const node of nodes) {
      const file = node.file;
      if (node.kind !== 'file' || node.deletedAt || !file?.available || !file.id.trim()) {
        continue;
      }
      const kind = resolveDriveSendKind(node, this.chatFileLimits.imageMaxBytes);
      this.deliverExistingFile(conversationId, file, node.name, kind, replyToId, replyTo).catch(() => {});
      queued++;
    }
    return queued;
  }

  private deliverExistingFile(conversationId: string, attachment: ChatAttachment, name: string,
    kind: 'image' | 'file', replyToId: number | null, replyTo: ChatReplyPreview | null): Promise<void> {
    const uploaded: ChatUploadedFile = {
      id: attachment.id, name: name, size: attachment.size, mime: attachment.mime,
      kind: kind, sha256: attachment.sha256, deduplicated: true
    };
    const pendingAttachment: PendingChatAttachment = {
      kind: kind, name: name, size: attachment.size, localPath: this.getCachedChatFilePath(attachment.sha256) ?? '',
      sha256: attachment.sha256, uploaded: uploaded, uploadPhase: 'uploaded', uploadProgress: 100,
      uploadedBytes: attachment.size, uploadTotalBytes: attachment.size
    };
    const pending: PendingChatMessage = {
      clientMsgId: generateUuidV4(), conversationId: conversationId, content: name,
      msgType: kind, attachment: pendingAttachment, replyToId: replyToId, replyTo: replyTo,
      createdAt: now().toISOString(), status: 'queued', errorMessage: ''
    };
    return this.addChatDelivery(pending);
  }

  private addChatDelivery(pending: PendingChatMessage): Promise<void> {
    const conversationId = pending.conversationId;
    if (pending.replyTo !== null && this.chatRecalls.has(pending.replyTo.id)) {
      pending.replyTo = recallChatReply(pending.replyTo);
    }
    const queue = this.pendingChat.get(conversationId) ?? [];
    this.setPendingChatQueue(conversationId, addPendingChatMessage(queue, pending));
    return this.scheduleChatDelivery(conversationId, pending.clientMsgId);
  }

  async enqueueChatAttachments(conversationId: string, uris: string[], preferredKind: 'image' | 'file',
    replyToId: number | null, replyTo: ChatReplyPreview | null): Promise<number> {
    if (!this.loggedIn || !this.canSendChatFiles) {
      throw new ApiError(0, 'chat_files_unavailable', '当前会话暂不支持发送聊天文件');
    }
    const session = this.chatSessionRevision;
    const files = AppRuntime.getInstance().getChatFileManager();
    const revision = ++this.chatPreparationRevision;
    const stagedIds: string[] = [];
    let failure = '';
    let failedCount = 0;
    this.chatAttachmentPreparation = {
      conversationId: conversationId, totalCount: uris.length, completedCount: 0, kind: preferredKind
    };
    try {
      for (const uri of uris) {
        try {
          const file = await files.stageUriForUpload(uri, this.chatFileLimits, preferredKind);
          if (session !== this.chatSessionRevision || !this.loggedIn || !this.canSendChatFiles) {
            files.cleanupStagedFile(file.localPath);
            break;
          }
          const attachment: PendingChatAttachment = {
            kind: file.kind, name: file.name, size: file.size, localPath: file.localPath,
            sha256: file.sha256, uploaded: null, uploadPhase: 'queued', uploadedBytes: 0,
            uploadTotalBytes: file.size, uploadProgress: undefined
          };
          const pending: PendingChatMessage = {
            clientMsgId: generateUuidV4(), conversationId: conversationId, content: file.name,
            msgType: file.kind, attachment: attachment, replyToId: replyToId, replyTo: replyTo,
            createdAt: now().toISOString(), status: 'queued', errorMessage: ''
          };
          this.addChatDelivery(pending).catch(() => {});
          stagedIds.push(pending.clientMsgId);
        } catch (error) {
          if (session !== this.chatSessionRevision || !this.loggedIn || !this.canSendChatFiles) {
            break;
          }
          failedCount++;
          failure = error instanceof ApiError ? error.message : '读取所选文件失败';
        }
        if (revision === this.chatPreparationRevision) {
          this.chatAttachmentPreparation = {
            conversationId: conversationId, totalCount: uris.length,
            completedCount: stagedIds.length + failedCount, kind: preferredKind
          };
        }
      }
      if (session !== this.chatSessionRevision || !this.loggedIn || !this.canSendChatFiles) {
        if (session === this.chatSessionRevision) {
          for (const clientMsgId of stagedIds) {
            this.removePendingChatMessage(conversationId, clientMsgId);
          }
        }
        throw new ApiError(0, 'chat_files_unavailable', '聊天会话或附件能力已变更');
      }
      if (failedCount > 0 && stagedIds.length === 0) {
        throw new ApiError(0, 'chat_file_stage_failed', failure);
      }
      if (failedCount > 0) {
        this.showToast(`${failedCount} 个文件未加入发送队列，${failure}`);
      }
      return stagedIds.length;
    } finally {
      if (revision === this.chatPreparationRevision) {
        this.chatAttachmentPreparation = null;
      }
    }
  }

  // favoriteId > 0 时从收藏取：收藏是快照，不要求原消息仍对本人可见。
  async resolveChatBubbleHash(conversationId: string, messageId: number, attachment: ChatAttachment,
    preferThumbnail: boolean, favoriteId: number = 0): Promise<string> {
    if (!attachment.available) {
      throw new ApiError(404, 'chat_file_unavailable', '图片已被清理');
    }
    this.requireVisibleChatAttachment(conversationId, messageId, favoriteId);
    const target = chatFileDownload(attachment, preferThumbnail);
    const cachedThumbnail = target.thumbnail && this.getCachedChatFilePath(target.sha256) !== null;
    if (!cachedThumbnail && this.getCachedChatFilePath(attachment.sha256) !== null) {
      return attachment.sha256;
    }
    if (target.thumbnail && (cachedThumbnail || !this.isChatFileDownloading(attachment.sha256))) {
      const session = this.chatSessionRevision;
      try {
        await this.downloadChatFile(conversationId, messageId, target, cachedThumbnail, favoriteId);
        return target.sha256;
      } catch (error) {
        if (session !== this.chatSessionRevision || !(error instanceof ApiError) ||
          !canFallbackToOriginal(error.statusCode, error.code)) {
          throw error as Error;
        }
      }
    }
    await this.ensureChatAttachmentFile(conversationId, messageId, attachment, favoriteId);
    return attachment.sha256;
  }

  async ensureChatAttachmentFile(conversationId: string, messageId: number, attachment: ChatAttachment,
    favoriteId: number = 0): Promise<string> {
    return this.downloadChatFile(conversationId, messageId, chatFileDownload(attachment), false, favoriteId);
  }

  private async downloadChatFile(conversationId: string, messageId: number, target: ChatFileDownload,
    cached: boolean = false, favoriteId: number = 0): Promise<string> {
    if (!this.loggedIn || !this.chatEnabled) {
      throw new ApiError(0, 'chat_files_unavailable', '聊天会话已关闭');
    }
    if (!isSha256Hex(target.sha256)) {
      throw new ApiError(0, 'invalid_chat_file', '附件信息无效');
    }
    this.requireVisibleChatAttachment(conversationId, messageId, favoriteId);
    const session = this.chatSessionRevision;
    const key = chatDownloadKey(target);
    this.chatDownloads.set(key, (this.chatDownloads.get(key) ?? 0) + 1);
    this.downloadingChatHashes = Array.from(this.chatDownloads.keys());
    try {
      const files = AppRuntime.getInstance().getChatFileManager();
      const path = await files.ensureDownloadedFile(conversationId, messageId, target, favoriteId);
      if (session !== this.chatSessionRevision) {
        throw new ApiError(0, 'session_changed', '会话已切换');
      }
      this.requireVisibleChatAttachment(conversationId, messageId, favoriteId);
      return path;
    } finally {
      if (session === this.chatSessionRevision) {
        const count = (this.chatDownloads.get(key) ?? 1) - 1;
        if (count > 0) {
          this.chatDownloads.set(key, count);
        } else {
          this.chatDownloads.delete(key);
        }
        this.downloadingChatHashes = Array.from(this.chatDownloads.keys());
        if (count === 0 && !cached) {
          this.noteChatCacheChange();
        }
      }
    }
  }

  isChatImageAvailable(conversationId: string, messageId: number): boolean {
    return this.activeMessages.some((message: ChatMessage): boolean =>
      message.id === messageId && message.conversationId === conversationId &&
      message.recalledAt === null && message.attachment?.available === true);
  }

  private requireVisibleChatAttachment(conversationId: string, messageId: number, favoriteId: number = 0): void {
    if (favoriteId > 0) {
      return;
    }
    if (!this.isChatIdVisible(conversationId, messageId) || this.chatRecalls.has(messageId)) {
      throw new ApiError(404, 'chat_file_unavailable', '附件已不可用');
    }
  }

  getCachedChatFilePath(sha256: string): string | null {
    if (!this.loggedIn || !this.chatEnabled) {
      return null;
    }
    return AppRuntime.getInstance().getChatFileManager().getCachedFilePath(sha256);
  }

  isChatFileDownloading(sha256: string): boolean {
    return this.downloadingChatHashes.includes(sha256);
  }

  saveChatFileToUri(localPath: string, destUri: string): Promise<void> {
    if (!this.loggedIn || !this.chatEnabled) {
      return Promise.reject(new ApiError(0, 'chat_files_unavailable', '聊天会话已关闭'));
    }
    return AppRuntime.getInstance().getChatFileManager().copyFileToUri(localPath, destUri);
  }

  recordRecentEmoji(emoji: string): void {
    const recent = pushRecentEmoji(this.recentEmojis, emoji);
    this.recentEmojis = recent;
    this.recentEmojiWrites++;
    AppRuntime.getInstance().getPrefs().setRecentEmojis(recent).catch(() => {
      Logger.warn('AppStore', '保存最近使用表情失败');
    }).finally(() => {
      this.recentEmojiWrites--;
    });
  }

  async refreshChatCacheStats(): Promise<void> {
    const runtime = AppRuntime.getInstance();
    const stats = await runtime.getChatFileManager().getCacheStats();
    const avatars = await runtime.getChatAvatarManager().getCacheStats();
    this.chatCacheSizeBytes = stats.totalBytes + avatars.totalBytes;
    this.chatCacheFileCount = stats.fileCount + avatars.fileCount;
  }

  async clearChatFileCache(): Promise<void> {
    try {
      const runtime = AppRuntime.getInstance();
      await Promise.all([runtime.getChatFileManager().clearCache(), runtime.getChatAvatarManager().clearCache()]);
    } finally {
      this.chatFileCacheRevision++;
      DriveStore.obtain().fileCacheRevision++;
      this.avatarCacheRevision++;
      await this.refreshChatCacheStats().catch(() => {});
    }
  }

  private noteChatCacheChange(): void {
    this.chatFileCacheRevision++;
    this.refreshChatCacheStats().catch(() => {});
  }

  async retryPendingChatMessage(conversationId: string, clientMsgId: string): Promise<void> {
    const queue = this.pendingChat.get(conversationId) ?? [];
    const pending = queue.find((item: PendingChatMessage): boolean => item.clientMsgId === clientMsgId);
    if (pending === undefined || pending.status !== 'failed') {
      return;
    }
    this.setPendingChatQueue(conversationId, setPendingChatStatus(queue, clientMsgId, 'queued'));
    await this.scheduleChatDelivery(conversationId, clientMsgId);
  }

  removePendingChatMessage(conversationId: string, clientMsgId: string): void {
    const queue = this.pendingChat.get(conversationId);
    if (queue === undefined) {
      return;
    }
    const pending = queue.find((item: PendingChatMessage): boolean => item.clientMsgId === clientMsgId);
    if (pending !== undefined) {
      this.setPendingChatQueue(conversationId, removePendingChatById(queue, clientMsgId));
      this.cleanupPendingChatAttachment(pending);
    }
  }

  private cleanupPendingChatAttachment(pending: PendingChatMessage): void {
    if (pending.attachment !== null && !this.sendingChatIds.has(pending.clientMsgId)) {
      AppRuntime.getInstance().getChatFileManager().cleanupStagedFile(pending.attachment.localPath);
    }
  }

  private setPendingChatQueue(conversationId: string, queue: PendingChatMessage[]): void {
    if (queue === this.pendingChat.get(conversationId)) {
      return;
    }
    if (queue.length === 0) {
      this.pendingChat.delete(conversationId);
    } else {
      this.pendingChat.set(conversationId, queue);
    }
    if (conversationId === this.activeConversationId) {
      this.activePendingMessages = queue;
    }
  }

  private confirmPendingChatMessage(message: ChatMessage): void {
    if (message.clientMsgId !== null && message.senderId === this.userId) {
      this.removePendingChatMessage(message.conversationId, message.clientMsgId);
    }
  }

  private retryFailedPendingChatMessages(): void {
    if (!this.loggedIn || !this.chatEnabled) {
      return;
    }
    for (const queue of this.pendingChat.values()) {
      for (const pending of failedPendingChatMessages(queue)) {
        this.retryPendingChatMessage(pending.conversationId, pending.clientMsgId).catch(() => {});
      }
    }
  }

  private async scheduleChatDelivery(conversationId: string, clientMsgId: string): Promise<void> {
    const session = this.chatSessionRevision;
    const previous = this.chatDeliveries.get(conversationId) ?? Promise.resolve();
    const deliver = async (): Promise<void> => {
      if (session === this.chatSessionRevision) {
        await this.sendPendingChatMessage(conversationId, clientMsgId);
      }
    };
    const delivery = previous.then(deliver, deliver);
    this.chatDeliveries.set(conversationId, delivery);
    try {
      await delivery;
    } finally {
      if (this.chatDeliveries.get(conversationId) === delivery) {
        this.chatDeliveries.delete(conversationId);
      }
    }
  }

  private async uploadPendingChatAttachment(pending: PendingChatMessage, attachment: PendingChatAttachment,
    session: number): Promise<ChatUploadedFile> {
    const conversationId = pending.conversationId;
    const clientMsgId = pending.clientMsgId;
    let lastProgress = -1;
    let tracking = true;
    const onProgress = (transferred: number, total: number): void => {
      if (!tracking || session !== this.chatSessionRevision) {
        return;
      }
      const snapshot = calculateUploadProgress(transferred, total, attachment.size);
      if (snapshot === null || snapshot.progress === lastProgress) {
        return;
      }
      const current = this.pendingChat.get(conversationId);
      if (current !== undefined && this.hasPendingChatMessage(conversationId, clientMsgId)) {
        lastProgress = snapshot.progress;
        this.setPendingChatQueue(conversationId, updatePendingChatUploadProgress(current, clientMsgId, snapshot));
      }
    };
    try {
      return await AppRuntime.getInstance().getChatFileManager()
        .uploadStagedFile(attachment, this.chatFileLimits, onProgress);
    } finally {
      tracking = false;
    }
  }

  private async sendPendingChatMessage(conversationId: string, clientMsgId: string): Promise<void> {
    const session = this.chatSessionRevision;
    const queue = this.pendingChat.get(conversationId);
    if (queue === undefined || this.sendingChatIds.has(clientMsgId)) {
      return;
    }
    const index = queue.findIndex((item: PendingChatMessage): boolean => item.clientMsgId === clientMsgId);
    if (index < 0) {
      return;
    }
    const sending = setPendingChatStatus(queue, clientMsgId, 'sending');
    const pending = sending[index];
    this.setPendingChatQueue(conversationId, sending);
    const runtime = AppRuntime.getInstance();
    const request: SendChatMessageRequest = {
      clientMsgId: clientMsgId, content: pending.content, replyToId: pending.replyToId
    };
    this.sendingChatIds.add(clientMsgId);
    try {
      const attachment = pending.attachment;
      if (attachment !== null) {
        if (attachment.uploaded === null && !this.canSendChatFiles) {
          throw new ApiError(0, 'chat_files_unavailable', '服务器暂不支持发送聊天文件');
        }
        const uploaded = attachment.uploaded ?? await this.uploadPendingChatAttachment(pending, attachment, session);
        if (session !== this.chatSessionRevision || !this.hasPendingChatMessage(conversationId, clientMsgId)) {
          return;
        }
        if (attachment.uploaded === null) {
          this.noteChatCacheChange();
          const current = this.pendingChat.get(conversationId) ?? [];
          const updated: PendingChatAttachment = {
            kind: attachment.kind, name: attachment.name, size: attachment.size, localPath: attachment.localPath,
            sha256: attachment.sha256, uploaded: uploaded, uploadPhase: 'uploaded', uploadProgress: 100,
            uploadedBytes: attachment.size, uploadTotalBytes: attachment.size
          };
          this.setPendingChatQueue(conversationId, updatePendingChatAttachment(current, clientMsgId, updated));
        }
        request.msgType = pending.msgType;
        request.fileId = uploaded.id;
      }
      const message = await runtime.getChatService().sendMessage(conversationId, request);
      if (session === this.chatSessionRevision) {
        this.removePendingChatMessage(conversationId, clientMsgId);
        this.receiveChatMessage(message);
        this.updateConversationLastMessage(message);
        this.noteLiveChatMessage(message);
      }
    } catch (error) {
      const queue = this.pendingChat.get(conversationId);
      if (session === this.chatSessionRevision && queue !== undefined) {
        const detail = error instanceof ApiError ? error.message : '消息发送失败';
        this.setPendingChatQueue(conversationId, setPendingChatStatus(queue, clientMsgId, 'failed', detail));
      }
    } finally {
      this.sendingChatIds.delete(clientMsgId);
      if (session !== this.chatSessionRevision || !this.hasPendingChatMessage(conversationId, clientMsgId)) {
        this.cleanupPendingChatAttachment(pending);
      }
    }
  }

  private hasPendingChatMessage(conversationId: string, clientMsgId: string): boolean {
    return this.pendingChat.get(conversationId)?.some((item: PendingChatMessage): boolean =>
      item.clientMsgId === clientMsgId) ?? false;
  }

  async sendChatMessage(conversationId: string, content: string, replyToId: number | null): Promise<ChatMessage> {
    const session = this.chatSessionRevision;
    const req: SendChatMessageRequest = {
      content: content,
      replyToId: replyToId
    };
    const msg = await AppRuntime.getInstance().getChatService().sendMessage(conversationId, req);
    if (session === this.chatSessionRevision) {
      this.receiveChatMessage(msg);
      this.refreshConversations().catch(() => {});
    }
    return msg;
  }

  async recallChatMessage(conversationId: string, messageId: number): Promise<void> {
    const session = this.chatSessionRevision;
    const recalled = await AppRuntime.getInstance().getChatService().recallMessage(conversationId, messageId);
    if (session !== this.chatSessionRevision) {
      return;
    }
    if (recalled.recalledAt !== null) {
      this.applyRecall(conversationId, recalled.id, recalled.recalledAt, recalled.recalledBy);
    }
  }

  @Computed
  get canChatAvatars(): boolean {
    return this.chatEnabled && this.chatFeatures.includes(CHAT_FEATURE_AVATARS);
  }

  getUserAvatarHash(userId: string | null): string | null {
    const _rev = this.avatarMapRevision;
    if (!userId) {
      return null;
    }
    return userId === this.userId ? this.myAvatar : this.userAvatars.get(userId) ?? null;
  }

  getConversationAvatarHash(conv: ChatConversationSummary | null): string | null {
    if (conv === null || conv.id === 'public-lobby') {
      return null;
    }
    if (conv.kind === ChatConversationKind.DIRECT && conv.peer !== null) {
      const hash = this.getUserAvatarHash(conv.peer.id);
      return this.userAvatars.has(conv.peer.id) ? hash : conv.peer.avatar ?? null;
    }
    return conv.kind === ChatConversationKind.GROUP ? conv.avatar ?? null : null;
  }

  getCachedAvatarPath(sha256: string | null): string | null {
    const _rev = this.avatarCacheRevision;
    return this.loggedIn && this.canChatAvatars && sha256 !== null ?
      AppRuntime.getInstance().getChatAvatarManager().getCachedAvatarPath(sha256) : null;
  }

  async ensureAvatarPath(sha256: string): Promise<string> {
    const session = this.chatSessionRevision;
    this.requireAvatarSession(session);
    const path = await AppRuntime.getInstance().getChatAvatarManager().ensureAvatarPath(sha256);
    this.requireAvatarSession(session);
    this.avatarCacheRevision++;
    return path;
  }

  getAvatarImageSize(uri: string): Promise<AvatarImageSize> {
    return AppRuntime.getInstance().getChatAvatarManager().getImageSize(uri);
  }

  private requireAvatarSession(session: number): void {
    if (session !== this.chatSessionRevision || !this.loggedIn || !this.canChatAvatars) {
      throw new ApiError(0, 'avatar_unavailable', '当前会话不可使用聊天头像');
    }
  }

  // 使用请求开始时的顺序，防止迟到的通讯录或详情覆盖较新的 SSE 头像。
  private storeUserAvatar(userId: string, hash: string | null, version: number): void {
    if (!userId || version < (this.avatarVersions.get(userId) ?? 0)) {
      return;
    }
    this.avatarVersions.set(userId, version);
    if (userId === this.userId) {
      this.myAvatar = hash;
    }
    if (this.userAvatars.get(userId) !== hash) {
      this.userAvatars.set(userId, hash);
      this.avatarMapRevision++;
    }
  }

  async listChatContacts(): Promise<ChatContact[]> {
    const session = this.chatSessionRevision;
    const version = ++this.avatarVersion;
    const contacts = await AppRuntime.getInstance().getChatService().listContacts();
    if (session === this.chatSessionRevision && this.canChatAvatars) {
      for (const contact of contacts) {
        this.storeUserAvatar(contact.id, contact.avatar ?? null, version);
        contact.avatar = this.getUserAvatarHash(contact.id);
      }
    }
    return contacts;
  }

  async getConversationDetail(conversationId: string): Promise<ChatConversationDetail> {
    const session = this.chatSessionRevision;
    const version = ++this.avatarVersion;
    const detail = await AppRuntime.getInstance().getChatService().getConversation(conversationId);
    if (session === this.chatSessionRevision && this.canChatAvatars) {
      for (const member of detail.members) {
        this.storeUserAvatar(member.userId, member.avatar ?? null, version);
        member.avatar = this.getUserAvatarHash(member.userId);
      }
    }
    return detail;
  }

  private async refreshMyAvatar(): Promise<void> {
    const session = this.chatSessionRevision;
    const version = ++this.avatarVersion;
    const state = await AppRuntime.getInstance().getChatService().getMyAvatar();
    this.requireAvatarSession(session);
    this.storeUserAvatar(this.userId, state.avatar, version);
  }

  async refreshMyAvatarAndContacts(): Promise<void> {
    if (!this.loggedIn || !this.canChatAvatars) {
      return;
    }
    if (this.avatarRefresh !== null) {
      return this.avatarRefresh;
    }
    const flight: Promise<void> = Promise.all([
      this.refreshMyAvatar().catch(() => {}),
      this.listChatContacts().then(() => {}, () => {})
    ]).then(() => {});
    this.avatarRefresh = flight;
    try {
      await flight;
    } finally {
      if (this.avatarRefresh === flight) {
        this.avatarRefresh = null;
      }
    }
  }

  private async cacheUploadedAvatar(encoded: EncodedAvatar, session: number): Promise<void> {
    try {
      await AppRuntime.getInstance().getChatAvatarManager().cacheAvatarBytes(encoded.sha256, encoded.data);
      this.requireAvatarSession(session);
      this.avatarCacheRevision++;
    } catch {
      this.requireAvatarSession(session);
      Logger.warn('AppStore', '头像已上传，写入本地缓存失败');
    }
  }

  async uploadMyAvatar(uri: string, frame: number, crop: AvatarCropState): Promise<void> {
    const session = this.chatSessionRevision;
    this.requireAvatarSession(session);
    const runtime = AppRuntime.getInstance();
    const encoded = await runtime.getChatAvatarManager().encodeCroppedAvatar(uri, frame, crop);
    this.requireAvatarSession(session);
    const state = await runtime.getChatService().setMyAvatar(encoded.data, encoded.mime);
    this.requireAvatarSession(session);
    this.storeUserAvatar(this.userId, state.avatar, ++this.avatarVersion);
    if (state.avatar === encoded.sha256) {
      await this.cacheUploadedAvatar(encoded, session);
    }
  }

  async removeMyAvatar(): Promise<void> {
    const session = this.chatSessionRevision;
    this.requireAvatarSession(session);
    const state = await AppRuntime.getInstance().getChatService().removeMyAvatar();
    this.requireAvatarSession(session);
    this.storeUserAvatar(this.userId, state.avatar, ++this.avatarVersion);
  }

  async uploadGroupAvatar(conversationId: string, uri: string, frame: number,
    crop: AvatarCropState): Promise<ChatConversationSummary> {
    const session = this.chatSessionRevision;
    this.requireAvatarSession(session);
    const runtime = AppRuntime.getInstance();
    const encoded = await runtime.getChatAvatarManager().encodeCroppedAvatar(uri, frame, crop);
    this.requireAvatarSession(session);
    const summary = await runtime.getChatService().setGroupAvatar(conversationId, encoded.data, encoded.mime);
    this.requireAvatarSession(session);
    this.updateGroupAvatar(summary);
    if (summary.avatar === encoded.sha256) {
      await this.cacheUploadedAvatar(encoded, session);
    }
    return summary;
  }

  async removeGroupAvatar(conversationId: string): Promise<ChatConversationSummary> {
    const session = this.chatSessionRevision;
    this.requireAvatarSession(session);
    const summary = await AppRuntime.getInstance().getChatService().removeGroupAvatar(conversationId);
    this.requireAvatarSession(session);
    this.updateGroupAvatar(summary);
    return summary;
  }

  private updateGroupAvatar(summary: ChatConversationSummary): void {
    const current = this.getConversationById(summary.id);
    if (current === null) {
      this.applyConversationVisibility(summary);
      this.upsertConversation(summary);
    } else {
      current.avatar = summary.avatar ?? null;
      this.conversations = this.conversations.slice();
    }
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

  notifyChatTyping(conversationId: string): void {
    if (!this.loggedIn || !this.canChatTyping || !this.sseConnected || conversationId.length === 0) {
      return;
    }
    if (this.getConversationById(conversationId)?.kind === ChatConversationKind.TRANSFER) {
      return;
    }
    const timestamp = now().getTime();
    const previous = this.chatTypingSentAt.get(conversationId);
    if (previous !== undefined && timestamp >= previous && timestamp - previous < TYPING_SEND_INTERVAL_MS) {
      return;
    }
    this.chatTypingSentAt.set(conversationId, timestamp);
    AppRuntime.getInstance().getChatService().reportTyping(conversationId).catch(() => {});
  }

  private addChatTyper(conversationId: string, userId: string, name: string): void {
    let typers = this.chatTypers.get(conversationId);
    if (typers === undefined) {
      typers = new Map<string, ChatTyper>();
      this.chatTypers.set(conversationId, typers);
    }
    const previous = typers.get(userId);
    if (previous !== undefined) {
      clearTimeout(previous.timer);
    }
    const timer = setTimeout(() => this.removeChatTyper(conversationId, userId), TYPING_DISPLAY_MS);
    typers.set(userId, { name: name, timer: timer });
    if (conversationId === this.activeConversationId) {
      this.updateActiveTypingText();
    }
  }

  private removeChatTyper(conversationId: string, userId: string): void {
    const typers = this.chatTypers.get(conversationId);
    const typer = typers?.get(userId);
    if (typers === undefined || typer === undefined) {
      return;
    }
    clearTimeout(typer.timer);
    typers.delete(userId);
    if (typers.size === 0) {
      this.chatTypers.delete(conversationId);
    }
    if (conversationId === this.activeConversationId) {
      this.updateActiveTypingText();
    }
  }

  private updateActiveTypingText(): void {
    const typers = this.chatTypers.get(this.activeConversationId);
    const names = typers === undefined ? [] : Array.from(typers.values()).map((typer: ChatTyper): string => typer.name);
    const isDirect = this.getConversationById(this.activeConversationId)?.kind === ChatConversationKind.DIRECT;
    this.activeTypingText = formatTypingText(names, isDirect);
  }

  private clearChatTyping(): void {
    for (const typers of this.chatTypers.values()) {
      for (const typer of typers.values()) {
        clearTimeout(typer.timer);
      }
    }
    this.chatTypers.clear();
    this.activeTypingText = '';
  }

  private handleChatEvent(event: ChatEventPayload): void {
    if (!this.loggedIn || !this.chatEnabled) {
      return;
    }
    const conversationId = event.conversationId;
    switch (event.type) {
      case 'user_avatar_changed':
        if (event.userId !== undefined) {
          const hash = event.avatar ?? null;
          this.storeUserAvatar(event.userId, hash, ++this.avatarVersion);
          for (const conversation of this.conversations) {
            if (conversation.peer !== null && conversation.peer.id === event.userId) {
              conversation.peer.avatar = hash;
            }
          }
          this.conversations = this.conversations.slice();
        }
        break;
      case 'typing':
        if (this.canChatTyping && conversationId !== undefined && event.userId !== undefined &&
          event.userId !== this.userId && event.userName !== undefined) {
          this.addChatTyper(conversationId, event.userId, event.userName);
        }
        break;
      case 'message_created': {
        const message = event.message;
        if (message !== undefined) {
          if (message.senderId !== null) {
            this.removeChatTyper(message.conversationId, message.senderId);
          }
          this.updateConversationLastMessage(message, event.muted);
          this.noteLiveChatMessage(message);
          if (this.receiveChatMessage(message)) {
            const runtime = AppRuntime.getInstance();
            runtime.clearChatNotifications(message.conversationId, message.id).catch(() => {});
            runtime.getChatService().markRead(message.conversationId, message.id).catch(() => {});
          }
        }
        break;
      }
      case 'message_recalled':
        if (conversationId !== undefined && event.messageId !== undefined && event.recalledAt !== undefined) {
          this.applyRecall(conversationId, event.messageId, event.recalledAt, event.recalledBy ?? null);
        }
        break;
      case 'messages_hidden':
        if (conversationId !== undefined && event.messageIds !== undefined) {
          this.applyChatVisibilityChange(conversationId, event.messageIds);
          this.reconcileConversation(conversationId);
        }
        break;
      case 'conversation_cleared':
        if (conversationId !== undefined && event.clearedBeforeId !== undefined) {
          this.applyChatVisibilityChange(conversationId, [], event.clearedBeforeId);
          this.reconcileConversation(conversationId);
        }
        break;
      case 'conversation_updated':
        DriveStore.obtain().handleConversationsChanged();
        this.scheduleChatListRefresh();
        break;
      case 'conversation_read':
      case 'presence_changed':
        this.scheduleChatListRefresh();
        break;
      case 'pins_changed':
        if (conversationId !== undefined && conversationId === this.activeConversationId) {
          this.loadActivePins(conversationId).catch(() => {});
        }
        break;
      case 'favorites_changed':
        this.chatFavoritesVersion++;
        break;
      case 'call_incoming':
      case 'call_accepted':
      case 'call_signal':
      case 'call_ended':
        if (this.canChatCall) {
          CallStore.obtain().handleEvent(event);
        }
        break;
    }
  }

  private noteLiveChatMessage(message: ChatMessage): void {
    if (message.conversationId === this.activeConversationId && this.isChatMessageVisible(message)) {
      this.liveChatMessage = message;
    }
  }

  private scheduleChatListRefresh(): void {
    this.chatListRefreshRequested = true;
    if (this.chatListRefreshTimer >= 0 || this.chatListRefreshRunning) {
      return;
    }
    const session = this.chatSessionRevision;
    this.chatListRefreshTimer = setTimeout(() => {
      this.chatListRefreshTimer = -1;
      this.chatListRefreshRequested = false;
      this.chatListRefreshRunning = true;
      this.refreshConversations().finally(() => {
        if (session === this.chatSessionRevision) {
          this.chatListRefreshRunning = false;
          if (this.chatListRefreshRequested) {
            this.scheduleChatListRefresh();
          }
        }
      });
    }, CHAT_LIST_REFRESH_DELAY_MS);
  }

  private updateConversationLastMessage(message: ChatMessage, muted?: boolean): void {
    if (!this.isChatMessageVisible(message)) {
      return;
    }
    const conversation = this.getConversationById(message.conversationId);
    if (conversation === null) {
      this.reconcileConversation(message.conversationId);
      return;
    }
    const lastId = conversation.lastMessage?.id ?? 0;
    if (message.id <= lastId) {
      return;
    }
    const updated = this.withChatRecall(message);
    conversation.lastMessage = updated;
    conversation.lastMessageAt = updated.createdAt;
    conversation.muted = muted ?? conversation.muted;
    if (updated.id > conversation.lastReadMsgId && updated.senderId !== this.userId && updated.recalledAt === null) {
      conversation.unreadCount++;
    }
    this.upsertConversation(conversation);
  }

  private applyRecall(conversationId: string, messageId: number, recalledAt: string, recalledBy: string | null): void {
    const recall: ChatRecall = { recalledAt: recalledAt, recalledBy: recalledBy };
    this.chatRecalls.set(messageId, recall);
    if (conversationId === this.activeConversationId) {
      this.activeMessages = this.activeMessages.map((message: ChatMessage): ChatMessage => this.withChatRecall(message));
      if (this.latestChatEvents !== null) {
        this.latestChatEvents = this.latestChatEvents.map((message: ChatMessage): ChatMessage => this.withChatRecall(message));
      }
    }
    const queue = this.pendingChat.get(conversationId);
    if (queue !== undefined) {
      let changed = false;
      for (const pending of queue) {
        if (pending.replyTo?.id === messageId && !pending.replyTo.recalled) {
          pending.replyTo = recallChatReply(pending.replyTo);
          changed = true;
        }
      }
      if (changed) {
        this.setPendingChatQueue(conversationId, queue.slice());
      }
    }
    const conversation = this.getConversationById(conversationId);
    if (conversation !== null && conversation.lastMessage !== null) {
      const last = this.withChatRecall(conversation.lastMessage);
      if (last !== conversation.lastMessage) {
        conversation.lastMessage = last;
        this.upsertConversation(conversation);
      }
    }
    this.reconcileConversation(conversationId);
  }

  private withChatRecall(message: ChatMessage): ChatMessage {
    return applyChatRecall(message, this.chatRecalls.get(message.id),
      message.replyTo !== null && this.chatRecalls.has(message.replyTo.id));
  }

  private reconcileConversation(conversationId: string): void {
    if (this.conversationReconciliations.has(conversationId)) {
      this.pendingConversationReconciliations.add(conversationId);
      return;
    }
    const session = this.chatSessionRevision;
    this.conversationReconciliations.add(conversationId);
    this.getConversationDetail(conversationId).then((detail: ChatConversationDetail): void => {
      if (session !== this.chatSessionRevision || !this.loggedIn || !this.chatEnabled) {
        return;
      }
      const conversation = detail.conversation;
      this.applyConversationVisibility(conversation);
      const current = this.getConversationById(conversationId);
      if ((conversation.lastMessage?.id ?? 0) >= (current?.lastMessage?.id ?? 0) &&
        conversation.lastReadMsgId >= (current?.lastReadMsgId ?? 0)) {
        this.upsertConversation(conversation);
      }
    }).catch(() => {}).finally(() => {
      if (session === this.chatSessionRevision) {
        this.conversationReconciliations.delete(conversationId);
        if (this.pendingConversationReconciliations.delete(conversationId)) {
          this.reconcileConversation(conversationId);
        }
      }
    });
  }

  private upsertConversation(conversation: ChatConversationSummary): void {
    const list = this.conversations.filter((item: ChatConversationSummary): boolean => item.id !== conversation.id);
    list.push(conversation);
    this.conversations = sortChatConversations(list);
    this.recomputeUnreadTotal();
    this.updateActiveTypingText();
  }

  private receiveChatMessage(message: ChatMessage): boolean {
    this.confirmPendingChatMessage(message);
    if (message.conversationId !== this.activeConversationId || !this.isChatMessageVisible(message)) {
      return false;
    }
    this.activeNewestEventId = Math.max(this.activeNewestEventId, message.id);
    if (this.latestChatEvents !== null) {
      this.latestChatEvents = mergeChatMessages(this.latestChatEvents, [message], ACTIVE_CHAT_LIMIT);
      if (this.activeHasNewer) {
        return false;
      }
    }
    if (this.activeHasNewer || this.activeMessages.some((item: ChatMessage): boolean => item.id === message.id)) {
      return false;
    }
    this.mergeActiveChat(this.visibleChatMessages([message]));
    return this.latestChatEvents === null;
  }

  private mergeActiveChat(messages: ChatMessage[]): void {
    const next = mergeChatMessages(this.activeMessages, messages, 0);
    if (!this.keepOlderChatHistory && next.length > ACTIVE_CHAT_LIMIT) {
      this.activeMessages = next.slice(-ACTIVE_CHAT_LIMIT);
      this.activeBeforeId = this.activeMessages[0].id;
      this.activeHasOlder = true;
    } else {
      this.activeMessages = next;
    }
  }

  private applyChatVisibilityChange(conversationId: string, ids: number[], clearedBeforeId: number = 0): void {
    let visibility = this.chatVisibility.get(conversationId);
    if (visibility === undefined) {
      visibility = new ChatVisibility();
      this.chatVisibility.set(conversationId, visibility);
    }
    visibility.hide(ids, clearedBeforeId);
    if (this.activeConversationId === conversationId) {
      this.activeMessages = this.visibleChatMessages(this.activeMessages);
      if (this.activeBeforeId <= visibility.clearedBeforeId) {
        this.activeHasOlder = false;
      }
      if (clearedBeforeId > 0 && this.activeHasNewer && this.activeMessages.length === 0 &&
        this.latestChatEvents === null) {
        this.backToLatestChat(conversationId).catch(() => {});
      }
    }
    const conversation = this.getConversationById(conversationId);
    if (conversation !== null) {
      this.applyConversationVisibility(conversation);
      this.conversations = this.conversations.slice();
      this.recomputeUnreadTotal();
    }
  }

  private hasOlderChat(conversationId: string, oldest: number, hasMore: boolean): boolean {
    return hasMore && oldest > (this.chatVisibility.get(conversationId)?.clearedBeforeId ?? 0);
  }

  private isChatIdVisible(conversationId: string, id: number): boolean {
    return this.chatVisibility.get(conversationId)?.isVisible(id) ?? true;
  }

  private isChatMessageVisible(message: ChatMessage): boolean {
    return this.isChatIdVisible(message.conversationId, message.id);
  }

  private visibleChatMessages(messages: ChatMessage[]): ChatMessage[] {
    return messages.filter((message: ChatMessage): boolean => {
      if (!this.isChatMessageVisible(message)) {
        return false;
      }
      if (message.replyTo !== null && !this.isChatIdVisible(message.conversationId, message.replyTo.id)) {
        message.replyTo = null;
      }
      return true;
    }).map((message: ChatMessage): ChatMessage => this.withChatRecall(message));
  }

  private applyConversationVisibility(conversation: ChatConversationSummary): void {
    const lastMessage = conversation.lastMessage;
    if (lastMessage === null) {
      return;
    }
    this.confirmPendingChatMessage(lastMessage);
    if (!this.isChatMessageVisible(lastMessage)) {
      conversation.lastMessage = null;
      conversation.lastMessageAt = null;
    } else {
      if (lastMessage.replyTo !== null && !this.isChatIdVisible(lastMessage.conversationId, lastMessage.replyTo.id)) {
        lastMessage.replyTo = null;
      }
      conversation.lastMessage = this.withChatRecall(lastMessage);
    }
  }

  private async revalidateActiveChat(): Promise<void> {
    const snapshot = this.activeMessages;
    if (!this.loggedIn || !this.canHideChat || snapshot.length === 0) {
      return;
    }
    const conversationId = this.activeConversationId;
    const window = this.chatWindowRevision;
    const revision = ++this.chatRevalidationRevision;
    const lastId = snapshot[snapshot.length - 1].id;
    const missing = new Set<number>();
    for (const message of snapshot) {
      missing.add(message.id);
    }
    const chat = AppRuntime.getInstance().getChatService();
    let cursor = snapshot[0].id - 1;
    while (true) {
      const page = await chat.listMessages(conversationId, { afterId: cursor, limit: 100 });
      if (window !== this.chatWindowRevision || revision !== this.chatRevalidationRevision) {
        return;
      }
      for (const message of page.messages) {
        missing.delete(message.id);
      }
      const newest = page.messages[page.messages.length - 1]?.id ?? 0;
      if (!page.hasMore || newest >= lastId) {
        break;
      }
      if (newest <= cursor) {
        return;
      }
      cursor = newest;
    }
    if (missing.size > 0) {
      this.applyChatVisibilityChange(conversationId, Array.from(missing));
    }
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
