// 家庭日历核心纯函数（v3.2.27）：重复规则展开、待办当前次、提醒对象与时刻、跨端记录 ID、展示文案与增量合并。
// 规则与主仓库 `crates/core/src/family_rules.rs` 和 `src-tauri/src/family/alerts.rs` 严格一致。

import {
  FAMILY_KIND_TODO,
  FAMILY_MAX_REMINDERS,
  FAMILY_MAX_REMIND_MINUTES,
  FAMILY_OCCURRENCE_ONCE,
  FAMILY_PERSON_COLORS
} from './constants';
import { lunarDayName, lunarMonthDays, lunarMonthName, solarToLunar } from './lunar';
import { sha256Utf8Bytes } from './recurringTodo';
import { addDays, addMinutes, formatDate, formatDateTime, formatTimeHM, parseBusinessDateTime, parseUtcIso } from './time';
import {
  FamilyBoardData,
  FamilyCompletion,
  FamilyEntry,
  FamilyEntryKind,
  FamilyMutation,
  FamilyOccurrenceRow,
  FamilyPerson,
  FamilyRule,
  FamilyTodoRow
} from '../models/familyModels';

/** 提醒记录 ID 的命名空间，与桌面端 `alerts.rs` 一致，不可修改。 */
export const FAMILY_RECORD_ID_NAMESPACE: string = 'task-reminder/family-reminder/v1';
export const FAMILY_MAX_RANGE_DAYS: number = 400;
const LOOKAHEAD_DAYS: number = 800;
const DAY_MINUTES: number = 24 * 60;
const FAMILY_LOOKBACK_DAYS: number = 7;

export const FAMILY_WEEKDAY_NAMES: ReadonlyArray<string> = ['一', '二', '三', '四', '五', '六', '日'];

export interface FamilyFreqOption {
  value: string;
  label: string;
}

export const FAMILY_FREQ_OPTIONS: ReadonlyArray<FamilyFreqOption> = [
  { value: '', label: '不重复' },
  { value: 'daily', label: '每天' },
  { value: 'weekly', label: '每周' },
  { value: 'monthly', label: '每月' },
  { value: 'yearly', label: '每年' },
  { value: 'lunarYearly', label: '每年（农历）' }
];

export interface FamilyOccurrenceSpan {
  key: string;
  start: string;
  end: string;
}

export interface FamilyReminderPoint {
  occurrence: FamilyOccurrenceSpan;
  at: Date;
  atText: string;
}

export interface FamilyTodoState {
  key: string;
  date: string | null;
}

export interface FamilyDueAlert {
  recordId: string;
  spaceId: string;
  spaceName: string;
  entryId: string;
  kind: string;
  title: string;
  location: string;
  occurrence: string;
  at: Date;
  atText: string;
}

export interface FamilyDayBucketItem {
  key: string;
  row: FamilyOccurrenceRow;
  entry: FamilyEntry;
  dayIndex: number;
  allDay: boolean;
  time: string;
}

// ---------- 日期与时间工具 ----------

function pad2(n: number): string {
  return n < 10 ? '0' + n.toString() : n.toString();
}

export function parseYmd(value: string | null | undefined): Date | null {
  if (value === null || value === undefined) {
    return null;
  }
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value.trim());
  if (match === null) {
    return null;
  }
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const d = new Date(year, month - 1, day, 0, 0, 0, 0);
  if (d.getFullYear() !== year || d.getMonth() !== month - 1 || d.getDate() !== day) {
    return null;
  }
  return d;
}

export function formatYmd(date: Date): string {
  return formatDate(date);
}

export function addYmdDays(ymd: string, deltaDays: number): string {
  const base = parseYmd(ymd);
  if (base === null) {
    return ymd;
  }
  return formatYmd(addDays(base, deltaDays));
}

export function daysBetweenYmd(fromYmd: string, toYmd: string): number {
  const from = parseYmd(fromYmd);
  const to = parseYmd(toYmd);
  if (from === null || to === null) {
    return 0;
  }
  const utcFrom = Date.UTC(from.getFullYear(), from.getMonth(), from.getDate());
  const utcTo = Date.UTC(to.getFullYear(), to.getMonth(), to.getDate());
  return Math.round((utcTo - utcFrom) / 86400000);
}

/** 周几：1 = 周一 … 7 = 周日。 */
export function weekdayOfYmd(ymd: string): number {
  const date = parseYmd(ymd);
  if (date === null) {
    return 1;
  }
  return ((date.getDay() + 6) % 7) + 1;
}

