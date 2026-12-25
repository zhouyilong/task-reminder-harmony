// 家庭日历全局状态容器（v3.2.27）：管理全部家庭镜像、离线缓存、增量同步、SSE 联动、备注冲突与本地提醒对账。

import { AppStorageV2 } from '@kit.ArkUI';
import { FAMILY_FEATURE_CORE, INVENTORY_FEATURE_CORE } from '../common/constants';
import {
  applyFamilyMutationToBoard,
  buildFamilyTodoRows,
  expandFamilyBoards,
  formatYmd,
  mergeFamilyBoardChanges
} from '../common/familyRules';
import { Logger } from '../common/logger';
import { sha256Utf8Bytes } from '../common/recurringTodo';
import { formatDateTime, generateUuidV4, now } from '../common/time';
import {
  FamilyActivityPage,
  FamilyBoardData,
  FamilyCachedBoard,
  FamilyDeleteScope,
  FamilyEntry,
  FamilyEntryCreateRequest,
  FamilyEntryPatchRequest,
  FamilyEventPayload,
  FamilyLocalReminderMeta,
  FamilyMutation,
  FamilyOccurrenceRow,
  FamilyPersonCreateRequest,
  FamilyPersonPatchRequest,
  FamilyPhase,
  FamilyTodoRow,
  FamilyTrash
} from '../models/familyModels';
import { InventoryEventPayload, InventorySpace } from '../models/inventoryModels';
import { AppRuntime } from '../services/AppRuntime';
import { parseFamilyNoteConflict, validateFamilyBoard } from '../services/family/familyResponses';
import { ApiError } from '../services/http/ApiClient';

const STORE_KEY = 'FamilyStore';
const SPACES_CACHE_NAME = 'spaces';
const REMINDER_META_NAME = 'reminder-meta';

export class FamilyNoteConflictError extends Error {
  readonly serverEntry: FamilyEntry;

  constructor(message: string, serverEntry: FamilyEntry) {
    super(message);
    this.serverEntry = serverEntry;
    this.name = 'FamilyNoteConflictError';
  }
}

interface CachedSpacesIndex {
  spaces: InventorySpace[];
  selectedSpaceId: string;
}

class FamilyAccountSession {
  readonly userId: string;
  readonly serverUrl: string;
  readonly cachePrefix: string;
  queue: Promise<void> = Promise.resolve();
  readonly boards = new Map<string, FamilyBoardData>();
  sinceMap: Record<string, string> = {};

  constructor(userId: string, serverUrl: string) {
    this.userId = userId;
    this.serverUrl = serverUrl;
    const digest = sha256Utf8Bytes(serverUrl + '|' + userId);
    let hex = '';
    for (let i = 0; i < 16; i++) {
      hex += digest[i].toString(16).padStart(2, '0');
    }
    this.cachePrefix = hex + '-';
  }
}

@ObservedV2
export class FamilyStore {
  @Trace phase: FamilyPhase = 'loading';
  @Trace online: boolean = false;
  @Trace syncing: boolean = false;
  @Trace syncedAt: string = '';
  @Trace error: string = '';
  @Trace spaces: InventorySpace[] = [];
  @Trace boards: FamilyBoardData[] = [];
  @Trace currentSpaceId: string = '';
  @Trace mutedSpaceIds: string[] = [];
  @Trace dataVersion: number = 0;

  private session: FamilyAccountSession | null = null;
  private onBoardsChanged: (() => void) | null = null;

  static obtain(): FamilyStore {
    return AppStorageV2.connect(FamilyStore, STORE_KEY, (): FamilyStore => new FamilyStore()) ?? new FamilyStore();
  }

  setOnBoardsChanged(handler: (() => void) | null): void {
    this.onBoardsChanged = handler;
  }

  getBoardsSnapshot(): FamilyBoardData[] {
    return this.boards;
  }

  currentBoard(): FamilyBoardData | null {
    if (this.boards.length === 0) {
      return null;
    }
    return this.boards.find((b: FamilyBoardData): boolean => b.spaceId === this.currentSpaceId) ?? this.boards[0];
  }

