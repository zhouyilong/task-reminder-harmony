// “今日”页需要关注与工作台角标状态容器（v3.2.26 + v3.2.27）。
// 轻量化核对各应用列表版本（seq / version），有改动再拉明细，驱动今日页与工作台角标。

import { AppStorageV2 } from '@kit.ArkUI';
import {
  AttentionItem,
  AttentionReaderData,
  AttentionSpaceData,
  AttentionTodoState,
  attentionTodoStateKey,
  buildFamilyAttention,
  buildInventoryAttention,
  buildReadingAttention,
  computeAppBadgeCounts,
  extractAttentionReader,
  extractAttentionSpace,
  ignoreAttentionItem,
  mergeAttentionSpace,
  parseIgnoredAttention,
  pruneIgnoredAttention,
  visibleAttentionItems
} from '../common/attentionLogic';
import { FAMILY_FEATURE_CORE, INVENTORY_FEATURE_CORE, READING_FEATURE_CORE } from '../common/constants';
import { formatYmd } from '../common/familyRules';
import { Logger } from '../common/logger';
import { sha256Utf8Bytes } from '../common/recurringTodo';
import { formatDateTime, now } from '../common/time';
import { InventoryInvite, InventoryTodoRequest } from '../models/inventoryModels';
import { ReadingInvite } from '../models/readingModels';
import { AppRuntime } from '../services/AppRuntime';
import { ApiError } from '../services/http/ApiClient';
import { FamilyStore } from './FamilyStore';

const STORE_KEY = 'AttentionStore';
const REFRESH_DEBOUNCE_MS = 2000;
const FOREGROUND_COOLDOWN_MS = 30 * 60 * 1000;

interface CachedInventoryAttention {
  spaces: AttentionSpaceData[];
  invites: InventoryInvite[];
  syncedAt: string;
}

interface CachedReadingAttention {
  readers: AttentionReaderData[];
  invites: ReadingInvite[];
  syncedAt: string;
}

class AttentionSession {
  readonly userId: string;
  readonly serverUrl: string;
  readonly scopeKey: string;
  readonly cachePrefix: string;
  queue: Promise<void> = Promise.resolve();
  invSpaces: AttentionSpaceData[] = [];
  invInvites: InventoryInvite[] = [];
  invSyncedAt: string = '';
  readingReaders: AttentionReaderData[] = [];
  readingInvites: ReadingInvite[] = [];
  readingSyncedAt: string = '';
  ignored: Record<string, string> = {};
  todoStates: Record<string, AttentionTodoState> = {};
  lastRefreshMs: number = 0;

  constructor(userId: string, serverUrl: string) {
    this.userId = userId;
    this.serverUrl = serverUrl;
    this.scopeKey = JSON.stringify([serverUrl, userId]);
    const digest = sha256Utf8Bytes(this.scopeKey);
    let hex = '';
    for (let i = 0; i < 16; i++) {
      hex += digest[i].toString(16).padStart(2, '0');
    }
    this.cachePrefix = 'att-' + hex + '-';
  }
}

@ObservedV2
export class AttentionStore {
  @Trace items: AttentionItem[] = [];
  @Trace badgeByApp: Record<string, number> = {};
  @Trace totalBadgeCount: number = 0;
  @Trace offApps: string[] = [];
  @Trace online: boolean = false;
  @Trace syncedAt: string = '';
  @Trace dataVersion: number = 0;

  private session: AttentionSession | null = null;
  private pendingApps = new Set<string>();
  private debounceTimer: number = -1;

  static obtain(): AttentionStore {
    return AppStorageV2.connect(AttentionStore, STORE_KEY, (): AttentionStore => new AttentionStore()) ??
      new AttentionStore();
  }

  getBadgeCount(appKey: string): number {
    return this.badgeByApp[appKey] ?? 0;
  }

  isAppEnabled(appKey: string): boolean {
    return !this.offApps.includes(appKey);
  }

  getTodoState(item: AttentionItem): AttentionTodoState {
    if (item.todo === null || this.session === null) {
      return 'none';
    }
    return this.session.todoStates[attentionTodoStateKey(item.todo)] ?? 'none';
  }

  reset(): void {
    this.clearDebounce();
    this.session = null;
    this.items = [];
    this.badgeByApp = {};
    this.totalBadgeCount = 0;
    this.online = false;
    this.syncedAt = '';
    this.dataVersion++;
  }

