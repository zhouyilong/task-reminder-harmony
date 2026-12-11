import {
  INVENTORY_MAX_LOCATION_DEPTH, INVENTORY_SOON_DAYS, INVENTORY_UNPLACED
} from './constants';
import { recurringTodoDue, sha256Utf8Bytes } from './recurringTodo';
import { formatDate, formatDateTime, now } from './time';
import {
  InventoryCategory, InventoryHighlightParts, InventoryItem, InventoryItemFilter, InventoryLocation,
  InventoryLocationCounts, InventoryLocationTreeNode, InventoryMember, InventoryNameQuantity, InventoryPhotoDimensions,
  InventoryPhotoEncodeStep, InventoryReminderEntry, InventoryReminderGroups, InventorySearchContext, InventorySeqRow,
  InventoryShoppingList, InventorySortKey
} from '../models/inventoryModels';

export const INVENTORY_STATUS_ORDER: string[] = ['stored', 'in_use', 'lent', 'used_up', 'disposed'];
export const INVENTORY_INACTIVE_STATUSES: string[] = ['used_up', 'disposed'];

const STATUS_LABELS: string[] = ['收纳中', '在用', '借出', '已用完', '已处理'];
const LOCATION_KINDS: string[] = ['room', 'furniture', 'container', 'area'];
const LOCATION_LABELS: string[] = ['房间', '家具', '收纳容器', '区域'];
const AVATAR_COLORS: string[] = ['rose', 'blue', 'green', 'violet', 'amber', 'cyan', 'orange', 'slate'];
const MAX_QUANTITY = 1_000_000;
const MAX_PRICE = 100_000_000;
const MS_PER_DAY = 86_400_000;
const DAYS_PER_400_YEARS = 146097;

export function inventoryStatusLabel(status: string): string {
  return STATUS_LABELS[INVENTORY_STATUS_ORDER.indexOf(status)] ?? '未知';
}

export function inventoryLocationKindLabel(kind: string): string {
  return LOCATION_LABELS[LOCATION_KINDS.indexOf(kind)] ?? '未知';
}

export function formatInventoryQuantity(value: number): string {
  if (!Number.isFinite(value)) {
    return '0';
  }
  return Number.isInteger(value) ? String(value) : String(Math.round(value * 100) / 100);
}

export function inventoryQuantityText(item: InventoryItem): string {
  return formatInventoryQuantity(item.quantity) + item.unit;
}

export function parseInventoryNameQuantity(raw: string): InventoryNameQuantity {
  const trimmed = raw.trim();
  const match = /^(.*?)\s*[×xX*＊]\s*(\d+(?:\.\d+)?)$/.exec(trimmed);
  if (match !== null) {
    const name = match[1].trim();
    const quantity = Math.round(Number(match[2]) * 100) / 100;
    if (name !== '' && quantity > 0 && quantity <= MAX_QUANTITY) {
      return { name: name, quantity: quantity };
    }
  }
  return { name: trimmed, quantity: null };
}

function utcYmdTime(ymd: string): number {
  const year = Number(ymd.slice(0, 4));
  const month = Number(ymd.slice(5, 7)) - 1;
  const day = Number(ymd.slice(8, 10));
  // Date.UTC 会将 0 到 99 年解释为 1900 到 1999 年，平移一个公历周期保留原年。
  return year < 100 ? Date.UTC(year + 400, month, day) - DAYS_PER_400_YEARS * MS_PER_DAY :
    Date.UTC(year, month, day);
}

export function daysBetweenYmd(from: string, to: string): number {
  return Math.round((utcYmdTime(to) - utcYmdTime(from)) / MS_PER_DAY);
}

export function todayYmd(refDate: Date = now()): string {
  return formatDate(refDate);
}

export function relativeDaysText(days: number): string {
  switch (days) {
    case 0: return '今天';
    case 1: return '明天';
    case -1: return '昨天';
    default: return days > 0 ? `${days} 天后` : `${-days} 天前`;
  }
}

export function inventoryMemberName(member: InventoryMember): string {
  return member.nickname.trim() || member.username;
}