  getBoardById(spaceId: string): FamilyBoardData | null {
    return this.boards.find((b: FamilyBoardData): boolean => b.spaceId === spaceId) ?? null;
  }

  isReadonly(): boolean {
    return !this.online;
  }

  isSpaceMuted(spaceId: string): boolean {
    return this.mutedSpaceIds.includes(spaceId);
  }

  async toggleSpaceMuted(spaceId: string): Promise<void> {
    const runtime = AppRuntime.getInstance();
    const prefs = runtime.getPrefs();
    const current = prefs.getSnapshot().familyMutedSpaceIds.slice();
    const idx = current.indexOf(spaceId);
    if (idx >= 0) {
      current.splice(idx, 1);
    } else {
      current.push(spaceId);
    }
    await prefs.setFamilyMutedSpaceIds(current);
    this.mutedSpaceIds = prefs.getSnapshot().familyMutedSpaceIds.slice();
    runtime.reconcileReminders().catch(() => {});
  }

  selectSpace(spaceId: string): void {
    if (spaceId.length === 0 || this.currentSpaceId === spaceId) {
      return;
    }
    if (this.spaces.some((s: InventorySpace): boolean => s.id === spaceId) ||
      this.boards.some((b: FamilyBoardData): boolean => b.spaceId === spaceId)) {
      this.currentSpaceId = spaceId;
      this.persistSpacesIndex().catch(() => {});
    }
  }

  /** 获取当前所有家庭的未完成待办列表。 */
  getTodoRows(todayYmd: string = formatYmd(now())): FamilyTodoRow[] {
    const userId = this.session?.userId ?? AppRuntime.getInstance().getPrefs().getSnapshot().activeUserId;
    return buildFamilyTodoRows(this.boards, userId, todayYmd);
  }

  /** 展开所有（或指定）家庭在 `[fromYmd, toYmd]` 内的日程与待办。 */
  expandOccurrences(fromYmd: string, toYmd: string, todayYmd: string = formatYmd(now()),
    spaceId?: string): FamilyOccurrenceRow[] {
    const userId = this.session?.userId ?? AppRuntime.getInstance().getPrefs().getSnapshot().activeUserId;
    const targetBoards = spaceId !== undefined && spaceId.length > 0 ?
      this.boards.filter((b: FamilyBoardData): boolean => b.spaceId === spaceId) : this.boards;
    return expandFamilyBoards(targetBoards, userId, fromYmd, toYmd, todayYmd);
  }

  reset(): void {
    this.session = null;
    this.phase = 'loading';
    this.online = false;
    this.syncing = false;
    this.syncedAt = '';
    this.error = '';
    this.spaces = [];
    this.boards = [];
    this.currentSpaceId = '';
    this.mutedSpaceIds = [];
    this.dataVersion++;
    AppRuntime.getInstance().setFamilyBoardsProvider((): FamilyBoardData[] => []);
  }

  async init(forceRefresh: boolean = false): Promise<void> {
    const runtime = AppRuntime.getInstance();
    const settings = runtime.getPrefs().getSnapshot();
    if (!runtime.hasActiveAccount() || settings.activeUserId.length === 0) {
      this.reset();
      return;
    }
    this.mutedSpaceIds = settings.familyMutedSpaceIds.slice();
    const session = this.ensureSession(settings.activeUserId, settings.serverUrl);
    runtime.setFamilyBoardsProvider((): FamilyBoardData[] => this.boards);

    await this.enqueue(session, async (): Promise<void> => {
      if (this.boards.length === 0) {
        await this.restoreFromCache(session);
      }
      if (!forceRefresh && this.online && this.boards.length > 0) {
        return;
      }
      await this.refreshAllLocked(session);
    });
  }

  async refresh(): Promise<void> {
    const runtime = AppRuntime.getInstance();
    const settings = runtime.getPrefs().getSnapshot();
    if (!runtime.hasActiveAccount() || settings.activeUserId.length === 0) {
      return;
    }
    const session = this.ensureSession(settings.activeUserId, settings.serverUrl);
    await this.enqueue(session, async (): Promise<void> => {
      await this.refreshAllLocked(session);
    });
  }

