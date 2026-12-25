// “今日”页需要关注与工作台角标引擎（v3.2.26 + v3.2.27），纯函数，便于本地单元测试。

import {
  addYmdDays,
  daysBetweenYmd as familyDaysBetween,
  familyWhenText,
  formatYmd
} from './familyRules';
import {
  buildInventoryReminderGroups,
  daysBetweenYmd,
  INVENTORY_INACTIVE_STATUSES,
  inventoryLocationPath,
  inventoryReminderState,
  inventoryTodoTitle
} from './inventoryLogic';
import { pendingPurchaseItemIds, purchaseNeedByHint } from './inventoryPurchaseLogic';
import { readingMinutesBetween, readingPaceText, readingPlanProgress } from './readingLogic';
import { parseUtcIso } from './time';
import { FamilyBoardData, FamilyEntry, FamilyTodoRow } from '../models/familyModels';
import {
  InventoryInvite,
  InventoryItem,
  InventoryLocation,
  InventoryPurchase,
  InventoryReminderEntry,
  InventorySnapshot,
  InventorySpace
} from '../models/inventoryModels';
import {
  ReaderSnapshot,
  ReadingBook,
  ReadingInvite,
  ReadingLog,
  ReadingPlan,
  ReadingReader
} from '../models/readingModels';

/** “今日”页物品提前关注天数（应用内提醒页为 30 天）。 */
export const ATTENTION_INVENTORY_DAYS: number = 7;
/** 家庭日历“别人安排给你”的提示保留天数。 */
export const ATTENTION_FAMILY_ASSIGNED_DAYS: number = 7;
/** 未展开时默认最多展示条数。 */
export const ATTENTION_DEFAULT_LIMIT: number = 5;

export const ATTENTION_RANK_INVITE: number = 0;
export const ATTENTION_RANK_OVERDUE: number = 1;
export const ATTENTION_RANK_ASSIGNED: number = 1.5;
export const ATTENTION_RANK_TODAY: number = 2;
export const ATTENTION_RANK_SOON: number = 3;
export const ATTENTION_RANK_STOCK: number = 4;
export const ATTENTION_RANK_READING: number = 5;

export type AttentionTone = 'danger' | 'warning' | 'info';
export type AttentionTodoState = 'none' | 'active' | 'done';

/** 打开工作台应用后要到达的目标位置（v3.2.26 + v3.2.27）。 */
export interface WorkbenchTarget {
  app: string;
  spaceId?: string;
  view?: 'reminders' | 'purchases' | 'browse';
  itemId?: string;
  readerId?: string;
  tab?: 'overview' | 'plans';
  page?: 'calendar' | 'todos';
  date?: string;
  entryId?: string;
  occurrence?: string;
  add?: boolean;
}

export interface AttentionTodo {
  itemId: string;
  kind: 'expire' | 'warranty' | 'lent' | 'lowstock' | 'shopping';
  date: string;
  title: string;
  content: string;
}

export interface AttentionItem {
  key: string;
  app: string;
  title: string;
  note: string;
  status: string;
  tone: AttentionTone;
  rank: number;
  date: string | null;
  todo: AttentionTodo | null;
  target: WorkbenchTarget | null;
  dismissOnOpen: boolean;
}

export interface AttentionSpaceData {
  space: InventorySpace;
  seq: number;
  items: InventoryItem[];
  purchases: InventoryPurchase[];
  locations: InventoryLocation[];
}

export interface AttentionReaderData {
  reader: ReadingReader;
  plans: ReadingPlan[];
  books: ReadingBook[];
  logs: ReadingLog[];
}

// ---------- 物品管理数据裁剪与条目生成 ----------

function isRelevantInventoryItem(item: InventoryItem): boolean {
  if (item.deletedAt !== null || INVENTORY_INACTIVE_STATUSES.includes(item.status)) {
    return false;
  }
  return item.expireDate !== null || item.warrantyUntil !== null ||
    item.minQuantity !== null || item.status === 'lent';
}

function isRelevantPurchase(purchase: InventoryPurchase): boolean {
  return purchase.deletedAt === null && purchase.status === 'pending';
}