function nextCodePointIndex(text: string, index: number): number {
  const codePoint = text.codePointAt(index) ?? 0;
  return index + (codePoint > 0xffff ? 2 : 1);
}

export function unicodeLength(text: string): number {
  let length = 0;
  for (let index = 0; index < text.length; index = nextCodePointIndex(text, index)) {
    length++;
  }
  return length;
}

export function unicodePrefix(text: string, maxCodePoints: number): string {
  let end = 0;
  for (let count = 0; count < maxCodePoints && end < text.length; count++) {
    end = nextCodePointIndex(text, end);
  }
  return text.slice(0, end);
}

export function inventoryAvatarText(name: string): string {
  return unicodePrefix(name.trim(), 1) || '?';
}

export function inventoryAvatarColor(seed: string): string {
  let hash = 0;
  for (let index = 0; index < seed.length; index = nextCodePointIndex(seed, index)) {
    // 与桌面端一致，每个码点仅使用其首个 UTF-16 单元参与哈希。
    hash = (hash * 31 + seed.charCodeAt(index)) >>> 0;
  }
  return AVATAR_COLORS[hash % AVATAR_COLORS.length];
}

export function inventoryChildrenMap(locations: InventoryLocation[]): Map<string | null, InventoryLocation[]> {
  const ids = new Set<string>(locations.map<string>((location: InventoryLocation): string => location.id));
  const children = new Map<string | null, InventoryLocation[]>();
  for (const location of locations) {
    const parent = location.parentId && ids.has(location.parentId) ? location.parentId : null;
    const list: InventoryLocation[] = children.get(parent) ?? [];
    list.push(location);
    children.set(parent, list);
  }
  children.forEach((list: InventoryLocation[]): void => {
    list.sort((a: InventoryLocation, b: InventoryLocation): number =>
      a.sortOrder - b.sortOrder || a.name.localeCompare(b.name, 'zh-CN'));
  });
  return children;
}

function buildLocationBranch(children: Map<string | null, InventoryLocation[]>, parent: string | null,
  depth: number, seen: Set<string>): InventoryLocationTreeNode[] {
  const nodes: InventoryLocationTreeNode[] = [];
  for (const location of children.get(parent) ?? []) {
    if (!seen.has(location.id)) {
      seen.add(location.id);
      nodes.push({ location: location, depth: depth, children: buildLocationBranch(children, location.id, depth + 1, seen) });
    }
  }
  return nodes;
}

export function buildInventoryLocationTree(locations: InventoryLocation[]): InventoryLocationTreeNode[] {
  return buildLocationBranch(inventoryChildrenMap(locations), null, 1, new Set<string>());
}

export function flattenInventoryLocationTree(nodes: InventoryLocationTreeNode[],
  expanded: Set<string>): InventoryLocationTreeNode[] {
  const rows: InventoryLocationTreeNode[] = [];
  for (const node of nodes) {
    rows.push(node);
    if (expanded.has(node.location.id)) {
      rows.push(...flattenInventoryLocationTree(node.children, expanded));
    }
  }
  return rows;
}

export function inventoryAncestry(byId: Map<string, InventoryLocation>, id?: string | null): InventoryLocation[] {
  const chain: InventoryLocation[] = [];
  const seen = new Set<string>();
  let current = id ? byId.get(id) : undefined;
  while (current !== undefined && !seen.has(current.id) && chain.length <= INVENTORY_MAX_LOCATION_DEPTH * 2) {
    chain.unshift(current);
    seen.add(current.id);
    current = current.parentId ? byId.get(current.parentId) : undefined;
  }
  return chain;
}

export function inventoryLocationPath(byId: Map<string, InventoryLocation>, id?: string | null): string {
  return inventoryAncestry(byId, id).map<string>((location: InventoryLocation): string => location.name)
    .join(' › ') || '未放置';
}

export function inventoryLocationDepth(byId: Map<string, InventoryLocation>, id: string): number {
  return inventoryAncestry(byId, id).length;
}