export function parseHmMinutes(hm: string | null | undefined): number | null {
  if (hm === null || hm === undefined) {
    return null;
  }
  const match = /^([01]\d|2[0-3]):([0-5]\d)$/.exec(hm.trim());
  if (match === null) {
    return null;
  }
  return Number(match[1]) * 60 + Number(match[2]);
}

export function formatHmMinutes(totalMinutes: number): string {
  const safe = ((totalMinutes % DAY_MINUTES) + DAY_MINUTES) % DAY_MINUTES;
  return pad2(Math.floor(safe / 60)) + ':' + pad2(safe % 60);
}

function mondayOfDate(date: Date): Date {
  const offset = (date.getDay() + 6) % 7;
  return addDays(date, -offset);
}

function monthEndDay(year: number, month: number): number {
  return new Date(year, month, 0).getDate();
}

export function entrySpanDays(entry: FamilyEntry): number {
  if (entry.startDate === null || entry.endDate === null) {
    return 0;
  }
  const diff = daysBetweenYmd(entry.startDate, entry.endDate);
  return diff > 0 ? diff : 0;
}

// ---------- 家人与提醒对象 ----------

export function isFamilyPersonActive(person: FamilyPerson): boolean {
  return person.leftAt === null && person.deletedAt === null;
}

export function familyPersonLabel(person: FamilyPerson): string {
  if (person.deletedAt !== null) {
    return person.name + '（已移除）';
  }
  if (person.leftAt !== null) {
    return person.name + '（已退出）';
  }
  return person.name;
}

export function pickNextPersonColor(people: ReadonlyArray<FamilyPerson>): string {
  const used = new Set<string>();
  for (const p of people) {
    if (isFamilyPersonActive(p)) {
      used.add(p.color);
    }
  }
  for (const color of FAMILY_PERSON_COLORS) {
    if (!used.has(color)) {
      return color;
    }
  }
  return FAMILY_PERSON_COLORS[people.length % FAMILY_PERSON_COLORS.length];
}

/** 提醒谁（账号 ID 列表）：相关的人里还在家且有账号的；一个都没有时提醒全家。 */
export function familyReminderTargetUserIds(entry: FamilyEntry, people: ReadonlyArray<FamilyPerson>): string[] {
  const chosen: string[] = [];
  for (const person of people) {
    if (person.userId !== null && isFamilyPersonActive(person) && entry.people.includes(person.id)) {
      chosen.push(person.userId);
    }
  }
  if (chosen.length > 0) {
    return chosen;
  }
  const all: string[] = [];
  for (const person of people) {
    if (person.userId !== null && isFamilyPersonActive(person)) {
      all.push(person.userId);
    }
  }
  return all;
}

export function familyReminderTargetPeople(chosenIds: ReadonlyArray<string>,
  people: ReadonlyArray<FamilyPerson>): FamilyPerson[] {
  const reachable = people.filter((p: FamilyPerson): boolean => p.userId !== null && isFamilyPersonActive(p));
  const picked = reachable.filter((p: FamilyPerson): boolean => chosenIds.includes(p.id));
  return picked.length > 0 ? picked : reachable;
}

export function isFamilyEntryMine(board: FamilyBoardData, entry: FamilyEntry, userId: string): boolean {
  if (userId.length === 0) {
    return false;
  }
  return familyReminderTargetUserIds(entry, board.people).includes(userId);
}

// ---------- 重复规则展开 ----------

function ruleHitsDate(rule: FamilyRule, startDate: Date, startYmd: string, targetDate: Date, targetYmd: string): boolean {
  if (targetYmd < startYmd) {
    return false;
  }
  if (rule.until !== null && rule.until.length > 0 && targetYmd > rule.until) {
    return false;
  }
  if (targetYmd === startYmd) {
    return true;
  }
  const interval = rule.interval >= 1 ? Math.trunc(rule.interval) : 1;
  switch (rule.freq) {
    case 'daily':
      return true;
    case 'weekly': {
      const wd = ((targetDate.getDay() + 6) % 7) + 1;
      if (!rule.weekdays.includes(wd)) {
        return false;
      }
      const startMon = mondayOfDate(startDate);
      const targetMon = mondayOfDate(targetDate);
      const weeks = Math.round((Date.UTC(targetMon.getFullYear(), targetMon.getMonth(), targetMon.getDate()) -
        Date.UTC(startMon.getFullYear(), startMon.getMonth(), startMon.getDate())) / (7 * 86400000));
      return weeks % interval === 0;
    }
    case 'monthly': {
      const months = (targetDate.getFullYear() - startDate.getFullYear()) * 12 +
        (targetDate.getMonth() - startDate.getMonth());
      if (months % interval !== 0) {
        return false;
      }
      const expectedDay = Math.min(startDate.getDate(), monthEndDay(targetDate.getFullYear(), targetDate.getMonth() + 1));
      return targetDate.getDate() === expectedDay;
    }
    case 'yearly': {
      if (targetDate.getMonth() !== startDate.getMonth()) {
        return false;
      }
      const expectedDay = Math.min(startDate.getDate(), monthEndDay(targetDate.getFullYear(), targetDate.getMonth() + 1));
      return targetDate.getDate() === expectedDay;
    }
    case 'lunarYearly': {
      const fromLunar = solarToLunar(startDate);
      const toLunar = solarToLunar(targetDate);
      if (fromLunar === null || toLunar === null || toLunar.isLeap || toLunar.month !== fromLunar.month) {
        return false;
      }
      const days = lunarMonthDays(toLunar.year, toLunar.month, false);
      return days !== null && toLunar.day === Math.min(fromLunar.day, days);
    }
    default:
      return false;
  }
}

