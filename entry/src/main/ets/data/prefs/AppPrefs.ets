import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { normalizeChatFileLimits } from '../../common/chatFiles';
import { normalizeRecentEmojis } from '../../common/emoji';
import { ChatFileLimits } from '../../models/chatModels';
import { DEFAULT_SERVER_URL, DEVICE_ID_PREFIX, WORKBENCH_DEFAULT_MAX_TABS } from '../../common/constants';
import { normalizeServerUrl } from '../../common/normalize';
import { DEFAULT_REVIEW_PREFS, normalizeReviewPrefs, ReviewPrefs } from '../../common/review';
import { generateUuidV4 } from '../../common/time';
import { normalizeWorkbenchMaxTabs } from '../../common/workbenchCatalog';
import { isKnownThemeMode, ThemeMode, ThemeModeValue } from '../../models/kinds';
import { UserInfo } from '../../models/syncModels';

export interface AppPrefsSnapshot {
  serverUrl: string;
  deviceId: string;
  activeUserId: string;
  activeUsername: string;
  activeNickname: string;
  activeRole: string;
  themeMode: ThemeModeValue;
  quietEnabled: boolean;
  quietStart: string;
  quietEnd: string;
  chatNotificationEnabled: boolean;
  chatSoundEnabled: boolean;
  chatShowContent: boolean;
  chatEffectsEnabled: boolean;
  chatEnabled: boolean;
  chatFeatures: string[];
  chatFileLimits: ChatFileLimits;
  recentEmojis: string[];
  syncFeatures: string[];
  authFeatures: string[];
  workbenchFeatures: string[];
  workbenchMaxTabs: number;
  driveSaveTarget: 'personal' | 'conversation';
  readingFeatures: string[];
  inventoryFeatures: string[];
  inventoryPhotoMaxBytes: number | null;
  familyFeatures: string[];
  showCalendarLunar: boolean;
  showCalendarFamily: boolean;
  attentionOffApps: string[];
  familyMutedSpaceIds: string[];
  reviewPrefs: ReviewPrefs;
}

export function normalizeSyncFeatures(value: string[] | undefined): string[] {
  if (!Array.isArray(value)) {
    return [];
  }
  const features = new Set<string>();
  for (const item of value) {
    if (typeof item === 'string' && item.trim() !== '') {
      features.add(item.trim());
    }
  }
  return Array.from(features);
}

export function normalizeInventoryPhotoMaxBytes(value?: number | null): number | null {
  return typeof value === 'number' && Number.isSafeInteger(value) && value > 0 ? value : null;
}

const DEFAULTS: AppPrefsSnapshot = {
  serverUrl: DEFAULT_SERVER_URL,
  deviceId: '',
  activeUserId: '',
  activeUsername: '',
  activeNickname: '',
  activeRole: '',
  themeMode: ThemeMode.SYSTEM,
  quietEnabled: false,
  quietStart: '22:00',
  quietEnd: '07:00',
  chatNotificationEnabled: true,
  chatSoundEnabled: true,
  chatShowContent: false,
  chatEffectsEnabled: true,
  chatEnabled: false,
  chatFeatures: [],
  chatFileLimits: normalizeChatFileLimits(),
  recentEmojis: [],
  syncFeatures: [],
  authFeatures: [],
  workbenchFeatures: [],
  workbenchMaxTabs: WORKBENCH_DEFAULT_MAX_TABS,
  driveSaveTarget: 'conversation',
  readingFeatures: [],
  inventoryFeatures: [],
  inventoryPhotoMaxBytes: null,
  familyFeatures: [],
  showCalendarLunar: true,
  showCalendarFamily: true,
  attentionOffApps: [],
  familyMutedSpaceIds: [],
  reviewPrefs: DEFAULT_REVIEW_PREFS
};

export class AppPrefs {
  private store: preferences.Preferences | null = null;
  private snapshot: AppPrefsSnapshot = this.validate(DEFAULTS);
  private queue: Promise<void> = Promise.resolve();