function mergeById<T>(rows: ReadonlyArray<T>, changed: ReadonlyArray<T> | undefined,
  getId: (item: T) => string, keep: (item: T) => boolean): T[] {
  if (changed === undefined || changed.length === 0) {
    return rows.slice();
  }
  const changedIds = new Set<string>();
  for (const item of changed) {
    changedIds.add(getId(item));
  }
  const out: T[] = [];
  for (const row of rows) {
    if (!changedIds.has(getId(row))) {
      out.push(row);
    }
  }
  for (const item of changed) {
    if (keep(item)) {
      out.push(item);
    }
  }
  return out;
}

export function extractAttentionSpace(snapshot: InventorySnapshot): AttentionSpaceData {
  return {
    space: snapshot.space,
    seq: snapshot.seq,
    items: snapshot.items.filter(isRelevantInventoryItem),
    purchases: (snapshot.purchases ?? []).filter(isRelevantPurchase),
    locations: snapshot.locations.filter((loc: InventoryLocation): boolean => loc.deletedAt === null)
  };
}

export function mergeAttentionSpace(data: AttentionSpaceData, changes: InventorySnapshot): AttentionSpaceData {
  return {
    space: changes.space,
    seq: Math.max(data.seq, changes.seq),
    items: mergeById<InventoryItem>(data.items, changes.items, (i: InventoryItem): string => i.id, isRelevantInventoryItem),
    purchases: mergeById<InventoryPurchase>(data.purchases, changes.purchases, (p: InventoryPurchase): string => p.id, isRelevantPurchase),
    locations: mergeById<InventoryLocation>(data.locations, changes.locations, (l: InventoryLocation): string => l.id,
      (l: InventoryLocation): boolean => l.deletedAt === null)
  };
}

function isOwnedByMeOrPublic(ownerUserId: string | null | undefined, userId: string): boolean {
  return ownerUserId === null || ownerUserId === undefined || ownerUserId.length === 0 || ownerUserId === userId;
}

function buildSpaceAttentionItems(data: AttentionSpaceData, userId: string, today: string): AttentionItem[] {
  const space = data.space;
  const note = space.kind === 'family' ? space.name : '';
  const locById = new Map<string, InventoryLocation>();
  for (const loc of data.locations) {
    locById.set(loc.id, loc);
  }
  const myItems = data.items.filter((item: InventoryItem): boolean => isOwnedByMeOrPublic(item.ownerUserId, userId));
  const groups = buildInventoryReminderGroups(myItems, today, ATTENTION_INVENTORY_DAYS);
  const buying = pendingPurchaseItemIds(data.purchases);

  const result: AttentionItem[] = [];
  const datedEntries: InventoryReminderEntry[] = [];
  for (const e of groups.expired) {
    datedEntries.push(e);
  }
  for (const e of groups.soon) {
    datedEntries.push(e);
  }
  for (const e of groups.warranty) {
    datedEntries.push(e);
  }
  for (const e of groups.lent) {
    if (e.days !== null && e.days <= 0) {
      datedEntries.push(e);
    }
  }

  for (const entry of datedEntries) {
    const days = entry.days ?? 0;
    const date = entry.date ?? today;
    const title = entry.kind === 'lent' && entry.item.lentTo !== null && entry.item.lentTo.length > 0 ?
      `${entry.item.name}（借给 ${entry.item.lentTo}）` : entry.item.name;
    const target: WorkbenchTarget = {
      app: 'inventory',
      spaceId: space.id,
      view: 'reminders',
      itemId: entry.item.id
    };
    const todo: AttentionTodo = {
      itemId: entry.item.id,
      kind: entry.kind as 'expire' | 'warranty' | 'lent',
      date: date,
      title: inventoryTodoTitle(entry),
      content: `位置：${inventoryLocationPath(locById, entry.item.locationId)}`
    };
    result.push({
      key: `inventory:${entry.kind}:${entry.item.id}`,
      app: 'inventory',
      title: title,
      note: note,
      status: inventoryReminderState(entry),
      tone: days < 0 ? 'danger' : 'warning',
      rank: days < 0 ? ATTENTION_RANK_OVERDUE : (days === 0 ? ATTENTION_RANK_TODAY : ATTENTION_RANK_SOON),
      date: date,
      todo: todo,
      target: target,
      dismissOnOpen: false
    });
  }

  for (const entry of groups.lowStock) {
    if (buying.has(entry.item.id)) {
      continue;
    }
    result.push({
      key: `inventory:lowstock:${entry.item.id}`,
      app: 'inventory',
      title: entry.item.name,
      note: note,
      status: `库存不足 · ${inventoryReminderState(entry)}`,
      tone: 'warning',
      rank: ATTENTION_RANK_STOCK,
      date: null,
      todo: null,
      target: { app: 'inventory', spaceId: space.id, view: 'reminders', itemId: entry.item.id },
      dismissOnOpen: false
    });
  }

  const duePurchases = data.purchases
    .filter((p: InventoryPurchase): boolean =>
      p.needBy !== null && p.needBy.length > 0 && p.needBy <= today && isOwnedByMeOrPublic(p.assigneeUserId, userId))
    .sort((a: InventoryPurchase, b: InventoryPurchase): number => (a.needBy ?? '').localeCompare(b.needBy ?? ''));
  if (duePurchases.length > 0) {
    const earliest = duePurchases[0].needBy ?? today;
    const latest = duePurchases[duePurchases.length - 1].needBy ?? today;
    const overdue = daysBetweenYmd(today, earliest) < 0;
    const names = duePurchases.slice(0, 3).map<string>((p: InventoryPurchase): string => p.name).join('、');
    const title = duePurchases.length === 1 ? `该买 ${duePurchases[0].name} 了` :
      `${duePurchases.length} 件东西该买了：${names}${duePurchases.length > 3 ? '…' : ''}`;
    const hint = purchaseNeedByHint(earliest, today);
    result.push({
      key: `inventory:purchase:${space.id}`,
      app: 'inventory',
      title: title,
      note: note,
      status: hint !== null ? hint.text : '今天需买',
      tone: overdue ? 'danger' : 'warning',
      rank: overdue ? ATTENTION_RANK_OVERDUE : ATTENTION_RANK_TODAY,
      date: latest,
      todo: null,
      target: { app: 'inventory', spaceId: space.id, view: 'purchases' },
      dismissOnOpen: false
    });
  }

  return result;
}

