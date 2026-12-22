import { AppStorageV2 } from '@kit.ArkUI';
import { util } from '@kit.ArkTS';
import { INVENTORY_FEATURE_CORE, INVENTORY_FEATURE_PURCHASE } from '../common/constants';
import {
  buildInventoryCsv, buildInventoryReminderGroups, countInventoryReminders, inventoryLocationPath, inventoryMemberName,
  inventoryTodoKey, mergeInventoryRows, todayYmd, unicodeLength
} from '../common/inventoryLogic';
import { buildPurchaseNote, pendingPurchasesOf } from '../common/inventoryPurchaseLogic';
import { parseLargeJson } from '../common/largeJson';
import { Logger } from '../common/logger';
import { sha256Utf8Bytes } from '../common/recurringTodo';
import { now } from '../common/time';
import {
  InventoryActivityPage, InventoryActivityQuery, InventoryBatchItemsRequest, InventoryCategory,
  InventoryCategoryCreateRequest, InventoryCategoryPatch, InventoryCreateFamilyRequest, InventoryDissolveSpaceRequest,
  InventoryEventPayload, InventoryIdsRequest, InventoryInvite, InventoryInviteRequest, InventoryItem,
  InventoryItemCreateRequest, InventoryItemPatch, InventoryLocation, InventoryLocationCreateRequest,
  InventoryLocationDeleteMode, InventoryLocationPatch, InventoryMember, InventoryMutation, InventoryPhase, InventoryPhoto,
  InventoryPurchase, InventoryPurchaseCreateRequest, InventoryPurchasePatch, InventoryReceiveRequest,
  InventoryReminderEntry, InventoryReminderGroups, InventoryRenameSpaceRequest, InventorySeqRow, InventorySnapshot,
  InventorySpace, InventorySpaceList, InventoryTodoRequest, InventoryTodoResult, InventoryTransferItemsRequest,
  InventoryTransferOwnerRequest, InventoryTrash, InventoryTrashPurgeRequest, InventoryUserHit
} from '../models/inventoryModels';
import { AppRuntime } from '../services/AppRuntime';
import { ApiError } from '../services/http/ApiClient';
import { writeInventoryFile } from '../services/inventory/inventoryFiles';
import { validateInventorySnapshot, validateInventorySpaceList } from '../services/inventory/inventoryResponses';
import { InventoryService } from '../services/inventory/InventoryService';
import { AppStore } from './AppStore';

const STORE_KEY = 'InventoryStore';
const RECENT_LOCATION_LIMIT = 5;

interface InventoryCachedSnapshot {
  snapshot: InventorySnapshot;
  syncedAt: string;
}

class InventoryAccountSession {
  readonly userId: string;
  readonly serverUrl: string;
  readonly prefsScope: string;
  readonly cachePrefix: string;
  queue: Promise<void> = Promise.resolve();
  selectedSpaceId = '';
  readonly locations = new Map<string, InventoryLocation>();
  readonly categories = new Map<string, InventoryCategory>();
  readonly items = new Map<string, InventoryItem>();
  readonly purchases = new Map<string, InventoryPurchase>();
  readonly deletedLocations = new Map<string, number>();
  readonly deletedCategories = new Map<string, number>();
  readonly deletedItems = new Map<string, number>();
  readonly deletedPurchases = new Map<string, number>();
  pendingSeq = 0;

  constructor(userId: string, serverUrl: string) {
    this.userId = userId;
    this.serverUrl = serverUrl;
    this.prefsScope = JSON.stringify([serverUrl, userId]);
    const digest = sha256Utf8Bytes(serverUrl);
    let hex = '';
    for (let i = 0; i < 16; i++) {
      hex += digest[i].toString(16).padStart(2, '0');
    }
    this.cachePrefix = hex + '-';
  }

  clearRows(): void {
    this.locations.clear();
    this.categories.clear();
    this.items.clear();
    this.purchases.clear();
    this.clearAppliedTombstones(Infinity);
    this.pendingSeq = 0;
  }

  clearAppliedTombstones(seq: number): void {
    this.pruneTombstones(this.deletedLocations, seq);
    this.pruneTombstones(this.deletedCategories, seq);
    this.pruneTombstones(this.deletedItems, seq);
    this.pruneTombstones(this.deletedPurchases, seq);
  }

  private pruneTombstones(table: Map<string, number>, seq: number): void {
    table.forEach((value: number, id: string): void => {
      if (value <= seq) {
        table.delete(id);
      }
    });
  }
}

@ObservedV2
export class InventoryStore {
  @Trace phase: InventoryPhase = 'loading';
  @Trace online: boolean = false;
  @Trace syncing: boolean = false;
  @Trace syncedAt: string = '';
  @Trace error: string = '';
  @Trace spaces: InventorySpace[] = [];
  @Trace invites: InventoryInvite[] = [];
  @Trace currentSpaceId: string = '';
  @Trace space: InventorySpace | null = null;
  @Trace members: InventoryMember[] = [];
  @Trace locations: InventoryLocation[] = [];
  @Trace categories: InventoryCategory[] = [];
  @Trace items: InventoryItem[] = [];
  @Trace purchases: InventoryPurchase[] = [];
  @Trace seq: number = 0;
  @Trace photoCacheRevision: number = 0;
  @Trace todoDoneKeys: string[] = [];
  @Trace dataVersion: number = 0;
  @Trace recentLocationIds: string[] = [];