  async init(): Promise<void> {
    const runtime = AppRuntime.getInstance();
    const settings = runtime.getPrefs().getSnapshot();
    if (!runtime.hasActiveAccount() || settings.activeUserId.length === 0) {
      this.reset();
      return;
    }
    this.offApps = settings.attentionOffApps.slice();
    const session = this.ensureSession(settings.activeUserId, settings.serverUrl);
    await this.enqueue(session, async (): Promise<void> => {
      await this.restoreCacheLocked(session);
      await this.recomputeLocked(session);
    });
    // 启动后异步核对列表，不阻塞主渲染。
    this.scheduleRefresh('all', 1200);
  }

  onForeground(): void {
    const session = this.session;
    if (session === null) {
      return;
    }
    if (Date.now() - session.lastRefreshMs >= FOREGROUND_COOLDOWN_MS) {
      this.scheduleRefresh('all', 500);
    } else {
      this.recomputeNow();
    }
  }

  /** 本地待办或家庭数据变化时只重算，不额外发网络请求。 */
  recomputeNow(): void {
    const session = this.session;
    if (session === null) {
      return;
    }
    this.enqueue(session, async (): Promise<void> => {
      await this.recomputeLocked(session);
    }).catch(() => {});
  }

  notifyAppChanged(app: 'inventory' | 'reading' | 'family' | 'all'): void {
    if (this.session === null) {
      return;
    }
    this.scheduleRefresh(app, REFRESH_DEBOUNCE_MS);
  }

  async setAppEnabled(appKey: string, enabled: boolean): Promise<void> {
    const runtime = AppRuntime.getInstance();
    const prefs = runtime.getPrefs();
    const current = prefs.getSnapshot().attentionOffApps.slice();
    const idx = current.indexOf(appKey);
    if (enabled && idx >= 0) {
      current.splice(idx, 1);
    } else if (!enabled && idx < 0) {
      current.push(appKey);
    }
    await prefs.setAttentionOffApps(current);
    this.offApps = prefs.getSnapshot().attentionOffApps.slice();
    if (enabled) {
      this.scheduleRefresh(appKey === 'inventory' || appKey === 'reading' || appKey === 'family' ? appKey : 'all', 200);
    }
    this.recomputeNow();
  }

  async ignoreItem(item: AttentionItem): Promise<void> {
    const session = this.session;
    if (session === null) {
      return;
    }
    session.ignored = ignoreAttentionItem(session.ignored, item);
    await AppRuntime.getInstance().getPrefs().writeWorkbenchJson(
      session.scopeKey, 'attentionIgnored', JSON.stringify(session.ignored)
    );
    await this.enqueue(session, async (): Promise<void> => {
      await this.recomputeLocked(session);
    });
  }

  async addItemToTodo(item: AttentionItem): Promise<boolean> {
    if (item.todo === null) {
      return false;
    }
    const req: InventoryTodoRequest = {
      itemId: item.todo.itemId,
      kind: item.todo.kind,
      date: item.todo.date,
      title: item.todo.title,
      content: item.todo.content
    };
    const res = await AppRuntime.getInstance().createInventoryTodo(req);
    this.recomputeNow();
    return res.created;
  }

  // ---------- 内部实现 ----------

  private ensureSession(userId: string, serverUrl: string): AttentionSession {
    if (this.session !== null && this.session.userId === userId && this.session.serverUrl === serverUrl) {
      return this.session;
    }
    this.clearDebounce();
    this.session = new AttentionSession(userId, serverUrl);
    this.items = [];
    this.badgeByApp = {};
    this.totalBadgeCount = 0;
    return this.session;
  }

  private enqueue(session: AttentionSession, task: () => Promise<void>): Promise<void> {
    const run = session.queue.then(async (): Promise<void> => {
      if (this.session !== session) {
        return;
      }
      await task();
    });
    session.queue = run.catch(() => {});
    return run;
  }

  private clearDebounce(): void {
    if (this.debounceTimer >= 0) {
      clearTimeout(this.debounceTimer);
      this.debounceTimer = -1;
    }
    this.pendingApps.clear();
  }

  private scheduleRefresh(app: string, delayMs: number): void {
    this.pendingApps.add(app);
    if (this.debounceTimer >= 0) {
      clearTimeout(this.debounceTimer);
    }
    this.debounceTimer = setTimeout((): void => {
      this.debounceTimer = -1;
      const apps = Array.from(this.pendingApps);
      this.pendingApps.clear();
      const session = this.session;
      if (session === null) {
        return;
      }
      this.enqueue(session, async (): Promise<void> => {
        await this.refreshAppsLocked(session, apps);
      }).catch(() => {});
    }, delayMs);
  }