  handleFamilyEvent(event: FamilyEventPayload | null): void {
    const runtime = AppRuntime.getInstance();
    const settings = runtime.getPrefs().getSnapshot();
    if (!runtime.hasActiveAccount() || settings.activeUserId.length === 0) {
      return;
    }
    if (!settings.familyFeatures.includes(FAMILY_FEATURE_CORE)) {
      return;
    }
    const session = this.ensureSession(settings.activeUserId, settings.serverUrl);
    this.enqueue(session, async (): Promise<void> => {
      if (event === null) {
        await this.refreshAllLocked(session);
        return;
      }
      const existing = session.boards.get(event.spaceId);
      if (existing !== undefined && existing.seq >= event.seq) {
        return;
      }
      await this.syncBoardLocked(session, event.spaceId);
      this.publishBoards(session);
    }).catch(() => {});
  }

  handleInventoryEvent(event: InventoryEventPayload | null): void {
    if (event === null || event.kind === 'members' || event.kind === 'removed' || event.kind === 'invite') {
      const session = this.session;
      if (session === null) {
        return;
      }
      this.enqueue(session, async (): Promise<void> => {
        if (event !== null && event.kind === 'removed' && event.spaceId !== null) {
          session.boards.delete(event.spaceId);
          this.spaces = this.spaces.filter((s: InventorySpace): boolean => s.id !== event.spaceId);
          await AppRuntime.getInstance().getFamilyCacheManager().remove(
            session.userId, this.boardCacheKey(session, event.spaceId));
          this.publishBoards(session);
          return;
        }
        await this.refreshAllLocked(session);
      }).catch(() => {});
    }
  }

  // ---------- 写操作 ----------

  async createFamilySpace(name: string): Promise<InventorySpace> {
    const runtime = AppRuntime.getInstance();
    const space = await runtime.getInventoryService().createFamily({
      id: generateUuidV4(),
      name: name.trim(),
      importPersonal: false
    });
    await this.refresh();
    this.selectSpace(space.id);
    return space;
  }

  async createPerson(spaceId: string, name: string, color?: string): Promise<FamilyMutation> {
    const req: FamilyPersonCreateRequest = { id: generateUuidV4(), name: name.trim(), color: color };
    const mutation = await AppRuntime.getInstance().getFamilyService().createPerson(spaceId, req);
    await this.applyLocalMutation(spaceId, mutation);
    return mutation;
  }

  async updatePerson(spaceId: string, personId: string, patch: FamilyPersonPatchRequest): Promise<FamilyMutation> {
    const mutation = await AppRuntime.getInstance().getFamilyService().updatePerson(spaceId, personId, patch);
    await this.applyLocalMutation(spaceId, mutation);
    return mutation;
  }

  async deletePerson(spaceId: string, personId: string): Promise<FamilyMutation> {
    const mutation = await AppRuntime.getInstance().getFamilyService().deletePerson(spaceId, personId);
    await this.applyLocalMutation(spaceId, mutation);
    return mutation;
  }

  async createEntry(spaceId: string, request: FamilyEntryCreateRequest): Promise<FamilyMutation> {
    const mutation = await AppRuntime.getInstance().getFamilyService().createEntry(spaceId, request);
    await this.applyLocalMutation(spaceId, mutation);
    return mutation;
  }

  async updateEntry(spaceId: string, entryId: string, patch: FamilyEntryPatchRequest): Promise<FamilyMutation> {
    try {
      const mutation = await AppRuntime.getInstance().getFamilyService().updateEntry(spaceId, entryId, patch);
      await this.applyLocalMutation(spaceId, mutation);
      return mutation;
    } catch (error) {
      if (error instanceof ApiError) {
        const conflictEntry = parseFamilyNoteConflict(error);
        if (conflictEntry !== null) {
          // 同时刷新本地该条目到最新版本号，便于用户决定后重试。
          await this.applyLocalMutation(spaceId, {
            seq: conflictEntry.seq,
            people: [],
            entries: [conflictEntry],
            completions: []
          });
          throw new FamilyNoteConflictError(error.message || '备注已被其他家人修改', conflictEntry);
        }
      }
      throw error as Error;
    }
  }

