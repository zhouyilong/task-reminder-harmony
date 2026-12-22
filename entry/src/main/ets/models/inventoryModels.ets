// 云端收纳协议 DTO，字段与 task_reminder_core::inventory 对齐。

export interface InventorySeqRow {
  id: string;
  seq: number;
  deletedAt: string | null;
}

export interface InventorySpace {
  id: string;
  kind: string;
  name: string;
  ownerId: string;
  myRole: string;
  memberCount: number;
  itemCount: number;
  seq: number;
  createdAt: string;
}

export interface InventoryInvite {
  id: string;
  spaceId: string;
  spaceName: string;
  memberCount: number;
  inviterId: string;
  inviterName: string;
  inviteeId: string;
  inviteeName: string;
  inviteeUsername: string;
  status: string;
  createdAt: string;
  expiresAt: string;
}

export interface InventorySpaceList {
  spaces: InventorySpace[];
  invites: InventoryInvite[];
}

export interface InventoryMember {
  userId: string;
  username: string;
  nickname: string;
  role: string;
  joinedAt: string;
}

export interface InventoryUserHit {
  id: string;
  username: string;
  nickname: string;
  member: boolean;
  invited: boolean;
}

export interface InventoryPhoto {
  sha256: string;
  thumb: string;
  width: number;
  height: number;
}

export interface InventoryLocation extends InventorySeqRow {
  parentId: string | null;
  name: string;
  kind: string;
  note: string;
  sortOrder: number;
  createdBy: string | null;
  updatedBy: string | null;
  createdAt: string;
  updatedAt: string;
}

export interface InventoryCategory extends InventorySeqRow {
  name: string;
  icon: string;
  sortOrder: number;
}

export interface InventoryItem extends InventorySeqRow {
  locationId: string | null;
  categoryId: string | null;
  name: string;
  quantity: number;
  unit: string;
  minQuantity: number | null;
  ownerUserId: string | null;
  status: string;
  tags: string[];
  purchaseDate: string | null;
  price: number | null;
  expireDate: string | null;
  warrantyUntil: string | null;
  lentTo: string | null;
  lentDue: string | null;
  note: string;
  photos: InventoryPhoto[];
  createdBy: string | null;
  updatedBy: string | null;
  createdAt: string;
  updatedAt: string;
}

export interface InventoryPurchase extends InventorySeqRow {
  itemId: string | null;
  name: string;
  categoryId: string | null;
  quantity: number;
  unit: string;
  estPrice: number | null;
  channel: string;
  link: string;
  locationId: string | null;
  assigneeUserId: string | null;
  needBy: string | null;
  note: string;
  source: string;
  status: string;
  receivedQuantity: number | null;
  paidAmount: number | null;
  purchaseDate: string | null;
  receivedAt: string | null;
  receivedBy: string | null;
  receivedItemId: string | null;
  createdBy: string | null;
  updatedBy: string | null;
  createdAt: string;
  updatedAt: string;
}

export interface InventorySnapshot {
  space: InventorySpace;
  members: InventoryMember[];
  locations: InventoryLocation[];
  categories: InventoryCategory[];
  items: InventoryItem[];
  purchases?: InventoryPurchase[];
  seq: number;
}

export type InventoryChanges = InventorySnapshot;

export interface InventoryMutation {
  seq: number;
  locations?: InventoryLocation[];
  categories?: InventoryCategory[];
  items?: InventoryItem[];
  purchases?: InventoryPurchase[];
}

export interface InventoryTrash {
  locations: InventoryLocation[];
  items: InventoryItem[];
}

export interface InventoryActivity {
  id: number;
  actorId: string | null;
  actorName: string;
  action: string;
  targetType: string;
  targetId: string | null;
  targetName: string;
  summary: string;
  createdAt: string;
}

export interface InventoryActivityPage {
  items: InventoryActivity[];
  hasMore: boolean;
}

export interface InventoryUploadedFile {
  sha256: string;
  size: number;
  mime: string;
  deduplicated: boolean;
}

export interface InventoryFileLookupRequest {
  sha256: string;
  size: number;
}

export interface InventoryEventPayload {
  spaceId: string | null;
  seq: number;
  kind: string;
}

export interface InventoryTodoResult {
  taskId: string;
  created: boolean;
  dueAt: string;
}

export interface InventoryTodoRequest {
  itemId: string;
  kind: InventoryTodoKind;
  date?: string | null;
  title: string;
  content?: string | null;
}

export interface InventoryCreateFamilyRequest {
  id: string;
  name: string;
  rooms?: string[];
  importPersonal?: boolean;
}

export interface InventoryRenameSpaceRequest {
  name: string;
}

export interface InventoryDissolveSpaceRequest {
  confirmName: string;
}

export interface InventoryTransferOwnerRequest {
  userId: string;
}

export interface InventoryInviteRequest {
  userIds: string[];
}

export interface InventoryLocationCreateRequest {
  id: string;
  parentId?: string | null;
  name: string;
  kind: string;
  note?: string;
  sortOrder?: number | null;
}

export interface InventoryLocationPatch {
  name?: string;
  kind?: string;
  note?: string;
  // 省略时保留上级，null 时移到顶层。
  parentId?: string | null;
  sortOrder?: number;
}

export interface InventoryCategoryCreateRequest {
  id: string;
  name: string;
  icon: string;
  sortOrder?: number | null;
}