  private session: InventoryAccountSession | null = null;

  static obtain(): InventoryStore {
    return AppStorageV2.connect(InventoryStore, STORE_KEY, (): InventoryStore => new InventoryStore()) ??
      new InventoryStore();
  }

  async init(forceReload: boolean = false): Promise<void> {
    const session = this.ensureSession();
    if (session === null) {
      this.phase = 'unsupported';
      return;
    }
    await this.enqueue<void>(session, async (): Promise<void> => {
      if (this.phase === 'ready' && !forceReload) {
        return;
      }
      this.phase = 'loading';
      this.syncing = true;
      this.error = '';
      try {
        await this.initialize(session);
      } catch (error) {
        if (this.isCurrent(session)) {
          this.error = (error as Error).message;
          this.phase = this.space === null ? 'error' : 'ready';
        }
      } finally {
        if (this.isCurrent(session)) {
          this.syncing = false;
        }
      }
    }).catch(() => {});
  }

  openSpace(spaceId: string): Promise<void> {
    const session = this.requireSession();
    return this.enqueue<void>(session, (): Promise<void> => this.withSync(session, async (): Promise<void> => {
      if (!this.spaces.some((space: InventorySpace): boolean => space.id === spaceId)) {
        throw new Error('收纳空间不可用');
      }
      await this.selectSpace(session, spaceId);
    }));
  }

  refreshCurrentSpace(): Promise<void> {
    const session = this.ensureSession();
    if (session === null) {
      return Promise.resolve();
    }
    return this.enqueue<void>(session, (): Promise<void> => this.withSync(session,
      (): Promise<void> => this.refreshData(session)));
  }

  refreshSpaces(): Promise<void> {
    const session = this.ensureSession();
    if (session === null) {
      return Promise.resolve();
    }
    return this.enqueue<void>(session, (): Promise<void> => this.withSync(session,
      (): Promise<void> => this.reloadSpaces(session)));
  }

  async handleEvent(payload: InventoryEventPayload | null): Promise<void> {
    const runtime = AppRuntime.getInstance();
    if (!runtime.hasActiveAccount() || !runtime.getPrefs().getSnapshot().inventoryFeatures.includes(INVENTORY_FEATURE_CORE)) {
      return;
    }
    const session = this.requireSession();
    if (this.phase !== 'ready') {
      await this.init();
    }
    await this.enqueue<void>(session, async (): Promise<void> => {
      if (this.phase !== 'ready') {
        return;
      }
      if (payload === null || payload.kind === 'invite' || payload.kind === 'members' || payload.kind === 'removed') {
        await this.withSync(session, async (): Promise<void> => {
          if (payload?.kind === 'removed' && payload.spaceId !== null) {
            this.forgetSpace(session, payload.spaceId);
          }
          const previous = this.currentSpaceId;
          await this.reloadSpaces(session);
          if (previous === this.currentSpaceId && (payload === null || payload.spaceId === this.currentSpaceId)) {
            await this.refreshData(session);
          }
        });
      } else if (payload.spaceId === this.currentSpaceId && (this.space === null || payload.seq > this.seq)) {
        await this.withSync(session, (): Promise<void> => this.refreshData(session));
      }
    }).catch(() => {});
  }

  reset(): void {
    this.session = null;
    this.phase = 'loading';
    this.online = false;
    this.syncing = false;
    this.error = '';
    this.spaces = [];
    this.invites = [];
    this.recentLocationIds = [];
    this.todoDoneKeys = [];
    this.photoCacheRevision++;
    this.clearSpace();
  }

  isReadonly(): boolean {
    return this.phase !== 'ready' || !this.online || this.space === null;
  }

  isFamilySpace(): boolean {
    return this.space?.kind === 'family';
  }

  isCurrentOwner(): boolean {
    return this.space?.myRole === 'owner';
  }

  supportsPurchase(): boolean {
    return AppRuntime.getInstance().getPrefs().getSnapshot().inventoryFeatures.includes(INVENTORY_FEATURE_PURCHASE);
  }

  getItemById(id?: string | null): InventoryItem | null {
    return id ? this.session?.items.get(id) ?? null : null;
  }

  getItemsMap(): Map<string, InventoryItem> {
    return this.session?.items ?? new Map<string, InventoryItem>();
  }

  getCategoryOrder(id?: string | null): number {
    return this.getCategoryById(id)?.sortOrder ?? Number.MAX_SAFE_INTEGER;
  }

  getPendingPurchaseCount(): number {
    return pendingPurchasesOf(this.purchases).length;
  }

  getLocationById(id?: string | null): InventoryLocation | null {
    return id ? this.session?.locations.get(id) ?? null : null;
  }

  getLocationPath(id?: string | null): string {
    const locations = this.session?.locations;
    return locations === undefined ? '未放置' : inventoryLocationPath(locations, id);
  }