  async splitEntry(spaceId: string, entryId: string, occurrence: string,
    patch: FamilyEntryPatchRequest): Promise<FamilyMutation> {
    const mutation = await AppRuntime.getInstance().getFamilyService().splitEntry(spaceId, entryId, {
      occurrence: occurrence,
      id: generateUuidV4(),
      patch: patch
    });
    await this.applyLocalMutation(spaceId, mutation);
    return mutation;
  }

  async deleteEntry(spaceId: string, entryId: string, scope: FamilyDeleteScope,
    occurrence?: string): Promise<FamilyMutation> {
    const mutation = await AppRuntime.getInstance().getFamilyService().deleteEntry(spaceId, entryId, {
      scope: scope,
      occurrence: occurrence
    });
    await this.applyLocalMutation(spaceId, mutation);
    return mutation;
  }

  async restoreEntry(spaceId: string, entryId: string, occurrence?: string): Promise<FamilyMutation> {
    const mutation = await AppRuntime.getInstance().getFamilyService().restoreEntry(spaceId, entryId,
      occurrence !== undefined ? { occurrence: occurrence } : {});
    await this.applyLocalMutation(spaceId, mutation);
    return mutation;
  }

  async completeEntry(spaceId: string, entryId: string, occurrence: string, done: boolean): Promise<FamilyMutation> {
    const mutation = await AppRuntime.getInstance().getFamilyService().completeEntry(spaceId, entryId, {
      occurrence: occurrence,
      done: done
    });
    await this.applyLocalMutation(spaceId, mutation);
    return mutation;
  }

  async loadTrash(spaceId: string): Promise<FamilyTrash> {
    return AppRuntime.getInstance().getFamilyService().getTrash(spaceId);
  }

  async loadActivities(spaceId: string, beforeId?: number): Promise<FamilyActivityPage> {
    return AppRuntime.getInstance().getFamilyService().listActivities(spaceId, beforeId);
  }

  // ---------- 内部同步与缓存 ----------

  private ensureSession(userId: string, serverUrl: string): FamilyAccountSession {
    if (this.session !== null && this.session.userId === userId && this.session.serverUrl === serverUrl) {
      return this.session;
    }
    this.session = new FamilyAccountSession(userId, serverUrl);
    this.boards = [];
    this.spaces = [];
    this.currentSpaceId = '';
    this.online = false;
    this.syncedAt = '';
    this.error = '';
    this.phase = 'loading';
    return this.session;
  }

  private enqueue(session: FamilyAccountSession, task: () => Promise<void>): Promise<void> {
    const run = session.queue.then(async (): Promise<void> => {
      if (this.session !== session) {
        return;
      }
      await task();
    });
    session.queue = run.catch(() => {});
    return run;
  }

  private boardCacheKey(session: FamilyAccountSession, spaceId: string): string {
    return session.cachePrefix + 'board-' + spaceId;
  }