export function matchesFamilyRule(entry: FamilyEntry, dateYmd: string): boolean {
  if (entry.rule === null || entry.startDate === null) {
    return false;
  }
  const start = parseYmd(entry.startDate);
  const target = parseYmd(dateYmd);
  if (start === null || target === null) {
    return false;
  }
  return ruleHitsDate(entry.rule, start, entry.startDate, target, dateYmd);
}

export function isFamilyOccurrence(entry: FamilyEntry, key: string): boolean {
  if (entry.rule === null) {
    return key === FAMILY_OCCURRENCE_ONCE;
  }
  if (parseYmd(key) === null) {
    return false;
  }
  return matchesFamilyRule(entry, key) && !entry.skippedDates.includes(key);
}

export function familyOccurrenceOf(entry: FamilyEntry, key: string): FamilyOccurrenceSpan | null {
  const startYmd = entry.rule !== null ? key : entry.startDate;
  if (startYmd === null || parseYmd(startYmd) === null) {
    return null;
  }
  const span = entrySpanDays(entry);
  return {
    key: key,
    start: startYmd,
    end: span > 0 ? addYmdDays(startYmd, span) : startYmd
  };
}

export function expandFamilyEntryOccurrences(entry: FamilyEntry, fromYmd: string, toYmd: string): FamilyOccurrenceSpan[] {
  if (entry.deletedAt !== null || entry.startDate === null) {
    return [];
  }
  const start = parseYmd(entry.startDate);
  const from = parseYmd(fromYmd);
  const toRaw = parseYmd(toYmd);
  if (start === null || from === null || toRaw === null) {
    return [];
  }
  const maxToYmd = addYmdDays(fromYmd, FAMILY_MAX_RANGE_DAYS);
  const effectiveToYmd = toYmd <= maxToYmd ? toYmd : maxToYmd;
  const span = entrySpanDays(entry);
  if (entry.rule === null) {
    const endYmd = span > 0 ? addYmdDays(entry.startDate, span) : entry.startDate;
    if (entry.startDate <= effectiveToYmd && endYmd >= fromYmd) {
      return [{ key: FAMILY_OCCURRENCE_ONCE, start: entry.startDate, end: endYmd }];
    }
    return [];
  }
  const out: FamilyOccurrenceSpan[] = [];
  const scanStartYmd = addYmdDays(fromYmd, -span);
  let cursor = parseYmd(scanStartYmd >= entry.startDate ? scanStartYmd : entry.startDate);
  if (cursor === null) {
    return out;
  }
  while (true) {
    const dayYmd = formatYmd(cursor);
    if (dayYmd > effectiveToYmd) {
      break;
    }
    if (ruleHitsDate(entry.rule, start, entry.startDate, cursor, dayYmd) && !entry.skippedDates.includes(dayYmd)) {
      out.push({
        key: dayYmd,
        start: dayYmd,
        end: span > 0 ? addYmdDays(dayYmd, span) : dayYmd
      });
    }
    cursor = addDays(cursor, 1);
  }
  return out;
}