export function inventoryDescendantIds(children: Map<string | null, InventoryLocation[]>, id: string): string[] {
  const descendants: string[] = [];
  const seen = new Set<string>([id]);
  const stack: string[] = [id];
  while (stack.length > 0) {
    const parent = stack.pop();
    if (parent === undefined) {
      break;
    }
    for (const child of children.get(parent) ?? []) {
      if (!seen.has(child.id)) {
        seen.add(child.id);
        descendants.push(child.id);
        stack.push(child.id);
      }
    }
  }
  return descendants;
}

function branchHeight(children: Map<string | null, InventoryLocation[]>, id: string, seen: Set<string>): number {
  if (seen.has(id)) {
    return Infinity;
  }
  seen.add(id);
  let height = 1;
  for (const child of children.get(id) ?? []) {
    height = Math.max(height, 1 + branchHeight(children, child.id, seen));
  }
  seen.delete(id);
  return height;
}

export function inventorySubtreeHeight(children: Map<string | null, InventoryLocation[]>, id: string): number {
  return branchHeight(children, id, new Set<string>());
}

export function canMoveInventoryLocation(byId: Map<string, InventoryLocation>,
  children: Map<string | null, InventoryLocation[]>, id: string, target: string | null): boolean {
  if (target !== null && (!byId.has(target) || target === id || inventoryDescendantIds(children, id).includes(target))) {
    return false;
  }
  const depth = target === null ? 0 : inventoryLocationDepth(byId, target);
  return depth + inventorySubtreeHeight(children, id) <= INVENTORY_MAX_LOCATION_DEPTH;
}

export function computeInventoryLocationCounts(locations: InventoryLocation[], items: InventoryItem[]): InventoryLocationCounts {
  const byId = new Map<string, InventoryLocation>();
  for (const location of locations) {
    byId.set(location.id, location);
  }
  const direct = new Map<string, number>();
  const total = new Map<string, number>();
  let unplaced = 0;
  for (const item of items) {
    const locationId = item.locationId;
    if (locationId === null || !byId.has(locationId)) {
      unplaced++;
      continue;
    }
    direct.set(locationId, (direct.get(locationId) ?? 0) + 1);
    for (const location of inventoryAncestry(byId, locationId)) {
      total.set(location.id, (total.get(location.id) ?? 0) + 1);
    }
  }
  return { direct: direct, total: total, unplaced: unplaced };
}

export function filterInventoryItems(items: InventoryItem[], filter: InventoryItemFilter,
  ctx: InventorySearchContext): InventoryItem[] {
  const locationId = filter.locationId;
  const scope = new Set<string>();
  if (locationId && locationId !== INVENTORY_UNPLACED) {
    scope.add(locationId);
    if (filter.includeChildren) {
      for (const id of inventoryDescendantIds(ctx.children, locationId)) {
        scope.add(id);
      }
    }
  }
  const owner = filter.owner ?? 'all';
  return items.filter((item: InventoryItem): boolean => {
    if (!filter.showInactive && INVENTORY_INACTIVE_STATUSES.includes(item.status)) {
      return false;
    }
    if (locationId === INVENTORY_UNPLACED && item.locationId && ctx.byId.has(item.locationId)) {
      return false;
    }
    if (scope.size > 0 && (item.locationId === null || !scope.has(item.locationId))) {
      return false;
    }
    if (filter.categoryId && item.categoryId !== filter.categoryId) {
      return false;
    }
    if (owner === 'public') {
      return !item.ownerUserId;
    }
    return owner === 'all' || item.ownerUserId === (owner === 'mine' ? ctx.userId : owner);
  });
}

export function inventorySearchTerms(query: string): string[] {
  const normalized = query.trim().toLowerCase();
  return normalized === '' ? [] : normalized.split(/\s+/);
}

export function searchInventoryItems(items: InventoryItem[], query: string, ctx: InventorySearchContext): InventoryItem[] {
  const terms = inventorySearchTerms(query);
  if (terms.length === 0) {
    return [];
  }
  return items.filter((item: InventoryItem): boolean => {
    const category = ctx.categories.get(item.categoryId ?? '')?.name ?? '';
    const path = inventoryLocationPath(ctx.byId, item.locationId);
    const haystack = [item.name, category, item.note, item.lentTo ?? '', path].concat(item.tags).join('\n').toLowerCase();
    return terms.every((term: string): boolean => term.startsWith('#') && term.length > 1 ?
      item.tags.some((tag: string): boolean => tag.toLowerCase().startsWith(term.slice(1))) : haystack.includes(term));
  });
}