  init(context: common.Context): Promise<void> {
    return this.enqueue(async () => {
      if (this.store !== null) {
        return;
      }
      const options: preferences.Options = { name: 'taskreminder' };
      const store = await preferences.getPreferences(context, options);
      const saved = await store.get('snapshot', '');
      let settings: AppPrefsSnapshot = this.validate(DEFAULTS);
      if (typeof saved === 'string' && saved.length > 0) {
        try {
          const data = JSON.parse(saved) as AppPrefsSnapshot | null;
          if (data !== null && typeof data === 'object') {
            settings = this.validate(data);
          }
        } catch (error) {
          // An invalid stored snapshot is replaced with defaults.
        }
      }
      if (settings.deviceId.length === 0) {
        settings.deviceId = DEVICE_ID_PREFIX + generateUuidV4();
      }
      await store.put('snapshot', JSON.stringify(settings));
      await store.flush();
      this.store = store;
      this.snapshot = settings;
    });
  }

  getSnapshot(): AppPrefsSnapshot {
    return this.validate(this.snapshot);
  }

  setServerUrl(serverUrl: string): Promise<void> {
    const normalized = normalizeServerUrl(serverUrl);
    if (normalized === null) {
      return Promise.reject(new Error('服务器地址无效'));
    }
    return this.change((settings: AppPrefsSnapshot) => {
      if (settings.serverUrl !== normalized) {
        settings.serverUrl = normalized;
        settings.chatEnabled = false;
        settings.chatFeatures = [];
        settings.chatFileLimits = normalizeChatFileLimits();
        settings.syncFeatures = [];
        settings.authFeatures = [];
        settings.workbenchFeatures = [];
        settings.readingFeatures = [];
        settings.inventoryFeatures = [];
        settings.inventoryPhotoMaxBytes = null;
        settings.familyFeatures = [];
        settings.activeUserId = '';
        settings.activeUsername = '';
        settings.activeNickname = '';
        settings.activeRole = '';
      }
    });
  }

  setActiveUser(user: UserInfo | null, expectedServerUrl?: string): Promise<void> {
    return this.change((settings: AppPrefsSnapshot) => {
      if (expectedServerUrl !== undefined && settings.serverUrl !== expectedServerUrl) {
        throw new Error('服务器地址已切换');
      }
      settings.activeUserId = user?.id ?? '';
      settings.activeUsername = user?.username ?? '';
      settings.activeNickname = user?.nickname ?? '';
      settings.activeRole = user?.role ?? '';
    });
  }

  setThemeMode(mode: ThemeModeValue): Promise<void> {
    if (!isKnownThemeMode(mode)) {
      return Promise.reject(new Error('主题模式无效'));
    }
    return this.change((settings: AppPrefsSnapshot) => {
      settings.themeMode = mode;
    });
  }

  setQuietHours(enabled: boolean, start: string, end: string): Promise<void> {
    if (!this.validClock(start) || !this.validClock(end)) {
      return Promise.reject(new Error('勿扰时间须为 HH:mm'));
    }
    return this.change((settings: AppPrefsSnapshot) => {
      settings.quietEnabled = enabled;
      settings.quietStart = start;
      settings.quietEnd = end;
    });
  }

  setChatNotification(enabled: boolean, soundEnabled: boolean): Promise<void> {
    return this.change((settings: AppPrefsSnapshot) => {
      settings.chatNotificationEnabled = enabled;
      settings.chatSoundEnabled = soundEnabled;
    });
  }

  setChatShowContent(enabled: boolean): Promise<void> {
    return this.change((settings: AppPrefsSnapshot) => {
      settings.chatShowContent = enabled;
    });
  }

  setChatEffectsEnabled(enabled: boolean): Promise<void> {
    return this.change((settings: AppPrefsSnapshot) => {
      settings.chatEffectsEnabled = enabled;
    });
  }

  setChatEnabled(enabled: boolean): Promise<void> {
    return this.change((settings: AppPrefsSnapshot) => {
      settings.chatEnabled = enabled;
    });
  }