function latestOccurrenceUntil(entry: FamilyEntry, dateYmd: string): string | null {
  if (entry.rule === null || entry.startDate === null) {
    return null;
  }
  const start = parseYmd(entry.startDate);
  if (start === null) {
    return null;
  }
  let effectiveEnd = dateYmd;
  if (entry.rule.until !== null && entry.rule.until.length > 0 && entry.rule.until < effectiveEnd) {
    effectiveEnd = entry.rule.until;
  }
  if (effectiveEnd < entry.startDate) {
    return null;
  }
  const limitYmd = addYmdDays(effectiveEnd, -LOOKAHEAD_DAYS);
  const minYmd = limitYmd > entry.startDate ? limitYmd : entry.startDate;
  let cursor = parseYmd(effectiveEnd);
  if (cursor === null) {
    return null;
  }
  while (true) {
    const dayYmd = formatYmd(cursor);
    if (dayYmd < minYmd) {
      break;
    }
    if (ruleHitsDate(entry.rule, start, entry.startDate, cursor, dayYmd) && !entry.skippedDates.includes(dayYmd)) {
      return dayYmd;
    }
    cursor = addDays(cursor, -1);
  }
  return null;
}

export function buildDoneMap(completions: ReadonlyArray<FamilyCompletion>): Map<string, FamilyCompletion> {
  const map = new Map<string, FamilyCompletion>();
  for (const row of completions) {
    if (row.doneAt !== null) {
      map.set(row.entryId + '|' + row.occurrence, row);
    }
  }
  return map;
}

export function isCompletionDone(doneMap: Map<string, FamilyCompletion>, entryId: string, occurrence: string): boolean {
  return doneMap.has(entryId + '|' + occurrence);
}

/** 待办当前要做的那一次；已全部做完或重复已结束时返回 null。 */
export function currentFamilyTodo(entry: FamilyEntry, doneMap: Map<string, FamilyCompletion>,
  todayYmd: string): FamilyTodoState | null {
  if (entry.deletedAt !== null || entry.kind !== FAMILY_KIND_TODO) {
    return null;
  }
  if (entry.rule === null) {
    if (isCompletionDone(doneMap, entry.id, FAMILY_OCCURRENCE_ONCE)) {
      return null;
    }
    return { key: FAMILY_OCCURRENCE_ONCE, date: entry.startDate };
  }
  if (entry.startDate === null) {
    return null;
  }
  const latest = latestOccurrenceUntil(entry, todayYmd);
  if (latest !== null && !isCompletionDone(doneMap, entry.id, latest)) {
    return { key: latest, date: latest };
  }
  const tomorrow = addYmdDays(todayYmd, 1);
  const beginYmd = entry.startDate > tomorrow ? entry.startDate : tomorrow;
  const start = parseYmd(entry.startDate);
  let cursor = parseYmd(beginYmd);
  if (start === null || cursor === null) {
    return null;
  }
  const endLimitYmd = addYmdDays(beginYmd, LOOKAHEAD_DAYS);
  while (true) {
    const dayYmd = formatYmd(cursor);
    if (dayYmd > endLimitYmd) {
      break;
    }
    if (entry.rule.until !== null && entry.rule.until.length > 0 && dayYmd > entry.rule.until) {
      break;
    }
    if (ruleHitsDate(entry.rule, start, entry.startDate, cursor, dayYmd) && !entry.skippedDates.includes(dayYmd)) {
      if (!isCompletionDone(doneMap, entry.id, dayYmd)) {
        return { key: dayYmd, date: dayYmd };
      }
    }
    cursor = addDays(cursor, 1);
  }
  return null;
}

export function buildFamilyTodoRows(boards: ReadonlyArray<FamilyBoardData>, userId: string,
  todayYmd: string): FamilyTodoRow[] {
  const out: FamilyTodoRow[] = [];
  for (const board of boards) {
    const doneMap = buildDoneMap(board.completions);
    for (const entry of board.entries) {
      if (entry.deletedAt !== null || entry.kind !== FAMILY_KIND_TODO) {
        continue;
      }
      const state = currentFamilyTodo(entry, doneMap, todayYmd);
      if (state === null) {
        continue;
      }
      out.push({
        spaceId: board.spaceId,
        spaceName: board.spaceName,
        entryId: entry.id,
        occurrence: state.key,
        date: state.date,
        overdue: state.date !== null && state.date < todayYmd,
        mine: isFamilyEntryMine(board, entry, userId)
      });
    }
  }
  return out;
}