export function highlightInventoryMatch(text: string, query: string): InventoryHighlightParts {
  const lower = text.toLowerCase();
  for (const term of inventorySearchTerms(query)) {
    if (term.startsWith('#')) {
      continue;
    }
    const index = lower.indexOf(term);
    if (index >= 0) {
      const end = index + term.length;
      return { before: text.slice(0, index), match: text.slice(index, end), after: text.slice(end) };
    }
  }
  return { before: text, match: '', after: '' };
}

export const INVENTORY_SORT_LABELS: Record<InventorySortKey, string> = {
  'updated': '最近更新', 'created': '最近添加', 'name': '名称', 'expire': '到期日', 'quantity': '数量'
};

export function sortInventoryItems(items: InventoryItem[], key: InventorySortKey): InventoryItem[] {
  const sorted = items.slice();
  switch (key) {
    case 'name':
      return sorted.sort((a: InventoryItem, b: InventoryItem): number => a.name.localeCompare(b.name, 'zh-CN'));
    case 'created':
      return sorted.sort((a: InventoryItem, b: InventoryItem): number => b.createdAt.localeCompare(a.createdAt));
    case 'expire':
      return sorted.sort((a: InventoryItem, b: InventoryItem): number =>
        (a.expireDate ?? '9999').localeCompare(b.expireDate ?? '9999') || a.name.localeCompare(b.name, 'zh-CN'));
    case 'quantity':
      return sorted.sort((a: InventoryItem, b: InventoryItem): number => a.quantity - b.quantity);
    default:
      return sorted.sort((a: InventoryItem, b: InventoryItem): number => b.updatedAt.localeCompare(a.updatedAt));
  }
}

export function isInventoryLowStock(item: InventoryItem): boolean {
  const min = item.minQuantity;
  return min !== null && min !== undefined && item.quantity <= min;
}

function compareReminderDays(a: InventoryReminderEntry, b: InventoryReminderEntry): number {
  return (a.days ?? 99999) - (b.days ?? 99999);
}

export function buildInventoryReminderGroups(items: InventoryItem[], today: string = todayYmd(),
  soonDays: number = INVENTORY_SOON_DAYS): InventoryReminderGroups {
  const groups: InventoryReminderGroups = { expired: [], soon: [], warranty: [], lowStock: [], lent: [] };
  for (const item of items) {
    if (INVENTORY_INACTIVE_STATUSES.includes(item.status)) {
      continue;
    }
    if (item.expireDate) {
      const days = daysBetweenYmd(today, item.expireDate);
      const entry: InventoryReminderEntry = { item: item, kind: 'expire', date: item.expireDate, days: days };
      if (days < 0) {
        groups.expired.push(entry);
      } else if (days <= soonDays) {
        groups.soon.push(entry);
      }
    }
    if (item.warrantyUntil) {
      const days = daysBetweenYmd(today, item.warrantyUntil);
      if (days >= 0 && days <= soonDays) {
        groups.warranty.push({ item: item, kind: 'warranty', date: item.warrantyUntil, days: days });
      }
    }
    if (isInventoryLowStock(item)) {
      groups.lowStock.push({ item: item, kind: 'lowstock', date: null, days: null });
    }
    if (item.status === 'lent') {
      groups.lent.push({ item: item, kind: 'lent', date: item.lentDue,
        days: item.lentDue ? daysBetweenYmd(today, item.lentDue) : null });
    }
  }
  groups.expired.sort(compareReminderDays);
  groups.soon.sort(compareReminderDays);
  groups.warranty.sort(compareReminderDays);
  groups.lent.sort(compareReminderDays);
  groups.lowStock.sort((a: InventoryReminderEntry, b: InventoryReminderEntry): number =>
    a.item.name.localeCompare(b.item.name, 'zh-CN'));
  return groups;
}

export function countInventoryReminders(groups: InventoryReminderGroups): number {
  return groups.expired.length + groups.soon.length + groups.warranty.length + groups.lowStock.length + groups.lent.length;
}