export function buildInventoryAttention(spaces: ReadonlyArray<AttentionSpaceData>,
  invites: ReadonlyArray<InventoryInvite>, userId: string, today: string): AttentionItem[] {
  const out: AttentionItem[] = [];
  for (const invite of invites) {
    out.push({
      key: `inventory:invite:${invite.id}`,
      app: 'inventory',
      title: `${invite.inviterName} 邀请你加入家庭“${invite.spaceName}”`,
      note: '',
      status: '待处理',
      tone: 'info',
      rank: ATTENTION_RANK_INVITE,
      date: null,
      todo: null,
      target: { app: 'inventory' },
      dismissOnOpen: false
    });
  }
  for (const data of spaces) {
    for (const item of buildSpaceAttentionItems(data, userId, today)) {
      out.push(item);
    }
  }
  return out;
}

// ---------- 阅读成长数据裁剪与条目生成 ----------

export function extractAttentionReader(snapshot: ReaderSnapshot, today: string): AttentionReaderData {
  const plans = snapshot.plans.filter((p: ReadingPlan): boolean => p.endDate >= today);
  const bookIds = new Set<string>();
  let from = today;
  for (const plan of plans) {
    if (plan.startDate < from) {
      from = plan.startDate;
    }
    for (const item of plan.books) {
      bookIds.add(item.bookId);
    }
  }
  return {
    reader: snapshot.reader,
    plans: plans,
    books: snapshot.books.filter((b: ReadingBook): boolean => bookIds.has(b.id)),
    logs: snapshot.logs.filter((l: ReadingLog): boolean => l.readOn >= from)
  };
}

interface ReadingAttentionCandidate {
  plan: ReadingPlan;
  behind: boolean;
  shortToday: boolean;
  dailyMinutes: number;
  pace: string;
}