/** 展开一个或多个家庭在 `[fromYmd, toYmd]` 内的全部日程与待办。 */
export function expandFamilyBoards(boards: ReadonlyArray<FamilyBoardData>, userId: string,
  fromYmd: string, toYmd: string, todayYmd: string): FamilyOccurrenceRow[] {
  const rows: FamilyOccurrenceRow[] = [];
  for (const board of boards) {
    const doneMap = buildDoneMap(board.completions);
    for (const entry of board.entries) {
      if (entry.deletedAt !== null || entry.startDate === null) {
        continue;
      }
      const mine = isFamilyEntryMine(board, entry, userId);
      const latest = entry.kind === FAMILY_KIND_TODO && entry.rule !== null ? latestOccurrenceUntil(entry, todayYmd) : null;
      for (const span of expandFamilyEntryOccurrences(entry, fromYmd, toYmd)) {
        const done = doneMap.get(entry.id + '|' + span.key) ?? null;
        const missed = entry.kind === FAMILY_KIND_TODO && entry.rule !== null && done === null &&
          latest !== null && span.start < latest;
        const points = computeOccurrenceRemindAtStrings(entry, span);
        rows.push({
          spaceId: board.spaceId,
          spaceName: board.spaceName,
          entryId: entry.id,
          occurrence: span.key,
          startDate: span.start,
          endDate: span.end,
          doneBy: done?.doneBy ?? null,
          doneAt: done?.doneAt ?? null,
          missed: missed,
          remindAt: points,
          mine: mine
        });
      }
    }
  }
  return rows;
}

export function bucketFamilyOccurrencesByDay(rows: ReadonlyArray<FamilyOccurrenceRow>,
  entryMap: Map<string, FamilyEntry>, fromYmd: string, toYmd: string): Map<string, FamilyDayBucketItem[]> {
  const buckets = new Map<string, FamilyDayBucketItem[]>();
  for (const row of rows) {
    const entry = entryMap.get(row.spaceId + '|' + row.entryId) ?? entryMap.get(row.entryId);
    if (entry === undefined) {
      continue;
    }
    const span = daysBetweenYmd(row.startDate, row.endDate);
    for (let index = 0; index <= span; index++) {
      const day = index === 0 ? row.startDate : addYmdDays(row.startDate, index);
      if (day < fromYmd || day > toYmd) {
        continue;
      }
      const time = index === 0 ? (entry.startTime ?? '') : '';
      const item: FamilyDayBucketItem = {
        key: `${row.spaceId}|${row.entryId}|${row.occurrence}|${index}`,
        row: row,
        entry: entry,
        dayIndex: index,
        allDay: entry.startTime === null || index > 0,
        time: time
      };
      const list = buckets.get(day);
      if (list !== undefined) {
        list.push(item);
      } else {
        buckets.set(day, [item]);
      }
    }
  }
  buckets.forEach((list: FamilyDayBucketItem[]): void => {
    list.sort((a: FamilyDayBucketItem, b: FamilyDayBucketItem): number =>
      a.time.localeCompare(b.time) ||
      a.row.startDate.localeCompare(b.row.startDate) ||
      a.entry.createdAt.localeCompare(b.entry.createdAt));
  });
  return buckets;
}

// ---------- 提醒时刻与跨端消警算法 ----------

export function familyStartsAt(entry: FamilyEntry, span: FamilyOccurrenceSpan): Date | null {
  const d = parseYmd(span.start);
  if (d === null) {
    return null;
  }
  const hm = parseHmMinutes(entry.startTime);
  if (hm !== null) {
    d.setHours(Math.floor(hm / 60), hm % 60, 0, 0);
  }
  return d;
}

export function familyEndsAt(entry: FamilyEntry, span: FamilyOccurrenceSpan): Date | null {
  if (entry.startTime === null) {
    const nextDay = parseYmd(addYmdDays(span.end, 1));
    return nextDay;
  }
  if (entry.kind === FAMILY_KIND_TODO) {
    return familyStartsAt(entry, span);
  }
  const endHm = parseHmMinutes(entry.endTime);
  if (endHm !== null) {
    const endDate = parseYmd(span.end);
    if (endDate === null) {
      return null;
    }
    endDate.setHours(Math.floor(endHm / 60), endHm % 60, 0, 0);
    return endDate;
  }
  const start = familyStartsAt(entry, span);
  return start === null ? null : addMinutes(start, 60);
}

function computeOccurrenceRemindAtStrings(entry: FamilyEntry, span: FamilyOccurrenceSpan): string[] {
  const start = familyStartsAt(entry, span);
  if (start === null || entry.reminders.length === 0) {
    return [];
  }
  const times: Date[] = [];
  for (const offset of entry.reminders) {
    times.push(addMinutes(start, -offset));
  }
  times.sort((a: Date, b: Date): number => a.getTime() - b.getTime());
  return times.map<string>((d: Date): string => formatDateTime(d));
}