  private async restoreFromCache(session: FamilyAccountSession): Promise<void> {
    const cache = AppRuntime.getInstance().getFamilyCacheManager();
    try {
      const metaRaw = await cache.load(session.userId, session.cachePrefix + REMINDER_META_NAME);
      if (metaRaw !== null && metaRaw.length > 0) {
        const parsedMeta = JSON.parse(metaRaw) as FamilyLocalReminderMeta | null;
        if (parsedMeta !== null && parsedMeta.since !== undefined && typeof parsedMeta.since === 'object') {
          session.sinceMap = parsedMeta.since;
        }
      }
    } catch {
      // Ignore malformed meta.
    }
    try {
      const idxRaw = await cache.load(session.userId, session.cachePrefix + SPACES_CACHE_NAME);
      if (idxRaw === null || idxRaw.length === 0) {
        return;
      }
      const parsed = JSON.parse(idxRaw) as CachedSpacesIndex | null;
      if (parsed === null || !Array.isArray(parsed.spaces)) {
        return;
      }
      this.spaces = parsed.spaces;
      if (typeof parsed.selectedSpaceId === 'string' && parsed.selectedSpaceId.length > 0) {
        this.currentSpaceId = parsed.selectedSpaceId;
      }
      let latestSyncedAt = '';
      for (const space of parsed.spaces) {
        const raw = await cache.load(session.userId, this.boardCacheKey(session, space.id));
        if (raw === null || raw.length === 0) {
          continue;
        }
        try {
          const item = JSON.parse(raw) as FamilyCachedBoard | null;
          if (item !== null && item.board !== undefined) {
            const valid = validateFamilyBoard(item.board);
            session.boards.set(valid.spaceId, valid);
            if (typeof item.syncedAt === 'string' && item.syncedAt > latestSyncedAt) {
              latestSyncedAt = item.syncedAt;
            }
          }
        } catch {
          // Ignore corrupted cached board.
        }
      }
      if (latestSyncedAt.length > 0) {
        this.syncedAt = latestSyncedAt;
      }
      this.publishBoards(session);
    } catch {
      // Ignore corrupted index.
    }
  }

  private async persistSpacesIndex(): Promise<void> {
    const session = this.session;
    if (session === null) {
      return;
    }
    const payload: CachedSpacesIndex = {
      spaces: this.spaces,
      selectedSpaceId: this.currentSpaceId
    };
    await AppRuntime.getInstance().getFamilyCacheManager().save(
      session.userId, session.cachePrefix + SPACES_CACHE_NAME, JSON.stringify(payload)
    );
  }

  private async persistBoard(session: FamilyAccountSession, board: FamilyBoardData, syncedAt: string): Promise<void> {
    const payload: FamilyCachedBoard = { board: board, syncedAt: syncedAt };
    await AppRuntime.getInstance().getFamilyCacheManager().save(
      session.userId, this.boardCacheKey(session, board.spaceId), JSON.stringify(payload)
    );
  }

  private async persistReminderMeta(session: FamilyAccountSession): Promise<void> {
    const payload: FamilyLocalReminderMeta = { since: session.sinceMap };
    await AppRuntime.getInstance().getFamilyCacheManager().save(
      session.userId, session.cachePrefix + REMINDER_META_NAME, JSON.stringify(payload)
    );
  }

  private async refreshAllLocked(session: FamilyAccountSession): Promise<void> {
    const runtime = AppRuntime.getInstance();
    let settings = runtime.getPrefs().getSnapshot();
    let supported = settings.familyFeatures.includes(FAMILY_FEATURE_CORE) &&
      settings.inventoryFeatures.includes(INVENTORY_FEATURE_CORE);
    if (!supported) {
      try {
        const health = await runtime.checkHealth(session.serverUrl);
        if (this.session !== session) {
          return;
        }
        settings = runtime.getPrefs().getSnapshot();
        supported = (health.familyFeatures?.includes(FAMILY_FEATURE_CORE) === true) &&
          (health.inventoryFeatures?.includes(INVENTORY_FEATURE_CORE) === true);
      } catch {
        // Offline; fall back to cached state below.
      }
    }
    if (!supported) {
      if (session.boards.size === 0) {
        this.phase = 'unsupported';
      }
      this.online = false;
      return;
    }

    this.syncing = true;
    this.error = '';
    try {
      const spaceList = await runtime.getInventoryService().listSpaces();
      if (this.session !== session) {
        return;
      }
      const familySpaces = spaceList.spaces.filter((s: InventorySpace): boolean => s.kind === 'family');
      this.spaces = familySpaces;
      const validIds = new Set<string>(familySpaces.map<string>((s: InventorySpace): string => s.id));
      const staleIds: string[] = [];
      session.boards.forEach((_b: FamilyBoardData, id: string): void => {
        if (!validIds.has(id)) {
          staleIds.push(id);
        }
      });
      for (const staleId of staleIds) {
        session.boards.delete(staleId);
        await runtime.getFamilyCacheManager().remove(session.userId, this.boardCacheKey(session, staleId));
      }

      for (const space of familySpaces) {
        if (this.session !== session) {
          return;
        }
        await this.syncBoardLocked(session, space.id);
      }
      if (this.session !== session) {
        return;
      }
      this.online = true;
      this.syncedAt = formatDateTime(now());
      this.publishBoards(session);
      await this.persistSpacesIndex();
    } catch (error) {
      if (this.session !== session) {
        return;
      }
      this.online = false;
      if (error instanceof ApiError && error.statusCode === 403) {
        this.phase = 'unsupported';
        return;
      }
      Logger.warn('FamilyStore', '同步家庭日历失败');
      this.error = (error as Error).message || '同步家庭日历失败';
      if (session.boards.size > 0) {
        this.phase = 'ready';
      } else {
        this.phase = 'offlineEmpty';
      }
    } finally {
      if (this.session === session) {
        this.syncing = false;
      }
    }
  }