function buildReaderAttentionItem(data: AttentionReaderData, userId: string, today: string): AttentionItem | null {
  const todayMinutes = readingMinutesBetween(data.logs, today, today);
  const candidates: ReadingAttentionCandidate[] = [];
  for (const plan of data.plans) {
    if (plan.startDate > today || plan.endDate < today) {
      continue;
    }
    const progress = readingPlanProgress(plan, data.logs, data.books, today);
    const behind = progress.behindDays > 0 || progress.behindBooks > 0;
    const daily = plan.dailyMinutes !== null && plan.dailyMinutes > 0 && plan.weeklyDays === null ?
      plan.dailyMinutes : 0;
    const shortToday = daily > todayMinutes;
    if (behind || shortToday) {
      candidates.push({
        plan: plan,
        behind: behind,
        shortToday: shortToday,
        dailyMinutes: daily,
        pace: behind ? readingPaceText(progress) : ''
      });
    }
  }
  if (candidates.length === 0) {
    return null;
  }
  candidates.sort((a: ReadingAttentionCandidate, b: ReadingAttentionCandidate): number =>
    (b.behind ? 1 : 0) - (a.behind ? 1 : 0) || a.plan.endDate.localeCompare(b.plan.endDate));
  const first = candidates[0];
  const reader = data.reader;
  const name = reader.selfUserId !== null && reader.selfUserId === userId ? '我' : reader.name;
  const statusParts: string[] = [];
  if (first.shortToday) {
    statusParts.push(`今日 ${todayMinutes} / ${first.dailyMinutes} 分钟`);
  }
  if (first.pace.length > 0) {
    statusParts.push(first.pace);
  }
  return {
    key: `reading:plan:${reader.id}`,
    app: 'reading',
    title: `${name} · ${first.plan.title}`,
    note: '',
    status: statusParts.join(' · '),
    tone: first.behind ? 'warning' : 'info',
    rank: ATTENTION_RANK_READING,
    date: today,
    todo: null,
    target: { app: 'reading', readerId: reader.id, tab: 'overview' },
    dismissOnOpen: false
  };
}

export function buildReadingAttention(readers: ReadonlyArray<AttentionReaderData>,
  invites: ReadonlyArray<ReadingInvite>, userId: string, today: string): AttentionItem[] {
  const out: AttentionItem[] = [];
  for (const invite of invites) {
    out.push({
      key: `reading:invite:${invite.id}`,
      app: 'reading',
      title: invite.kind === 'plan_for'
        ? `${invite.fromName} 想为你制定读书计划`
        : `${invite.fromName} 邀请你一起管理“${invite.readerName}”的阅读`,
      note: '',
      status: '待处理',
      tone: 'info',
      rank: ATTENTION_RANK_INVITE,
      date: null,
      todo: null,
      target: { app: 'reading' },
      dismissOnOpen: false
    });
  }
  for (const data of readers) {
    const item = buildReaderAttentionItem(data, userId, today);
    if (item !== null) {
      out.push(item);
    }
  }
  return out;
}

// ---------- 家庭日历条目生成（v3.2.27） ----------

function isFamilyEntryCurrent(entry: FamilyEntry, row: FamilyTodoRow | undefined, today: string): boolean {
  if (entry.kind === 'todo') {
    return row !== undefined;
  }
  if (entry.rule !== null) {
    return entry.rule.until === null || entry.rule.until.length === 0 || entry.rule.until >= today;
  }
  const end = entry.endDate ?? entry.startDate ?? '';
  return end >= today;
}

export function buildFamilyAttention(boards: ReadonlyArray<FamilyBoardData>,
  todos: ReadonlyArray<FamilyTodoRow>, today: string): AttentionItem[] {
  const out: AttentionItem[] = [];
  const cutoff = addYmdDays(today, -ATTENTION_FAMILY_ASSIGNED_DAYS);
  for (const board of boards) {
    const rowByEntry = new Map<string, FamilyTodoRow>();
    for (const row of todos) {
      if (row.spaceId === board.spaceId) {
        rowByEntry.set(row.entryId, row);
      }
    }
    for (const entry of board.entries) {
      if (entry.deletedAt !== null) {
        continue;
      }
      const row = rowByEntry.get(entry.id);
      if (row !== undefined && row.mine && row.date !== null && row.date < today) {
        out.push({
          key: `family:overdue:${entry.id}`,
          app: 'family',
          title: entry.title,
          note: board.spaceName,
          status: `逾期 ${familyDaysBetween(row.date, today)} 天`,
          tone: 'danger',
          rank: ATTENTION_RANK_OVERDUE,
          date: row.date,
          todo: null,
          target: {
            app: 'family',
            spaceId: board.spaceId,
            page: 'todos',
            entryId: entry.id,
            occurrence: row.occurrence
          },
          dismissOnOpen: false
        });
        continue;
      }
      const changedAt = entry.peopleChangedAt;
      const changedBy = entry.peopleChangedBy;
      if (changedAt === null || changedBy === null || changedBy === board.me ||
        !entry.people.includes(board.me) || !isFamilyEntryCurrent(entry, row, today)) {
        continue;
      }
      const dt = parseUtcIso(changedAt);
      if (dt === null) {
        continue;
      }
      const day = formatYmd(dt);
      if (day < cutoff) {
        continue;
      }
      const who = board.people.find((p): boolean => p.id === changedBy)?.name ?? '家人';
      const start = row !== undefined ? row.date : entry.startDate;
      const when = familyWhenText(entry.startTime, entry.endTime, start, entry.rule !== null ? null : entry.endDate, today);
      const note = when.length > 0 ? `${when} · ${board.spaceName}` : board.spaceName;
      out.push({
        key: `family:assigned:${entry.id}`,
        app: 'family',
        title: entry.title,
        note: note,
        status: `${who}安排给你`,
        tone: 'info',
        rank: ATTENTION_RANK_ASSIGNED,
        date: day,
        todo: null,
        target: {
          app: 'family',
          spaceId: board.spaceId,
          page: entry.kind === 'todo' ? 'todos' : 'calendar',
          date: start ?? undefined,
          entryId: entry.id,
          occurrence: row?.occurrence
        },
        dismissOnOpen: true
      });
    }
  }
  return out;
}