export interface InventoryCategoryPatch {
  name?: string;
  icon?: string;
  sortOrder?: number;
}

// 可空字段显式传 null 清除，undefined 由 JSON.stringify 省略。
export interface InventoryItemPatch {
  name?: string;
  locationId?: string | null;
  categoryId?: string | null;
  quantity?: number;
  unit?: string;
  minQuantity?: number | null;
  ownerUserId?: string | null;
  status?: string;
  tags?: string[];
  purchaseDate?: string | null;
  price?: number | null;
  expireDate?: string | null;
  warrantyUntil?: string | null;
  lentTo?: string | null;
  lentDue?: string | null;
  note?: string;
  photos?: InventoryPhoto[];
}

export interface InventoryItemCreateRequest extends InventoryItemPatch {
  id: string;
  name: string;
}

export interface InventoryBatchItemsRequest {
  ids: string[];
  locationId?: string | null;
  categoryId?: string | null;
  status?: string;
  ownerUserId?: string | null;
  addTags?: string[];
  removeTags?: string[];
}

export interface InventoryIdsRequest {
  ids: string[];
}

export interface InventoryTransferItemsRequest extends InventoryIdsRequest {
  targetSpaceId: string;
  targetLocationId?: string | null;
}

export interface InventoryTrashPurgeRequest {
  itemIds?: string[];
  locationIds?: string[];
  all?: boolean;
}

export interface InventoryActivityQuery {
  before?: number;
  targetId?: string;
  actorId?: string;
}

export interface InventoryItemFilter {
  locationId?: string | null;
  includeChildren?: boolean;
  categoryId?: string | null;
  owner?: string;
  showInactive?: boolean;
}

export interface InventorySearchContext {
  byId: Map<string, InventoryLocation>;
  categories: Map<string, InventoryCategory>;
  children: Map<string | null, InventoryLocation[]>;
  userId: string;
}

export interface InventoryLocationTreeNode {
  location: InventoryLocation;
  depth: number;
  children: InventoryLocationTreeNode[];
}

export interface InventoryLocationCounts {
  direct: Map<string, number>;
  total: Map<string, number>;
  unplaced: number;
}

export interface InventoryReminderEntry {
  item: InventoryItem;
  kind: InventoryTodoKind;
  date: string | null;
  days: number | null;
}

export interface InventoryReminderGroups {
  expired: InventoryReminderEntry[];
  soon: InventoryReminderEntry[];
  warranty: InventoryReminderEntry[];
  lowStock: InventoryReminderEntry[];
  lent: InventoryReminderEntry[];
}

export interface InventoryShoppingList {
  title: string;
  content: string;
}

export interface InventoryPhotoDimensions {
  width: number;
  height: number;
}

export interface InventoryPhotoEncodeStep {
  edge: number;
  quality: number;
}

export interface InventoryHighlightParts {
  before: string;
  match: string;
  after: string;
}

export interface InventoryNameQuantity {
  name: string;
  quantity: number | null;
}

export type InventorySortKey = 'updated' | 'created' | 'name' | 'expire' | 'quantity';
export type InventoryTodoKind = 'expire' | 'warranty' | 'lent' | 'lowstock' | 'shopping';
export type InventoryPhase = 'loading' | 'unsupported' | 'ready' | 'error';
export type InventoryLocationDeleteMode = 'lift' | 'cascade';

// ---------- 采购（v3.2.24） ----------

export interface InventoryPurchaseCreateRequest {
  id: string;
  name: string;
  itemId?: string | null;
  categoryId?: string | null;
  quantity?: number;
  unit?: string;
  estPrice?: number | null;
  channel?: string;
  link?: string;
  locationId?: string | null;
  assigneeUserId?: string | null;
  needBy?: string | null;
  note?: string;
}

export interface InventoryPurchasePatch {
  name?: string;
  itemId?: string | null;
  categoryId?: string | null;
  quantity?: number;
  unit?: string;
  estPrice?: number | null;
  channel?: string;
  link?: string;
  locationId?: string | null;
  assigneeUserId?: string | null;
  needBy?: string | null;
  note?: string;
  paidAmount?: number | null;
  purchaseDate?: string | null;
}

export interface InventoryReceiveEntry {
  id: string;
  quantity?: number | null;
  paidAmount?: number | null;
  expireDate?: string | null;
  locationId?: string | null;
}

export interface InventoryReceiveRequest {
  purchaseDate?: string | null;
  entries: InventoryReceiveEntry[];
}

export type PurchaseGroupBy = 'category' | 'channel';

export interface PurchaseDraft {
  itemId?: string | null;
  name: string;
  quantity: number;
  unit: string;
  categoryId?: string | null;
  locationId?: string | null;
  estPrice?: number | null;
}

export interface PurchaseStats {
  pending: number;
  estimated: number;
  monthSpent: number;
}

export interface PurchaseGroup {
  key: string;
  label: string;
  purchases: InventoryPurchase[];
}

export interface PurchaseMonthGroup {
  month: string;
  label: string;
  total: number;
  purchases: InventoryPurchase[];
}

export interface PurchaseNeedByHint {
  text: string;
  late: boolean;
}

export interface PurchaseReceiveTarget {
  merge: boolean;
  item: InventoryItem | null;
}