  setSyncFeatures(features: string[]): Promise<void> {
    const normalized = normalizeSyncFeatures(features);
    return this.change((settings: AppPrefsSnapshot) => {
      settings.syncFeatures = normalized;
    });
  }

  setReviewPrefs(prefs: ReviewPrefs): Promise<void> {
    if (prefs.offworkTime !== '' && !this.validClock(prefs.offworkTime)) {
      return Promise.reject(new Error('下班时间须为 HH:mm'));
    }
    const normalized = normalizeReviewPrefs(prefs);
    return this.change((settings: AppPrefsSnapshot) => {
      settings.reviewPrefs = normalized;
    });
  }

  setDriveSaveTarget(target: 'personal' | 'conversation'): Promise<void> {
    return this.change((settings: AppPrefsSnapshot): void => {
      settings.driveSaveTarget = target;
    });
  }

  setWorkbenchMaxTabs(maxTabs: number): Promise<void> {
    const normalized = normalizeWorkbenchMaxTabs(maxTabs);
    return this.change((settings: AppPrefsSnapshot): void => {
      settings.workbenchMaxTabs = normalized;
    });
  }

  setShowCalendarLunar(show: boolean): Promise<void> {
    return this.change((settings: AppPrefsSnapshot) => {
      settings.showCalendarLunar = show;
    });
  }

  setShowCalendarFamily(show: boolean): Promise<void> {
    return this.change((settings: AppPrefsSnapshot) => {
      settings.showCalendarFamily = show;
    });
  }

  setAttentionOffApps(apps: string[]): Promise<void> {
    const normalized = normalizeSyncFeatures(apps);
    return this.change((settings: AppPrefsSnapshot) => {
      settings.attentionOffApps = normalized;
    });
  }

  setFamilyMutedSpaceIds(spaceIds: string[]): Promise<void> {
    const normalized = normalizeSyncFeatures(spaceIds);
    return this.change((settings: AppPrefsSnapshot) => {
      settings.familyMutedSpaceIds = normalized;
    });
  }

  setServerCapabilities(serverUrl: string, chatEnabled: boolean, features: string[],
    chatFeatures: string[], chatFileLimits?: ChatFileLimits, authFeatures?: string[],
    workbenchFeatures?: string[], inventoryFeatures?: string[], inventoryPhotoMaxBytes?: number | null,
    readingFeatures?: string[], familyFeatures?: string[]): Promise<void> {
    const normalized = normalizeSyncFeatures(features);
    const normalizedAuthFeatures = normalizeSyncFeatures(authFeatures);
    return this.change((settings: AppPrefsSnapshot) => {
      if (settings.serverUrl === serverUrl) {
        settings.chatEnabled = chatEnabled;
        settings.chatFeatures = normalizeSyncFeatures(chatFeatures);
        settings.chatFileLimits = normalizeChatFileLimits(chatFileLimits);
        settings.syncFeatures = normalized;
        settings.authFeatures = normalizedAuthFeatures;
        settings.workbenchFeatures = normalizeSyncFeatures(workbenchFeatures);
        settings.readingFeatures = normalizeSyncFeatures(readingFeatures);
        settings.inventoryFeatures = normalizeSyncFeatures(inventoryFeatures);
        settings.inventoryPhotoMaxBytes = normalizeInventoryPhotoMaxBytes(inventoryPhotoMaxBytes);
        settings.familyFeatures = normalizeSyncFeatures(familyFeatures);
      }
    });
  }

  async readWorkbenchJson(scopeKey: string, name: string): Promise<string> {
    await this.queue;
    const saved = await this.requireStore().get(this.workbenchKey(scopeKey, name), '');
    return typeof saved === 'string' ? saved : '';
  }

  writeWorkbenchJson(scopeKey: string, name: string, rawJson: string): Promise<void> {
    return this.enqueue(async () => {
      const store = this.requireStore();
      await store.put(this.workbenchKey(scopeKey, name), rawJson);
      await store.flush();
    });
  }

  private workbenchKey(scopeKey: string, name: string): string {
    return 'wb:' + JSON.stringify([scopeKey, name]);
  }