  private async syncBoardLocked(session: FamilyAccountSession, spaceId: string): Promise<void> {
    const service = AppRuntime.getInstance().getFamilyService();
    const existing = session.boards.get(spaceId);
    let updated: FamilyBoardData;
    if (existing !== undefined) {
      try {
        const changes = await service.getChanges(spaceId, existing.seq);
        updated = mergeFamilyBoardChanges(existing, changes);
      } catch (error) {
        if (error instanceof ApiError && error.statusCode === 410) {
          updated = await service.getSnapshot(spaceId);
        } else if (error instanceof ApiError && error.statusCode === 404) {
          session.boards.delete(spaceId);
          await AppRuntime.getInstance().getFamilyCacheManager().remove(
            session.userId, this.boardCacheKey(session, spaceId));
          return;
        } else {
          throw error as Error;
        }
      }
    } else {
      try {
        updated = await service.getSnapshot(spaceId);
      } catch (error) {
        if (error instanceof ApiError && error.statusCode === 404) {
          return;
        }
        throw error as Error;
      }
      if (session.sinceMap[spaceId] === undefined) {
        session.sinceMap[spaceId] = formatDateTime(now());
        await this.persistReminderMeta(session);
      }
    }
    session.boards.set(spaceId, updated);
    await this.persistBoard(session, updated, formatDateTime(now()));
  }

  private async applyLocalMutation(spaceId: string, mutation: FamilyMutation): Promise<void> {
    const session = this.session;
    if (session === null) {
      return;
    }
    const existing = session.boards.get(spaceId);
    if (existing === undefined) {
      await this.refresh();
      return;
    }
    const next = applyFamilyMutationToBoard(existing, mutation);
    session.boards.set(spaceId, next);
    const ts = formatDateTime(now());
    this.syncedAt = ts;
    await this.persistBoard(session, next, ts);
    this.publishBoards(session);
  }

  private publishBoards(session: FamilyAccountSession): void {
    const list: FamilyBoardData[] = [];
    for (const space of this.spaces) {
      const board = session.boards.get(space.id);
      if (board !== undefined) {
        list.push(board);
      }
    }
    session.boards.forEach((board: FamilyBoardData, id: string): void => {
      if (!list.some((b: FamilyBoardData): boolean => b.spaceId === id)) {
        list.push(board);
      }
    });
    this.boards = list;
    if (list.length === 0) {
      this.currentSpaceId = '';
      this.phase = this.online ? 'empty' : (this.spaces.length === 0 && this.syncedAt.length > 0 ? 'empty' : 'offlineEmpty');
    } else {
      if (!list.some((b: FamilyBoardData): boolean => b.spaceId === this.currentSpaceId)) {
        this.currentSpaceId = list[0].spaceId;
      }
      this.phase = 'ready';
    }
    this.dataVersion++;
    this.onBoardsChanged?.();
    AppRuntime.getInstance().reconcileReminders().catch(() => {});
  }
}