export function familyReminderPoints(entry: FamilyEntry, from: Date, to: Date): FamilyReminderPoint[] {
  if (entry.deletedAt !== null || entry.reminders.length === 0 || entry.startDate === null) {
    return [];
  }
  const span = entrySpanDays(entry);
  const firstYmd = formatYmd(addDays(from, -(span + 1)));
  const lastYmd = formatYmd(addDays(to, Math.floor(FAMILY_MAX_REMIND_MINUTES / DAY_MINUTES) + 1));
  const out: FamilyReminderPoint[] = [];
  for (const occ of expandFamilyEntryOccurrences(entry, firstYmd, lastYmd)) {
    const start = familyStartsAt(entry, occ);
    if (start === null) {
      continue;
    }
    for (const offset of entry.reminders) {
      const at = addMinutes(start, -offset);
      if (at.getTime() >= from.getTime() && at.getTime() <= to.getTime()) {
        out.push({ occurrence: occ, at: at, atText: formatDateTime(at) });
      }
    }
  }
  out.sort((a: FamilyReminderPoint, b: FamilyReminderPoint): number => a.at.getTime() - b.at.getTime());
  return out;
}

/**
 * 由“账号 + 内容 + 哪一次 + 提醒时刻”确定提醒记录 ID（SHA-256 前 16 字节标成 v8 UUID）。
 * 算法与桌面端 `src-tauri/src/family/alerts.rs::record_id` 字节级一致。
 */
export function familyRecordId(userId: string, entryId: string, occurrence: string, atText: string): string {
  const payload = FAMILY_RECORD_ID_NAMESPACE + '\n' + userId + '\n' + entryId + '\n' + occurrence + '\n' + atText + '\n';
  const bytes = sha256Utf8Bytes(payload);
  bytes[6] = (bytes[6] & 0x0f) | 0x80;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  let hex = '';
  for (let i = 0; i < 16; i++) {
    if (i === 4 || i === 6 || i === 8 || i === 10) {
      hex += '-';
    }
    hex += bytes[i].toString(16).padStart(2, '0');
  }
  return hex;
}

/** 计算某个家庭当前已到点但未处理、应补发/触发的提醒列表（对齐 `alerts.rs::due_alerts`）。 */
export function computeDueFamilyAlerts(board: FamilyBoardData, userId: string, sinceLocalText: string | null,
  ref: Date, recordedIds: Set<string>): FamilyDueAlert[] {
  const doneMap = buildDoneMap(board.completions);
  const lookbackStart = addDays(ref, -FAMILY_LOOKBACK_DAYS);
  const sinceDate = parseBusinessDateTime(sinceLocalText);
  const out: FamilyDueAlert[] = [];
  for (const entry of board.entries) {
    if (entry.deletedAt !== null || entry.reminders.length === 0 || !isFamilyEntryMine(board, entry, userId)) {
      continue;
    }
    let earliest = lookbackStart;
    const changed = parseUtcIso(entry.scheduleChangedAt);
    if (changed !== null && changed.getTime() > earliest.getTime()) {
      earliest = changed;
    }
    if (sinceDate !== null && sinceDate.getTime() > earliest.getTime()) {
      earliest = sinceDate;
    }
    if (earliest.getTime() > ref.getTime()) {
      continue;
    }
    const points = familyReminderPoints(entry, earliest, ref);
    if (points.length === 0) {
      continue;
    }
    const latestTime = points[points.length - 1].at.getTime();
    const latestGroup = points.filter((p: FamilyReminderPoint): boolean => p.at.getTime() === latestTime);
    let alreadyRecorded = false;
    for (const pt of latestGroup) {
      if (recordedIds.has(familyRecordId(userId, entry.id, pt.occurrence.key, pt.atText))) {
        alreadyRecorded = true;
        break;
      }
    }
    if (alreadyRecorded) {
      continue;
    }
    let chosen: FamilyReminderPoint | null = null;
    for (const pt of latestGroup) {
      if (isCompletionDone(doneMap, entry.id, pt.occurrence.key)) {
        continue;
      }
      if (entry.kind === FAMILY_KIND_TODO) {
        chosen = pt;
        break;
      }
      const end = familyEndsAt(entry, pt.occurrence);
      if (end !== null && ref.getTime() < end.getTime()) {
        chosen = pt;
        break;
      }
    }
    if (chosen === null) {
      continue;
    }
    out.push({
      recordId: familyRecordId(userId, entry.id, chosen.occurrence.key, chosen.atText),
      spaceId: board.spaceId,
      spaceName: board.spaceName,
      entryId: entry.id,
      kind: entry.kind,
      title: entry.title,
      location: entry.location,
      occurrence: chosen.occurrence.key,
      at: chosen.at,
      atText: chosen.atText
    });
  }
  out.sort((a: FamilyDueAlert, b: FamilyDueAlert): number => a.at.getTime() - b.at.getTime());
  return out;
}