export function inventoryReminderState(entry: InventoryReminderEntry): string {
  const days = entry.days;
  if (entry.kind === 'lowstock') {
    return `剩 ${inventoryQuantityText(entry.item)}`;
  }
  if (days === null) {
    return entry.kind === 'lent' ? '未约定归还' : '';
  }
  if (entry.kind === 'expire') {
    return days < 0 ? `过期 ${-days} 天` : days === 0 ? '今天到期' : `${days} 天后到期`;
  }
  if (entry.kind === 'warranty') {
    return days === 0 ? '保修今天到期' : `保修 ${days} 天后到期`;
  }
  return days < 0 ? `超期 ${-days} 天` : days === 0 ? '今天应还' : `${days} 天后应还`;
}

export function inventoryTodoTitle(entry: InventoryReminderEntry): string {
  const name = entry.item.name;
  switch (entry.kind) {
    case 'expire':
      return (entry.days ?? 0) < 0 ? `[收纳] ${name} 已过期` : `[收纳] ${name} 到期（${entry.date}）`;
    case 'warranty':
      return `[收纳] ${name} 保修到期（${entry.date}）`;
    case 'lent':
      return `[收纳] 找 ${entry.item.lentTo ?? '对方'} 要回 ${name}`;
    case 'lowstock':
      return `[收纳] 补货：${name}`;
    default:
      return `[收纳] ${name}`;
  }
}

export function buildInventoryShoppingList(items: InventoryItem[], today: string = todayYmd()): InventoryShoppingList {
  return {
    title: `[收纳] 购物清单（${today.slice(5).replace('-', '/')}）`,
    content: items.map<string>((item: InventoryItem): string =>
      `- [ ] ${item.name}${item.unit ? `（${item.unit}）` : ''}`).join('\n')
  };
}

export function inventoryTodoKey(entry: InventoryReminderEntry): string {
  return `${entry.item.id}:${entry.kind}:${entry.date ?? ''}`;
}

export function inventoryTodoId(itemId: string, kind: string, date: string): string {
  const bytes = sha256Utf8Bytes(`task-reminder/inventory-todo/v1\n${itemId}\n${kind}\n${date}\n`);
  bytes[6] = (bytes[6] & 0x0f) | 0x80;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  let hex = '';
  for (let i = 0; i < 16; i++) {
    hex += bytes[i].toString(16).padStart(2, '0');
  }
  return [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join('-');
}

export function inventoryTodoDue(dateYmd: string | null, refDate: Date = now()): string {
  if (dateYmd !== null && isValidYmdDate(dateYmd)) {
    const due = new Date(refDate.getTime());
    due.setFullYear(Number(dateYmd.slice(0, 4)), Number(dateYmd.slice(5, 7)) - 1, Number(dateYmd.slice(8, 10)));
    due.setHours(17, 30, 0, 0);
    if (due.getTime() > refDate.getTime()) {
      return formatDateTime(due);
    }
  }
  return formatDateTime(recurringTodoDue(refDate));
}

/** 水位保留尚未被连续游标覆盖的墓碑，防止乱序响应恢复已删除的行。 */
export function mergeInventoryRows<T extends InventorySeqRow>(table: Map<string, T>, rows: T[] | undefined,
  deletedSeq: Map<string, number> = new Map<string, number>()): void {
  for (const row of rows ?? []) {
    const previous = Math.max(table.get(row.id)?.seq ?? -1, deletedSeq.get(row.id) ?? -1);
    if (row.seq < previous || (row.seq === previous && deletedSeq.has(row.id))) {
      continue;
    }
    if (row.deletedAt) {
      table.delete(row.id);
      deletedSeq.set(row.id, row.seq);
    } else {
      table.set(row.id, row);
      deletedSeq.delete(row.id);
    }
  }
}

const CSV_HEADERS: string[] = [
  '名称', '位置', '数量', '单位', '分类', '标签', '归属', '状态', '购买日期', '价格', '到期日', '保修截止',
  '借给', '应还日期', '低库存提醒', '备注', '照片数', '更新时间'
];

function inventoryCsvCell(value: string): string {
  return /[",\n\r]/.test(value) ? '"' + value.replace(/"/g, '""') + '"' : value;
}

export function buildInventoryCsv(items: InventoryItem[], byId: Map<string, InventoryLocation>,
  categories: Map<string, InventoryCategory>, ownerName: (id: string | null) => string): string {
  const rows: string[] = [CSV_HEADERS.join(',')];
  for (const item of items) {
    const cells: string[] = [
      item.name, inventoryLocationPath(byId, item.locationId), formatInventoryQuantity(item.quantity), item.unit,
      categories.get(item.categoryId ?? '')?.name ?? '', item.tags.join('、'), ownerName(item.ownerUserId),
      inventoryStatusLabel(item.status), item.purchaseDate ?? '', item.price?.toFixed(2) ?? '',
      item.expireDate ?? '', item.warrantyUntil ?? '', item.lentTo ?? '', item.lentDue ?? '',
      item.minQuantity === null ? '' : formatInventoryQuantity(item.minQuantity), item.note,
      String(item.photos.length), item.updatedAt.slice(0, 10)
    ];
    rows.push(cells.map<string>(inventoryCsvCell).join(','));
  }
  return '\uFEFF' + rows.join('\r\n');
}

export const INVENTORY_PHOTO_MAX_EDGE = 1280;
export const INVENTORY_PHOTO_FALLBACK_EDGE = 1024;
export const INVENTORY_PHOTO_THUMB_EDGE = 240;
export const INVENTORY_PHOTO_TARGET_BYTES = 200 * 1024;

export function fitInventoryPhotoWithin(width: number, height: number, maxEdge: number): InventoryPhotoDimensions {
  const longest = Math.max(width, height);
  const scale = longest <= maxEdge || longest <= 0 ? 1 : maxEdge / longest;
  return { width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale)) };
}