  private async restoreCacheLocked(session: AttentionSession): Promise<void> {
    const runtime = AppRuntime.getInstance();
    try {
      const ignoredRaw = await runtime.getPrefs().readWorkbenchJson(session.scopeKey, 'attentionIgnored');
      session.ignored = parseIgnoredAttention(ignoredRaw);
    } catch {
      session.ignored = {};
    }
    try {
      const invRaw = await runtime.getInventoryCacheManager().load(session.userId, session.cachePrefix + 'inv');
      if (invRaw !== null && invRaw.length > 0) {
        const parsed = JSON.parse(invRaw) as CachedInventoryAttention | null;
        if (parsed !== null && Array.isArray(parsed.spaces)) {
          session.invSpaces = parsed.spaces;
          session.invInvites = Array.isArray(parsed.invites) ? parsed.invites : [];
          session.invSyncedAt = typeof parsed.syncedAt === 'string' ? parsed.syncedAt : '';
        }
      }
    } catch {
      // Ignore corrupted cache.
    }
    try {
      const rdRaw = await runtime.getReadingCacheManager().load(session.userId, session.cachePrefix + 'rd');
      if (rdRaw !== null && rdRaw.length > 0) {
        const parsed = JSON.parse(rdRaw) as CachedReadingAttention | null;
        if (parsed !== null && Array.isArray(parsed.readers)) {
          session.readingReaders = parsed.readers;
          session.readingInvites = Array.isArray(parsed.invites) ? parsed.invites : [];
          session.readingSyncedAt = typeof parsed.syncedAt === 'string' ? parsed.syncedAt : '';
        }
      }
    } catch {
      // Ignore corrupted cache.
    }
  }

  private async refreshAppsLocked(session: AttentionSession, apps: string[]): Promise<void> {
    const runtime = AppRuntime.getInstance();
    const settings = runtime.getPrefs().getSnapshot();
    const refreshAll = apps.includes('all');
    let anyOnline = false;

    if ((refreshAll || apps.includes('inventory')) && !this.offApps.includes('inventory') &&
      settings.inventoryFeatures.includes(INVENTORY_FEATURE_CORE)) {
      if (await this.refreshInventoryLocked(session)) {
        anyOnline = true;
      }
    }
    if ((refreshAll || apps.includes('reading')) && !this.offApps.includes('reading') &&
      settings.readingFeatures.includes(READING_FEATURE_CORE)) {
      if (await this.refreshReadingLocked(session)) {
        anyOnline = true;
      }
    }
    if ((refreshAll || apps.includes('family')) && !this.offApps.includes('family') &&
      settings.familyFeatures.includes(FAMILY_FEATURE_CORE) &&
      settings.inventoryFeatures.includes(INVENTORY_FEATURE_CORE)) {
      try {
        await FamilyStore.obtain().init(refreshAll || apps.includes('family'));
        if (FamilyStore.obtain().online) {
          anyOnline = true;
        }
      } catch {
        // Family offline does not block other apps.
      }
    }

    if (this.session !== session) {
      return;
    }
    this.online = anyOnline || FamilyStore.obtain().online;
    if (anyOnline) {
      session.lastRefreshMs = Date.now();
    }
    await this.recomputeLocked(session);
  }

  private async refreshInventoryLocked(session: AttentionSession): Promise<boolean> {
    const runtime = AppRuntime.getInstance();
    const service = runtime.getInventoryService();
    try {
      const list = await service.listSpaces();
      if (this.session !== session) {
        return false;
      }
      const existingById = new Map<string, AttentionSpaceData>();
      for (const s of session.invSpaces) {
        existingById.set(s.space.id, s);
      }
      const nextSpaces: AttentionSpaceData[] = [];
      for (const space of list.spaces) {
        if (this.session !== session) {
          return false;
        }
        const prev = existingById.get(space.id);
        if (prev !== undefined && prev.seq >= space.seq) {
          nextSpaces.push({
            space: space,
            seq: prev.seq,
            items: prev.items,
            purchases: prev.purchases,
            locations: prev.locations
          });
          continue;
        }
        try {
          if (prev !== undefined) {
            try {
              const changes = await service.getChanges(space.id, prev.seq);
              nextSpaces.push(mergeAttentionSpace(prev, changes));
            } catch (err) {
              if (err instanceof ApiError && err.statusCode === 410) {
                nextSpaces.push(extractAttentionSpace(await service.getSnapshot(space.id)));
              } else {
                throw err as Error;
              }
            }
          } else {
            nextSpaces.push(extractAttentionSpace(await service.getSnapshot(space.id)));
          }
        } catch {
          if (prev !== undefined) {
            nextSpaces.push(prev);
          }
        }
      }
      if (this.session !== session) {
        return false;
      }
      session.invSpaces = nextSpaces;
      session.invInvites = list.invites;
      session.invSyncedAt = formatDateTime(now());
      const payload: CachedInventoryAttention = {
        spaces: session.invSpaces,
        invites: session.invInvites,
        syncedAt: session.invSyncedAt
      };
      await runtime.getInventoryCacheManager().save(
        session.userId, session.cachePrefix + 'inv', JSON.stringify(payload));
      return true;
    } catch {
      Logger.debug('AttentionStore', '物品管理关注数据核对失败');
      return false;
    }
  }