// ---------- 展示文案与预设 ----------

export function familyDayText(ymd: string, todayYmd: string): string {
  const diff = daysBetweenYmd(todayYmd, ymd);
  if (diff === 0) {
    return '今天';
  }
  if (diff === 1) {
    return '明天';
  }
  if (diff === 2) {
    return '后天';
  }
  if (diff === -1) {
    return '昨天';
  }
  const d = parseYmd(ymd);
  const t = parseYmd(todayYmd);
  if (d === null) {
    return ymd;
  }
  const text = `${d.getMonth() + 1}月${d.getDate()}日`;
  return t !== null && d.getFullYear() === t.getFullYear() ? text : `${d.getFullYear()}年${text}`;
}

export function familyDayTitle(ymd: string): string {
  const d = parseYmd(ymd);
  if (d === null) {
    return ymd;
  }
  return `${d.getMonth() + 1}月${d.getDate()}日 周${FAMILY_WEEKDAY_NAMES[weekdayOfYmd(ymd) - 1]}`;
}

export function familyClockRange(startTime: string | null, endTime: string | null): string {
  if (startTime === null || startTime.length === 0) {
    return '';
  }
  return endTime !== null && endTime.length > 0 ? `${startTime}–${endTime}` : startTime;
}

export function familyWhenText(startTime: string | null, endTime: string | null,
  startDate: string | null, endDate: string | null, todayYmd: string): string {
  if (startDate === null || startDate.length === 0) {
    return '';
  }
  if (endDate === null || endDate.length === 0 || endDate === startDate) {
    const clock = familyClockRange(startTime, endTime);
    return clock.length > 0 ? `${familyDayText(startDate, todayYmd)} ${clock}` : familyDayText(startDate, todayYmd);
  }
  const from = startTime !== null && startTime.length > 0
    ? `${familyDayText(startDate, todayYmd)} ${startTime}` : familyDayText(startDate, todayYmd);
  const to = endTime !== null && endTime.length > 0
    ? `${familyDayText(endDate, todayYmd)} ${endTime}` : familyDayText(endDate, todayYmd);
  return `${from} – ${to}`;
}

export function familyMomentText(utcIso: string | null | undefined, todayYmd: string): string {
  const date = parseUtcIso(utcIso);
  if (date === null) {
    return '';
  }
  return `${familyDayText(formatYmd(date), todayYmd)} ${formatTimeHM(date)}`;
}

function familyWeekdaysText(days: ReadonlyArray<number>): string {
  const sorted = days.slice().sort((a: number, b: number): number => a - b);
  if (sorted.length === 7) {
    return '每天';
  }
  if (sorted.length === 0) {
    return '';
  }
  let contiguous = sorted.length > 2;
  for (let i = 1; i < sorted.length; i++) {
    if (sorted[i] !== sorted[i - 1] + 1) {
      contiguous = false;
      break;
    }
  }
  if (contiguous) {
    return `周${FAMILY_WEEKDAY_NAMES[sorted[0] - 1]}至周${FAMILY_WEEKDAY_NAMES[sorted[sorted.length - 1] - 1]}`;
  }
  return '周' + sorted.map<string>((day: number): string => FAMILY_WEEKDAY_NAMES[day - 1] ?? '').join('、');
}

export function familyLunarLabelForYmd(ymd: string | null): string {
  const d = parseYmd(ymd);
  if (d === null) {
    return '';
  }
  const lunar = solarToLunar(d);
  if (lunar === null) {
    return '';
  }
  return lunarMonthName(lunar.month, lunar.isLeap) + lunarDayName(lunar.day);
}

export function familyRuleText(rule: FamilyRule | null, startDate: string | null): string {
  if (rule === null) {
    return '';
  }
  const d = parseYmd(startDate);
  const until = rule.until !== null && rule.until.length > 0 ? `，到 ${rule.until}` : '';
  switch (rule.freq) {
    case 'daily':
      return `每天${until}`;
    case 'weekly': {
      const days = familyWeekdaysText(rule.weekdays.length > 0 ? rule.weekdays :
        (startDate !== null ? [weekdayOfYmd(startDate)] : []));
      if (rule.interval > 1) {
        return `每 ${rule.interval} 周 ${days}${until}`;
      }
      return `${days === '每天' ? days : '每' + days}${until}`;
    }
    case 'monthly':
      return `${rule.interval > 1 ? `每 ${rule.interval} 个月` : '每月'}${d !== null ? ` ${d.getDate()} 日` : ''}${until}`;
    case 'yearly':
      return `每年${d !== null ? ` ${d.getMonth() + 1}月${d.getDate()}日` : ''}${until}`;
    case 'lunarYearly': {
      const lunarText = familyLunarLabelForYmd(startDate);
      return `每年农历${lunarText.length > 0 ? ' ' + lunarText : ''}${until}`;
    }
    default:
      return `重复（${rule.freq}）${until}`;
  }
}