export function inventoryPhotoEncodePlan(): InventoryPhotoEncodeStep[] {
  return [
    { edge: INVENTORY_PHOTO_MAX_EDGE, quality: 0.72 },
    { edge: INVENTORY_PHOTO_MAX_EDGE, quality: 0.62 },
    { edge: INVENTORY_PHOTO_MAX_EDGE, quality: 0.52 },
    { edge: INVENTORY_PHOTO_FALLBACK_EDGE, quality: 0.62 },
    { edge: INVENTORY_PHOTO_FALLBACK_EDGE, quality: 0.52 }
  ];
}

export function formatInventoryBytes(bytes: number): string {
  if (bytes < 1024) {
    return `${bytes} B`;
  }
  return bytes < 1024 * 1024 ? `${Math.round(bytes / 102.4) / 10} KB` :
    `${Math.round(bytes / 104857.6) / 10} MB`;
}

function normalizeInventoryName(value: string, max: number, label: string): string {
  const cleaned = value.replace(/[\u0000-\u001f\u007f-\u009f]/g, '').trim();
  if (cleaned === '') {
    throw new Error(`${label}不能为空`);
  }
  if (unicodeLength(cleaned) > max) {
    throw new Error(`${label}不能超过 ${max} 个字`);
  }
  return cleaned;
}

export function validateInventorySpaceName(value: string): string {
  return normalizeInventoryName(value, 20, '家庭名称');
}

export function validateInventoryLocationName(value: string): string {
  return normalizeInventoryName(value, 30, '位置名称');
}

export function validateInventoryCategoryName(value: string): string {
  return normalizeInventoryName(value, 10, '分类名称');
}

export function validateInventoryItemName(value: string): string {
  return normalizeInventoryName(value, 40, '物品名称');
}

export function normalizeInventoryQuantity(value: number): number {
  if (!Number.isFinite(value) || value < 0 || value > MAX_QUANTITY) {
    throw new Error('数量需在 0 到 1000000 之间');
  }
  return Math.round(value * 100) / 100;
}

export function normalizeInventoryPrice(value: number): number {
  if (!Number.isFinite(value) || value < 0 || value > MAX_PRICE) {
    throw new Error('价格无效');
  }
  return Math.round(value * 100) / 100;
}

export function isValidYmdDate(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) {
    return false;
  }
  const date = new Date(utcYmdTime(value));
  return date.toISOString().slice(0, 10) === value;
}