  private requireStore(): preferences.Preferences {
    if (this.store === null) {
      throw new Error('偏好设置尚未初始化');
    }
    return this.store;
  }

  setRecentEmojis(emojis: string[]): Promise<void> {
    const recent = normalizeRecentEmojis(emojis);
    return this.change((settings: AppPrefsSnapshot) => {
      settings.recentEmojis = recent;
    });
  }

  private validClock(value: string): boolean {
    return /^(?:[01]\d|2[0-3]):[0-5]\d$/.test(value);
  }

  private validate(data: AppPrefsSnapshot): AppPrefsSnapshot {
    return {
      serverUrl: typeof data.serverUrl === 'string' ? normalizeServerUrl(data.serverUrl) ?? DEFAULT_SERVER_URL :
        DEFAULT_SERVER_URL,
      deviceId: typeof data.deviceId === 'string' && /^harmony-[\da-f-]{36}$/i.test(data.deviceId) ? data.deviceId : '',
      activeUserId: typeof data.activeUserId === 'string' ? data.activeUserId : '',
      activeUsername: typeof data.activeUsername === 'string' ? data.activeUsername : '',
      activeNickname: typeof data.activeNickname === 'string' ? data.activeNickname : '',
      activeRole: typeof data.activeRole === 'string' ? data.activeRole : '',
      themeMode: isKnownThemeMode(data.themeMode) ? data.themeMode : ThemeMode.SYSTEM,
      quietEnabled: data.quietEnabled === true,
      quietStart: this.validClock(data.quietStart) ? data.quietStart : DEFAULTS.quietStart,
      quietEnd: this.validClock(data.quietEnd) ? data.quietEnd : DEFAULTS.quietEnd,
      chatNotificationEnabled: data.chatNotificationEnabled !== false,
      chatSoundEnabled: data.chatSoundEnabled !== false,
      chatShowContent: data.chatShowContent === true,
      chatEffectsEnabled: data.chatEffectsEnabled !== false,
      chatEnabled: data.chatEnabled === true,
      chatFeatures: normalizeSyncFeatures(data.chatFeatures),
      chatFileLimits: normalizeChatFileLimits(data.chatFileLimits),
      recentEmojis: normalizeRecentEmojis(data.recentEmojis),
      syncFeatures: normalizeSyncFeatures(data.syncFeatures),
      authFeatures: normalizeSyncFeatures(data.authFeatures),
      workbenchFeatures: normalizeSyncFeatures(data.workbenchFeatures),
      workbenchMaxTabs: normalizeWorkbenchMaxTabs(data.workbenchMaxTabs),
      driveSaveTarget: data.driveSaveTarget === 'personal' ? 'personal' : 'conversation',
      readingFeatures: normalizeSyncFeatures(data.readingFeatures),
      inventoryFeatures: normalizeSyncFeatures(data.inventoryFeatures),
      inventoryPhotoMaxBytes: normalizeInventoryPhotoMaxBytes(data.inventoryPhotoMaxBytes),
      familyFeatures: normalizeSyncFeatures(data.familyFeatures),
      showCalendarLunar: data.showCalendarLunar !== false,
      showCalendarFamily: data.showCalendarFamily !== false,
      attentionOffApps: normalizeSyncFeatures(data.attentionOffApps),
      familyMutedSpaceIds: normalizeSyncFeatures(data.familyMutedSpaceIds),
      reviewPrefs: normalizeReviewPrefs(data.reviewPrefs ?? null)
    };
  }

  private change(mutate: (settings: AppPrefsSnapshot) => void): Promise<void> {
    return this.enqueue(async () => {
      const store = this.requireStore();
      const settings = this.getSnapshot();
      mutate(settings);
      await store.put('snapshot', JSON.stringify(settings));
      await store.flush();
      this.snapshot = settings;
    });
  }

  private enqueue(operation: () => Promise<void>): Promise<void> {
    const result = this.queue.then(operation);
    this.queue = result.catch(() => {});
    return result;
  }
}