export function familyDefaultReminders(kind: FamilyEntryKind, hasDate: boolean, allDay: boolean): number[] {
  if (!hasDate) {
    return [];
  }
  if (allDay) {
    return [-540];
  }
  return kind === 'todo' ? [0] : [30];
}

export function familyReminderPresets(allDay: boolean): number[] {
  return allDay ? [-540, 240, 3 * DAY_MINUTES - 540] : [0, 10, 30, 60, DAY_MINUTES];
}

export function familyReminderLabel(minutes: number, allDay: boolean): string {
  if (allDay) {
    const days = Math.max(0, Math.ceil(minutes / DAY_MINUTES));
    const clock = formatHmMinutes(days * DAY_MINUTES - minutes);
    const prefix = days === 0 ? '当天' : (days === 1 ? '前一天' : `提前 ${days} 天`);
    return `${prefix} ${clock}`;
  }
  if (minutes === 0) {
    return '准时';
  }
  if (minutes % DAY_MINUTES === 0) {
    return `提前 ${minutes / DAY_MINUTES} 天`;
  }
  if (minutes % 60 === 0) {
    return `提前 ${minutes / 60} 小时`;
  }
  return `提前 ${minutes} 分钟`;
}

export function normalizeFamilyReminders(values: ReadonlyArray<number>): number[] {
  const unique = new Set<number>();
  for (const v of values) {
    if (Number.isInteger(v) && v >= -1439 && v <= FAMILY_MAX_REMIND_MINUTES) {
      unique.add(v);
    }
  }
  return Array.from(unique).sort((a: number, b: number): number => b - a).slice(0, FAMILY_MAX_REMINDERS);
}

// ---------- 增量合并 ----------

export function applyFamilyMutationToBoard(board: FamilyBoardData, mutation: FamilyMutation): FamilyBoardData {
  const peopleMap = new Map<string, FamilyPerson>();
  for (const p of board.people) {
    peopleMap.set(p.id, p);
  }
  for (const p of mutation.people) {
    const existing = peopleMap.get(p.id);
    if (existing === undefined || p.seq >= existing.seq) {
      peopleMap.set(p.id, p);
    }
  }
  const entryMap = new Map<string, FamilyEntry>();
  for (const e of board.entries) {
    entryMap.set(e.id, e);
  }
  for (const e of mutation.entries) {
    const existing = entryMap.get(e.id);
    if (existing === undefined || e.seq >= existing.seq) {
      if (e.deletedAt !== null) {
        entryMap.delete(e.id);
      } else {
        entryMap.set(e.id, e);
      }
    }
  }
  const completionMap = new Map<string, FamilyCompletion>();
  for (const c of board.completions) {
    completionMap.set(c.entryId + '|' + c.occurrence, c);
  }
  for (const c of mutation.completions) {
    const key = c.entryId + '|' + c.occurrence;
    const existing = completionMap.get(key);
    if (existing === undefined || c.seq >= existing.seq) {
      if (c.doneAt === null) {
        completionMap.delete(key);
      } else {
        completionMap.set(key, c);
      }
    }
  }
  return {
    spaceId: board.spaceId,
    spaceName: board.spaceName,
    me: board.me,
    seq: Math.max(board.seq, mutation.seq),
    people: Array.from(peopleMap.values()),
    entries: Array.from(entryMap.values()),
    completions: Array.from(completionMap.values())
  };
}

export function mergeFamilyBoardChanges(board: FamilyBoardData, changes: FamilyBoardData): FamilyBoardData {
  const merged = applyFamilyMutationToBoard(board, {
    seq: changes.seq,
    people: changes.people,
    entries: changes.entries,
    completions: changes.completions
  });
  return {
    spaceId: changes.spaceId,
    spaceName: changes.spaceName,
    me: changes.me.length > 0 ? changes.me : board.me,
    seq: merged.seq,
    people: merged.people,
    entries: merged.entries,
    completions: merged.completions
  };
}