  getCategoryById(id?: string | null): InventoryCategory | null {
    return id ? this.session?.categories.get(id) ?? null : null;
  }

  getCategoryName(id?: string | null): string {
    return this.getCategoryById(id)?.name ?? '未分类';
  }

  getOwnerName(ownerUserId?: string | null): string {
    if (!ownerUserId) {
      return '公共';
    }
    if (ownerUserId === this.session?.userId) {
      return '我';
    }
    const member = this.members.find((entry: InventoryMember): boolean => entry.userId === ownerUserId);
    return member === undefined ? '已退出成员' : inventoryMemberName(member);
  }

  getReminderGroups(): InventoryReminderGroups {
    return buildInventoryReminderGroups(this.items);
  }

  getReminderCount(): number {
    return countInventoryReminders(this.getReminderGroups());
  }

  getBadgeCount(): number {
    return this.invites.length + this.getReminderCount();
  }

  isTodoDone(key: string): boolean {
    return this.todoDoneKeys.includes(key);
  }

  createItem(request: InventoryItemCreateRequest): Promise<InventoryMutation> {
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.createItem(spaceId, request), request.locationId);
  }

  updateItem(id: string, patch: InventoryItemPatch): Promise<InventoryMutation> {
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.updateItem(spaceId, id, patch), patch.locationId);
  }

  batchUpdateItems(request: InventoryBatchItemsRequest): Promise<InventoryMutation> {
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.batchUpdateItems(spaceId, request), request.locationId);
  }

  deleteItems(ids: string[]): Promise<InventoryMutation> {
    const request: InventoryIdsRequest = { ids: ids };
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.deleteItems(spaceId, request));
  }

  restoreItems(ids: string[]): Promise<InventoryMutation> {
    const request: InventoryIdsRequest = { ids: ids };
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.restoreItems(spaceId, request));
  }

  transferItems(request: InventoryTransferItemsRequest): Promise<InventoryMutation> {
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.transferItems(spaceId, request), request.targetLocationId, true);
  }

  createLocation(request: InventoryLocationCreateRequest): Promise<InventoryMutation> {
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.createLocation(spaceId, request));
  }

  updateLocation(id: string, patch: InventoryLocationPatch): Promise<InventoryMutation> {
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.updateLocation(spaceId, id, patch));
  }

  deleteLocation(id: string, mode: InventoryLocationDeleteMode = 'lift'): Promise<InventoryMutation> {
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.deleteLocation(spaceId, id, mode));
  }

  restoreLocations(ids: string[]): Promise<InventoryMutation> {
    const request: InventoryIdsRequest = { ids: ids };
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.restoreLocations(spaceId, request));
  }

  createCategory(request: InventoryCategoryCreateRequest): Promise<InventoryMutation> {
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.createCategory(spaceId, request));
  }

  updateCategory(id: string, patch: InventoryCategoryPatch): Promise<InventoryMutation> {
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.updateCategory(spaceId, id, patch));
  }

  deleteCategory(id: string): Promise<InventoryMutation> {
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.deleteCategory(spaceId, id));
  }

  // ---------- 采购（v3.2.24） ----------

  createPurchase(request: InventoryPurchaseCreateRequest): Promise<InventoryMutation> {
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.createPurchase(spaceId, request), request.locationId);
  }

  updatePurchase(id: string, patch: InventoryPurchasePatch): Promise<InventoryMutation> {
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.updatePurchase(spaceId, id, patch), patch.locationId);
  }

  deletePurchases(ids: string[]): Promise<InventoryMutation> {
    const request: InventoryIdsRequest = { ids: ids };
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.deletePurchases(spaceId, request));
  }

  receivePurchases(request: InventoryReceiveRequest): Promise<InventoryMutation> {
    return this.mutate((service: InventoryService, spaceId: string): Promise<InventoryMutation> =>
      service.receivePurchases(spaceId, request));
  }

  createPurchaseListNote(targetPurchases: InventoryPurchase[]): Promise<InventoryTodoResult> {
    const today = todayYmd();
    const note = buildPurchaseNote(
      targetPurchases,
      today,
      (id: string | null): string => this.getCategoryName(id),
      (id: string | null): number => this.getCategoryOrder(id)
    );
    const idKey = targetPurchases.map<string>((p: InventoryPurchase): string => p.id).sort().join(',').slice(0, 400);
    const req: InventoryTodoRequest = {
      itemId: idKey,
      kind: 'shopping',
      date: today,
      title: note.title,
      content: note.content
    };
    return this.createTodo(req);
  }

  loadTrash(): Promise<InventoryTrash> {
    return this.runInSpace<InventoryTrash>((service: InventoryService, id: string): Promise<InventoryTrash> =>
      service.loadTrash(id));
  }

  purgeTrash(request: InventoryTrashPurgeRequest): Promise<null> {
    return this.runInSpace<null>((service: InventoryService, id: string): Promise<null> =>
      service.purgeTrash(id, request), true);
  }

  loadActivities(query?: InventoryActivityQuery): Promise<InventoryActivityPage> {
    return this.runInSpace<InventoryActivityPage>((service: InventoryService, id: string): Promise<InventoryActivityPage> =>
      service.loadActivities(id, query));
  }

  createFamily(request: InventoryCreateFamilyRequest): Promise<InventorySpace> {
    return this.runAccount<InventorySpace>(async (service: InventoryService, session: InventoryAccountSession):
      Promise<InventorySpace> => {
      const space = await service.createFamily(request);
      this.requireCurrent(session);
      this.upsertSpace(space);
      this.saveSpaceList(session);
      this.changed();
      await this.reconcileAfterWrite(session, (): Promise<void> => this.reloadSpaces(session));
      await this.reconcileAfterWrite(session, (): Promise<void> => this.selectSpace(session, space.id));
      return space;
    });
  }

  renameSpace(name: string): Promise<InventorySpace> {
    const request: InventoryRenameSpaceRequest = { name: name };
    return this.runInSpace<InventorySpace>(async (service: InventoryService, id: string, session: InventoryAccountSession):
      Promise<InventorySpace> => {
      const space = await service.renameSpace(id, request);
      this.requireCurrent(session);
      this.space = space;
      this.upsertSpace(space);
      this.saveSpaceList(session);
      this.saveSnapshot(session);
      return space;
    }, true);
  }

  dissolveSpace(confirmName: string): Promise<null> {
    const request: InventoryDissolveSpaceRequest = { confirmName: confirmName };
    return this.runInSpace<null>(async (service: InventoryService, id: string, session: InventoryAccountSession): Promise<null> => {
      await service.dissolveSpace(id, request);
      this.requireCurrent(session);
      this.forgetSpace(session, id);
      await this.reconcileAfterWrite(session, (): Promise<void> => this.reloadSpaces(session));
      return null;
    }, true);
  }

  transferOwner(userId: string): Promise<InventoryMember[]> {
    const request: InventoryTransferOwnerRequest = { userId: userId };
    return this.runInSpace<InventoryMember[]>(async (service: InventoryService, id: string, session: InventoryAccountSession):
      Promise<InventoryMember[]> => {
      const members = await service.transferOwner(id, request);
      this.requireCurrent(session);
      this.members = members;
      this.changed();
      await this.reconcileAfterWrite(session, (): Promise<void> => this.refreshData(session));
      return members;
    }, true);
  }

  removeMember(userId: string, takeItems: boolean = false): Promise<null> {
    return this.runInSpace<null>(async (service: InventoryService, id: string, session: InventoryAccountSession): Promise<null> => {
      await service.removeMember(id, userId, takeItems);
      this.requireCurrent(session);
      if (userId === session.userId) {
        this.forgetSpace(session, id);
        await this.reconcileAfterWrite(session, (): Promise<void> => this.reloadSpaces(session));
      } else {
        await this.reconcileAfterWrite(session, (): Promise<void> => this.refreshData(session));
      }
      return null;
    }, true);
  }

  async searchUsers(query: string): Promise<InventoryUserHit[]> {
    if (unicodeLength(query.trim()) < 2) {
      return [];
    }
    return this.runInSpace<InventoryUserHit[]>((service: InventoryService, id: string): Promise<InventoryUserHit[]> =>
      service.searchUsers(query, id));
  }

  listSpaceInvites(): Promise<InventoryInvite[]> {
    return this.runInSpace<InventoryInvite[]>((service: InventoryService, id: string): Promise<InventoryInvite[]> =>
      service.listSpaceInvites(id));
  }

  sendInvites(userIds: string[]): Promise<InventoryInvite[]> {
    const request: InventoryInviteRequest = { userIds: userIds };
    return this.runInSpace<InventoryInvite[]>((service: InventoryService, id: string): Promise<InventoryInvite[]> =>
      service.sendInvites(id, request), true);
  }

  cancelInvite(inviteId: string): Promise<null> {
    return this.runAccount<null>((service: InventoryService): Promise<null> => service.cancelInvite(inviteId));
  }

  acceptInvite(inviteId: string): Promise<InventorySpace> {
    return this.runAccount<InventorySpace>(async (service: InventoryService, session: InventoryAccountSession):
      Promise<InventorySpace> => {
      const space = await service.acceptInvite(inviteId);
      this.requireCurrent(session);
      this.dismissInvite(session, inviteId);
      this.upsertSpace(space);
      this.saveSpaceList(session);
      this.changed();
      await this.reconcileAfterWrite(session, (): Promise<void> => this.reloadSpaces(session));
      await this.reconcileAfterWrite(session, (): Promise<void> => this.selectSpace(session, space.id));
      return space;
    });
  }

  declineInvite(inviteId: string): Promise<null> {
    return this.runAccount<null>(async (service: InventoryService, session: InventoryAccountSession): Promise<null> => {
      await service.declineInvite(inviteId);
      this.requireCurrent(session);
      this.dismissInvite(session, inviteId);
      await this.reconcileAfterWrite(session, (): Promise<void> => this.reloadSpaces(session));
      return null;
    });
  }

  async uploadPhotoFromUri(uri: string): Promise<InventoryPhoto> {
    const session = this.requireSession();
    this.requireWritable();
    const runtime = AppRuntime.getInstance();
    try {
      const photo = await runtime.getInventoryPhotoManager().compressAndUploadFromUri(uri,
        runtime.getPrefs().getSnapshot().inventoryPhotoMaxBytes);
      this.requireCurrent(session);
      this.photoCacheRevision++;
      return photo;
    } catch (error) {
      this.recordFailure(session, error as Error);
      throw error as Error;
    }
  }

  async ensurePhotoPath(spaceId: string, sha256: string): Promise<string> {
    const session = this.requireSession();
    if (!this.spaces.some((space: InventorySpace): boolean => space.id === spaceId)) {
      throw new Error('收纳空间不可用');
    }
    const manager = AppRuntime.getInstance().getInventoryPhotoManager();
    const cached = manager.getCachedPhotoPath(sha256);
    if (cached !== null) {
      return cached;
    }
    const path = await manager.ensureDownloadedPhoto(spaceId, sha256);
    this.requireCurrent(session);
    this.photoCacheRevision++;
    return path;
  }

  async savePhotoToUri(localPath: string, destUri: string): Promise<void> {
    const session = this.requireSession();
    await AppRuntime.getInstance().getInventoryPhotoManager().copyPhotoToUri(localPath, destUri);
    this.requireCurrent(session);
  }

  async detectPhotoMime(localPath: string): Promise<string> {
    const session = this.requireSession();
    const mime = await AppRuntime.getInstance().getInventoryPhotoManager().detectCachedPhotoMime(localPath);
    this.requireCurrent(session);
    return mime;
  }

  getCachedPhotoPath(sha256: string): string | null {
    return this.session === null ? null : AppRuntime.getInstance().getInventoryPhotoManager().getCachedPhotoPath(sha256);
  }

  async createTodo(request: InventoryTodoRequest): Promise<InventoryTodoResult> {
    const session = this.requireSession();
    const result = await AppStore.obtain().createInventoryTodo(request);
    this.requireCurrent(session);
    const key = `${request.itemId}:${request.kind}:${request.date ?? ''}`;
    const undated = `${request.itemId}:${request.kind}:`;
    const groups = this.getReminderGroups();
    const markUndated = groups.lowStock.concat(groups.lent).some((entry: InventoryReminderEntry): boolean =>
      inventoryTodoKey(entry) === undated);
    const done = new Set<string>(this.todoDoneKeys);
    done.add(key);
    if (markUndated) {
      done.add(undated);
    }
    this.todoDoneKeys = Array.from(done);
    return result;
  }

  buildCurrentSpaceCsv(): string {
    const session = this.session;
    return buildInventoryCsv(this.items, session?.locations ?? new Map<string, InventoryLocation>(),
      session?.categories ?? new Map<string, InventoryCategory>(), (id: string | null): string => this.getOwnerName(id));
  }

  async exportCsvToUri(destUri: string): Promise<void> {
    this.requireSession();
    if (this.space === null) {
      throw new Error('收纳空间尚未加载');
    }
    const data = util.TextEncoder.create().encodeInto(this.buildCurrentSpaceCsv());
    await writeInventoryFile(destUri, data.buffer as ArrayBuffer, true);
  }

  rememberRecentLocation(id: string): void {
    const session = this.session;
    if (session !== null && /^[a-zA-Z0-9-]+$/.test(id)) {
      this.recentLocationIds = [id].concat(this.recentLocationIds.filter((entry: string): boolean => entry !== id))
        .slice(0, RECENT_LOCATION_LIMIT);
      this.writePreference(session, 'inventoryRecentLocations', JSON.stringify(this.recentLocationIds));
    }
  }

  private async initialize(session: InventoryAccountSession): Promise<void> {
    const runtime = AppRuntime.getInstance();
    let supported = runtime.getPrefs().getSnapshot().inventoryFeatures.includes(INVENTORY_FEATURE_CORE);
    if (!supported) {
      try {
        const health = await runtime.checkHealth(session.serverUrl);
        supported = health.inventoryFeatures?.includes(INVENTORY_FEATURE_CORE) === true;
        this.requireCurrent(session);
        if (!supported) {
          this.phase = 'unsupported';
          this.online = true;
          this.clearSpace();
          this.spaces = [];
          this.invites = [];
          this.changed();
          return;
        }
      } catch (error) {
        this.requireCurrent(session);
        this.recordFailure(session, error as Error);
      }
    }
    await this.restorePreferences(session);
    if (supported) {
      try {
        await this.loadSpaces(session);
      } catch (error) {
        this.requireCurrent(session);
        this.recordFailure(session, error as Error);
      }
    }
    if (!this.online) {
      await this.restoreSpaceList(session);
    }
    if (this.spaces.length === 0) {
      this.phase = 'error';
      if (this.error === '') {
        this.error = this.online ? '暂无可用的收纳空间' : '离线，且本机没有缓存的收纳空间';
      }
      return;
    }
    await this.selectSpace(session, this.pickSpace(session));
  }

  private async restorePreferences(session: InventoryAccountSession): Promise<void> {
    const prefs = AppRuntime.getInstance().getPrefs();
    try {
      const rawSpace = await prefs.readWorkbenchJson(session.prefsScope, 'inventorySelectedSpace');
      const rawRecent = await prefs.readWorkbenchJson(session.prefsScope, 'inventoryRecentLocations');
      this.requireCurrent(session);
      const recent = rawRecent === '' ? [] : JSON.parse(rawRecent) as (Object | null)[];
      if (Array.isArray(recent)) {
        const ids = new Set<string>();
        for (const id of recent) {
          if (typeof id === 'string' && /^[a-zA-Z0-9-]+$/.test(id)) {
            ids.add(id);
          }
        }
        this.recentLocationIds = Array.from(ids).slice(0, RECENT_LOCATION_LIMIT);
      }
      const selected = rawSpace === '' ? '' : JSON.parse(rawSpace) as string;
      session.selectedSpaceId = typeof selected === 'string' ? selected : '';
    } catch (error) {
      this.requireCurrent(session);
    }
  }

  private async restoreSpaceList(session: InventoryAccountSession): Promise<void> {
    try {
      const raw = await AppRuntime.getInstance().getInventoryCacheManager().load(session.userId, session.cachePrefix + 'spaces');
      this.requireCurrent(session);
      if (raw !== null) {
        const list = validateInventorySpaceList(JSON.parse(raw) as InventorySpaceList);
        this.spaces = list.spaces;
        this.invites = list.invites;
        this.changed();
      }
    } catch (error) {
      this.requireCurrent(session);
    }
  }

  private async loadSpaces(session: InventoryAccountSession): Promise<void> {
    const list = await this.service().listSpaces();
    this.requireCurrent(session);
    const allowed = new Set<string>(list.spaces.map<string>((space: InventorySpace): string => space.id));
    for (const old of this.spaces) {
      if (!allowed.has(old.id)) {
        this.removeCachedSpace(session, old.id);
      }
    }
    if (this.currentSpaceId !== '' && !allowed.has(this.currentSpaceId)) {
      this.clearSpace();
    }
    this.spaces = list.spaces;
    this.invites = list.invites;
    this.online = true;
    this.error = '';
    this.saveSpaceList(session);
    this.changed();
  }

  private async reloadSpaces(session: InventoryAccountSession): Promise<void> {
    await this.loadSpaces(session);
    if (this.currentSpaceId === '') {
      await this.selectSpace(session, this.pickSpace(session));
    }
  }

  private pickSpace(session: InventoryAccountSession): string {
    if (this.currentSpaceId !== '') {
      return this.currentSpaceId;
    }
    if (this.spaces.some((space: InventorySpace): boolean => space.id === session.selectedSpaceId)) {
      return session.selectedSpaceId;
    }
    return this.spaces.find((space: InventorySpace): boolean => space.kind === 'family')?.id ?? this.spaces[0]?.id ?? '';
  }

  private async selectSpace(session: InventoryAccountSession, spaceId: string, reloadOnMissing: boolean = true): Promise<void> {
    this.requireCurrent(session);
    if (this.currentSpaceId !== spaceId) {
      this.clearSpace();
      this.currentSpaceId = spaceId;
      if (spaceId !== '') {
        await this.restoreSnapshot(session, spaceId);
      }
    }
    if (spaceId === '') {
      this.phase = 'error';
      this.error = '暂无可用的收纳空间';
      return;
    }
    session.selectedSpaceId = spaceId;
    this.writePreference(session, 'inventorySelectedSpace', JSON.stringify(spaceId));
    await this.refreshData(session, reloadOnMissing);
  }

  private async restoreSnapshot(session: InventoryAccountSession, spaceId: string): Promise<void> {
    try {
      const raw = await AppRuntime.getInstance().getInventoryCacheManager().load(session.userId,
        session.cachePrefix + 'space-' + spaceId);
      this.requireCurrent(session);
      if (raw !== null) {
        const cached = await parseLargeJson<InventoryCachedSnapshot | null>(raw);
        this.requireCurrent(session);
        if (cached !== null && typeof cached.syncedAt === 'string') {
          this.applySnapshot(session, validateInventorySnapshot(cached.snapshot, spaceId), true);
          this.syncedAt = cached.syncedAt;
          this.phase = 'ready';
        }
      }
    } catch (error) {
      this.requireCurrent(session);
    }
  }

  private async refreshData(session: InventoryAccountSession, reloadOnMissing: boolean = true): Promise<void> {
    const id = this.currentSpaceId;
    if (id === '') {
      return;
    }
    const snapshot = this.space === null;
    try {
      try {
        const result = snapshot ? await this.service().getSnapshot(id) : await this.service().getChanges(id, this.seq);
        this.requireCurrent(session);
        this.applySnapshot(session, result, snapshot);
      } catch (error) {
        this.requireCurrent(session);
        if (!(error instanceof ApiError) || error.statusCode !== 410 || snapshot) {
          throw error as Error;
        }
        const result = await this.service().getSnapshot(id);
        this.requireCurrent(session);
        this.applySnapshot(session, result, true);
      }
      this.online = true;
      this.error = '';
      this.phase = 'ready';
      this.syncedAt = now().toISOString();
      this.saveSnapshot(session);
      this.saveSpaceList(session);
    } catch (error) {
      this.requireCurrent(session);
      this.recordFailure(session, error as Error);
      if (error instanceof ApiError && error.statusCode === 404) {
        this.forgetSpace(session, id);
        if (reloadOnMissing) {
          await this.reconcileAfterWrite(session, (): Promise<void> => this.loadSpaces(session));
        }
        const next = this.pickSpace(session);
        await this.selectSpace(session, next, false);
      } else if (this.space === null) {
        this.phase = 'error';
      }
    }
  }

  private applySnapshot(session: InventoryAccountSession, snapshot: InventorySnapshot, replace: boolean): void {
    if (replace) {
      session.clearRows();
    }
    mergeInventoryRows<InventoryLocation>(session.locations, snapshot.locations, session.deletedLocations);
    mergeInventoryRows<InventoryCategory>(session.categories, snapshot.categories, session.deletedCategories);
    mergeInventoryRows<InventoryItem>(session.items, snapshot.items, session.deletedItems);
    mergeInventoryRows<InventoryPurchase>(session.purchases, snapshot.purchases, session.deletedPurchases);
    this.seq = snapshot.seq;
    session.clearAppliedTombstones(this.seq);
    this.space = snapshot.space;
    this.members = snapshot.members;
    this.upsertSpace(snapshot.space);
    this.publishRows(session);
  }

  private applyMutation(session: InventoryAccountSession, mutation: InventoryMutation): void {
    if (mutation.seq < this.seq) {
      return;
    }
    this.mergeMutationRows<InventoryLocation>(session.locations, mutation.locations, session.deletedLocations);
    this.mergeMutationRows<InventoryCategory>(session.categories, mutation.categories, session.deletedCategories);
    this.mergeMutationRows<InventoryItem>(session.items, mutation.items, session.deletedItems);
    this.mergeMutationRows<InventoryPurchase>(session.purchases, mutation.purchases, session.deletedPurchases);
    if (mutation.seq === this.seq + 1) {
      this.seq = mutation.seq;
    }
    session.pendingSeq = Math.max(session.pendingSeq, mutation.seq);
    session.clearAppliedTombstones(this.seq);
    this.syncedAt = now().toISOString();
    this.publishRows(session);
    this.saveSnapshot(session);
  }

  private mergeMutationRows<T extends InventorySeqRow>(table: Map<string, T>, rows: T[] | undefined,
    tombstones: Map<string, number>): void {
    // 幂等重试可能返回旧行，已跨过的游标保证它的最终状态已经在本地。
    const fresh = rows?.filter((row: T): boolean => row.seq > this.seq);
    mergeInventoryRows<T>(table, fresh, tombstones);
  }

  private mutate(operation: (service: InventoryService, spaceId: string) => Promise<InventoryMutation>,
    locationId?: string | null, refreshList: boolean = false): Promise<InventoryMutation> {
    return this.runInSpace<InventoryMutation>(async (service: InventoryService, id: string,
      session: InventoryAccountSession): Promise<InventoryMutation> => {
      const mutation = await operation(service, id);
      this.requireCurrent(session);
      this.applyMutation(session, mutation);
      if (locationId) {
        this.rememberRecentLocation(locationId);
      }
      if (mutation.seq > this.seq) {
        await this.reconcileAfterWrite(session, (): Promise<void> => this.refreshData(session));
      }
      if (refreshList) {
        await this.reconcileAfterWrite(session, (): Promise<void> => this.reloadSpaces(session));
      }
      return mutation;
    }, true);
  }

  private async reconcileAfterWrite(session: InventoryAccountSession, action: () => Promise<void>): Promise<void> {
    try {
      await action();
    } catch (error) {
      this.requireCurrent(session);
      this.recordFailure(session, error as Error);
    }
  }

  private async runInSpace<T>(operation: (service: InventoryService, id: string, session: InventoryAccountSession) => Promise<T>,
    writes: boolean = false): Promise<T> {
    const session = this.requireSession();
    const id = this.currentSpaceId;
    return this.enqueue<T>(session, (): Promise<T> => {
      if (id === '' || id !== this.currentSpaceId) {
        throw new Error('收纳空间已切换');
      }
      if (writes) {
        this.requireWritable();
      }
      return operation(this.service(), id, session);
    });
  }

  private async runAccount<T>(operation: (service: InventoryService, session: InventoryAccountSession) => Promise<T>):
    Promise<T> {
    const session = this.requireSession();
    return this.enqueue<T>(session, (): Promise<T> => {
      if (!this.online || this.phase !== 'ready') {
        throw new Error('离线时无法修改收纳数据');
      }
      return operation(this.service(), session);
    });
  }

  private enqueue<T>(session: InventoryAccountSession, operation: () => Promise<T>): Promise<T> {
    const next = session.queue.then<T>(async (): Promise<T> => {
      this.requireCurrent(session);
      try {
        const result = await operation();
        this.requireCurrent(session);
        return result;
      } catch (error) {
        this.recordFailure(session, error as Error);
        throw error as Error;
      }
    });
    session.queue = next.then(() => {}, () => {});
    return next;
  }

  private async withSync(session: InventoryAccountSession, action: () => Promise<void>): Promise<void> {
    this.syncing = true;
    this.error = '';
    try {
      await action();
    } finally {
      if (this.isCurrent(session)) {
        this.syncing = false;
      }
    }
  }

  private recordFailure(session: InventoryAccountSession, error: Error): void {
    if (this.isCurrent(session)) {
      if (error instanceof ApiError && error.code === 'network_error') {
        this.online = false;
      }
      this.error = error.message;
    }
  }

  private publishRows(session: InventoryAccountSession): void {
    this.locations = Array.from(session.locations.values());
    this.categories = Array.from(session.categories.values())
      .sort((a: InventoryCategory, b: InventoryCategory): number => a.sortOrder - b.sortOrder);
    this.items = Array.from(session.items.values());
    this.purchases = Array.from(session.purchases.values());
    this.changed();
  }

  private clearSpace(): void {
    this.session?.clearRows();
    this.currentSpaceId = '';
    this.space = null;
    this.members = [];
    this.items = [];
    this.purchases = [];
    this.categories = [];
    this.locations = [];
    this.seq = 0;
    this.syncedAt = '';
    this.changed();
  }

  private upsertSpace(space: InventorySpace): void {
    const index = this.spaces.findIndex((entry: InventorySpace): boolean => entry.id === space.id);
    const updated = this.spaces.slice();
    if (index >= 0) {
      updated[index] = space;
    } else {
      updated.push(space);
    }
    this.spaces = updated;
  }

  private dismissInvite(session: InventoryAccountSession, id: string): void {
    this.invites = this.invites.filter((invite: InventoryInvite): boolean => invite.id !== id);
    this.saveSpaceList(session);
    this.changed();
  }

  private forgetSpace(session: InventoryAccountSession, id: string): void {
    this.spaces = this.spaces.filter((space: InventorySpace): boolean => space.id !== id);
    this.invites = this.invites.filter((invite: InventoryInvite): boolean => invite.spaceId !== id);
    if (this.currentSpaceId === id) {
      this.clearSpace();
    }
    this.removeCachedSpace(session, id);
    this.saveSpaceList(session);
    this.changed();
  }

  private changed(): void {
    this.dataVersion++;
    AppStore.obtain().setWorkbenchAppBadge('inventory', this.getBadgeCount());
  }

  private saveSpaceList(session: InventoryAccountSession): void {
    const list: InventorySpaceList = { spaces: this.spaces, invites: this.invites };
    this.saveCache(session, 'spaces', JSON.stringify(list));
  }

  private saveSnapshot(session: InventoryAccountSession): void {
    const space = this.space;
    if (space === null || session.pendingSeq > this.seq) {
      return;
    }
    const snapshot: InventorySnapshot = {
      space: space, members: this.members, locations: this.locations, categories: this.categories,
      items: this.items, purchases: this.purchases, seq: this.seq
    };
    const cached: InventoryCachedSnapshot = { snapshot: snapshot, syncedAt: this.syncedAt };
    this.saveCache(session, 'space-' + space.id, JSON.stringify(cached));
  }

  private saveCache(session: InventoryAccountSession, key: string, json: string): void {
    AppRuntime.getInstance().getInventoryCacheManager().save(session.userId, session.cachePrefix + key, json)
      .catch(() => Logger.warn('InventoryStore', '保存收纳离线缓存失败'));
  }

  private removeCachedSpace(session: InventoryAccountSession, id: string): void {
    AppRuntime.getInstance().getInventoryCacheManager().remove(session.userId, session.cachePrefix + 'space-' + id)
      .catch(() => Logger.warn('InventoryStore', '删除收纳离线缓存失败'));
  }

  private writePreference(session: InventoryAccountSession, key: string, value: string): void {
    AppRuntime.getInstance().getPrefs().writeWorkbenchJson(session.prefsScope, key, value)
      .catch(() => Logger.warn('InventoryStore', '保存收纳偏好失败'));
  }

  private ensureSession(): InventoryAccountSession | null {
    const runtime = AppRuntime.getInstance();
    const settings = runtime.getPrefs().getSnapshot();
    if (!runtime.hasActiveAccount() || settings.activeUserId === '') {
      return null;
    }
    const current = this.session;
    if (current !== null && current.userId === settings.activeUserId && current.serverUrl === settings.serverUrl) {
      return current;
    }
    if (current !== null) {
      this.reset();
    }
    const session = new InventoryAccountSession(settings.activeUserId, settings.serverUrl);
    this.session = session;
    return session;
  }

  private requireSession(): InventoryAccountSession {
    const session = this.ensureSession();
    if (session === null) {
      throw new ApiError(401, 'auth_required', '请先登录云端账号');
    }
    return session;
  }

  private isCurrent(session: InventoryAccountSession): boolean {
    return this.session === session && AppRuntime.getInstance().hasActiveAccount();
  }

  private requireCurrent(session: InventoryAccountSession): void {
    if (!this.isCurrent(session)) {
      throw new ApiError(0, 'session_changed', '会话已切换');
    }
  }

  private requireWritable(): void {
    if (this.isReadonly()) {
      throw new Error('当前收纳空间为只读');
    }
  }

  private service(): InventoryService {
    return AppRuntime.getInstance().getInventoryService();
  }
}