// ---------- 排序、忽略与角标 ----------

export function attentionTodoStateKey(todo: AttentionTodo): string {
  return `${todo.itemId}:${todo.kind}:${todo.date}`;
}

export function sortAttentionItems(items: ReadonlyArray<AttentionItem>): AttentionItem[] {
  return items.slice().sort((a: AttentionItem, b: AttentionItem): number =>
    a.rank - b.rank ||
    (a.date ?? '9999').localeCompare(b.date ?? '9999') ||
    a.title.localeCompare(b.title));
}

export function isAttentionIgnored(item: AttentionItem, ignored: Record<string, string>): boolean {
  const saved = ignored[item.key];
  return saved !== undefined && saved === (item.date ?? '');
}

export function ignoreAttentionItem(ignored: Record<string, string>, item: AttentionItem): Record<string, string> {
  const next: Record<string, string> = {};
  for (const key of Object.keys(ignored)) {
    next[key] = ignored[key];
  }
  next[item.key] = item.date ?? '';
  return next;
}

export function pruneIgnoredAttention(ignored: Record<string, string>, app: string,
  items: ReadonlyArray<AttentionItem>): Record<string, string> {
  const activeKeys = new Set<string>();
  for (const item of items) {
    activeKeys.add(item.key);
  }
  const prefix = app + ':';
  const next: Record<string, string> = {};
  for (const key of Object.keys(ignored)) {
    if (!key.startsWith(prefix) || activeKeys.has(key)) {
      next[key] = ignored[key];
    }
  }
  return next;
}

export function parseIgnoredAttention(raw: string): Record<string, string> {
  if (raw.length === 0) {
    return {};
  }
  try {
    const parsed = JSON.parse(raw) as Record<string, Object> | null;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return {};
    }
    const out: Record<string, string> = {};
    for (const key of Object.keys(parsed)) {
      const val = parsed[key];
      if (typeof val === 'string') {
        out[key] = val;
      }
    }
    return out;
  } catch {
    return {};
  }
}

export function visibleAttentionItems(items: ReadonlyArray<AttentionItem>,
  ignored: Record<string, string>,
  todoStates: Record<string, AttentionTodoState>,
  offApps: ReadonlyArray<string> = []): AttentionItem[] {
  const filtered: AttentionItem[] = [];
  for (const item of items) {
    if (offApps.includes(item.app)) {
      continue;
    }
    if (isAttentionIgnored(item, ignored)) {
      continue;
    }
    if (item.todo !== null) {
      const state = todoStates[attentionTodoStateKey(item.todo)];
      if (state !== 'none' && state !== 'done') {
        continue;
      }
    }
    filtered.push(item);
  }
  return sortAttentionItems(filtered);
}

export function computeAppBadgeCounts(items: ReadonlyArray<AttentionItem>): Record<string, number> {
  const counts: Record<string, number> = {};
  for (const item of items) {
    counts[item.app] = (counts[item.app] ?? 0) + 1;
  }
  return counts;
}