  private async refreshReadingLocked(session: AttentionSession): Promise<boolean> {
    const runtime = AppRuntime.getInstance();
    const service = runtime.getReadingService();
    const today = formatYmd(now());
    try {
      const list = await service.listReaders();
      if (this.session !== session) {
        return false;
      }
      const existingById = new Map<string, AttentionReaderData>();
      for (const r of session.readingReaders) {
        existingById.set(r.reader.id, r);
      }
      const nextReaders: AttentionReaderData[] = [];
      for (const reader of list.readers) {
        if (this.session !== session) {
          return false;
        }
        const prev = existingById.get(reader.id);
        if (prev !== undefined && prev.reader.version >= reader.version) {
          nextReaders.push({
            reader: reader,
            plans: prev.plans,
            books: prev.books,
            logs: prev.logs
          });
          continue;
        }
        try {
          const snap = await service.getSnapshot(reader.id);
          nextReaders.push(extractAttentionReader(snap, today));
        } catch {
          if (prev !== undefined) {
            nextReaders.push(prev);
          }
        }
      }
      if (this.session !== session) {
        return false;
      }
      session.readingReaders = nextReaders;
      session.readingInvites = list.invites;
      session.readingSyncedAt = formatDateTime(now());
      const payload: CachedReadingAttention = {
        readers: session.readingReaders,
        invites: session.readingInvites,
        syncedAt: session.readingSyncedAt
      };
      await runtime.getReadingCacheManager().save(
        session.userId, session.cachePrefix + 'rd', JSON.stringify(payload));
      return true;
    } catch {
      Logger.debug('AttentionStore', '阅读成长关注数据核对失败');
      return false;
    }
  }

  private async recomputeLocked(session: AttentionSession): Promise<void> {
    const runtime = AppRuntime.getInstance();
    const settings = runtime.getPrefs().getSnapshot();
    const today = formatYmd(now());
    const rawItems: AttentionItem[] = [];

    if (settings.inventoryFeatures.includes(INVENTORY_FEATURE_CORE)) {
      const invItems = buildInventoryAttention(session.invSpaces, session.invInvites, session.userId, today);
      session.ignored = pruneIgnoredAttention(session.ignored, 'inventory', invItems);
      for (const item of invItems) {
        rawItems.push(item);
      }
    }
    if (settings.readingFeatures.includes(READING_FEATURE_CORE)) {
      const rdItems = buildReadingAttention(session.readingReaders, session.readingInvites, session.userId, today);
      session.ignored = pruneIgnoredAttention(session.ignored, 'reading', rdItems);
      for (const item of rdItems) {
        rawItems.push(item);
      }
    }
    if (settings.familyFeatures.includes(FAMILY_FEATURE_CORE)) {
      const familyStore = FamilyStore.obtain();
      const famItems = buildFamilyAttention(familyStore.boards, familyStore.getTodoRows(today), today);
      session.ignored = pruneIgnoredAttention(session.ignored, 'family', famItems);
      for (const item of famItems) {
        rawItems.push(item);
      }
    }

    const todoRequests: InventoryTodoRequest[] = [];
    for (const item of rawItems) {
      if (item.todo !== null) {
        todoRequests.push({
          itemId: item.todo.itemId,
          kind: item.todo.kind,
          date: item.todo.date,
          title: item.todo.title,
          content: item.todo.content
        });
      }
    }
    if (todoRequests.length > 0) {
      session.todoStates = await runtime.getInventoryTodoStates(todoRequests);
    } else {
      session.todoStates = {};
    }
    if (this.session !== session) {
      return;
    }

    const visible = visibleAttentionItems(rawItems, session.ignored, session.todoStates, this.offApps);
    const badges = computeAppBadgeCounts(visible);
    this.items = visible;
    this.badgeByApp = badges;
    this.totalBadgeCount = visible.length;
    const latestSync = [session.invSyncedAt, session.readingSyncedAt, FamilyStore.obtain().syncedAt]
      .filter((s: string): boolean => s.length > 0)
      .sort()
      .pop() ?? '';
    this.syncedAt = latestSync;
    this.dataVersion++;
  }
}
