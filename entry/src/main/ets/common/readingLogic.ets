import {
  BookCategory, BookStatus, PlanPeriod, ReadingBook, ReadingCalendarCell, ReadingDailyReminderRequest, ReadingDateRange, ReadingLog,
  ReadingMonthStats, ReadingPaceTone, ReadingPlan, ReadingPlanBook, ReadingPlanPhase, ReadingPlanProgress,
  ReadingPlanTemplate, ReadingStreak, ReadingYearStats
} from '../models/readingModels';
import { READING_MAX_BACKFILL_DAYS, READING_MAX_MINUTES, READING_MAX_PLAN_DAYS, READING_REMINDER_TAG } from './constants';
import { RepeatMode } from '../models/kinds';
import { createDefaultRecurringDraft, RecurringDraft } from './recurrence';
import { formatDate, now, parseBusinessDateTime } from './time';

export const READING_CATEGORY_KEYS: BookCategory[] = [
  'picture', 'children', 'literature', 'science', 'history', 'social', 'growth', 'language', 'study', 'other'
];
export const READING_STATUS_KEYS: BookStatus[] = ['want', 'reading', 'finished', 'abandoned'];
export const READING_PERIOD_KEYS: PlanPeriod[] = ['week', 'month', 'custom'];

export const READING_CATEGORY_LABELS: Record<string, string> = {
  'picture': '绘本',
  'children': '童书',
  'literature': '文学',
  'science': '科普',
  'history': '历史',
  'social': '社科',
  'growth': '成长',
  'language': '外语',
  'study': '教辅',
  'other': '其他'
};

export const READING_STATUS_LABELS: Record<string, string> = {
  'want': '想读',
  'reading': '在读',
  'finished': '读完',
  'abandoned': '放弃'
};

export const READING_PERIOD_LABELS: Record<string, string> = {
  'week': '每周',
  'month': '每月',
  'custom': '自定义'
};

export const READING_READER_COLORS: string[] = ['green', 'blue', 'violet', 'amber', 'rose', 'cyan', 'orange', 'slate'];

/** 打卡面板的快捷分钟数。 */
export const READING_QUICK_MINUTES: number[] = [10, 15, 20, 30, 45, 60];

// ---------- 日期（一律用本地日期字符串 YYYY-MM-DD） ----------

function pad(n: number): string {
  return String(n).padStart(2, '0');
}

export function readingTodayYmd(ref: Date = now()): string {
  return formatDate(ref);
}

function parseYmd(value: string): Date {
  const date = parseBusinessDateTime(value + 'T00:00:00');
  if (date === null) {
    throw new Error('日期格式无效');
  }
  return date;
}

export function isReadingDate(value: string): boolean {
  return typeof value === 'string' && value.length === 10 && parseBusinessDateTime(value + 'T00:00:00') !== null;
}

export function readingAddDays(value: string, days: number): string {
  const date = parseYmd(value);
  date.setDate(date.getDate() + days);
  return formatDate(date);
}

/** 两个日期之间的天数（`b - a`）。 */
export function readingDiffDays(a: string, b: string): number {
  return Math.round((parseYmd(b).getTime() - parseYmd(a).getTime()) / 86_400_000);
}

/** “12月8日”。 */
export function readingShortDate(value: string): string {
  const date = parseYmd(value);
  return `${date.getMonth() + 1}月${date.getDate()}日`;
}

/** 周期的默认起止：每周为本周一到周日，每月为本月 1 日到月底，自定义为今天起 30 天。 */
export function readingDefaultRange(period: PlanPeriod, today: string): ReadingDateRange {
  const date = parseYmd(today);
  if (period === 'week') {
    const offset = (date.getDay() + 6) % 7;
    const start = readingAddDays(today, -offset);
    return { start: start, end: readingAddDays(start, 6) };
  }
  if (period === 'month') {
    const start = new Date(date.getFullYear(), date.getMonth(), 1);
    const end = new Date(date.getFullYear(), date.getMonth() + 1, 0);
    return { start: formatDate(start), end: formatDate(end) };
  }
  return { start: today, end: readingAddDays(today, 29) };
}

/** 下一期：周期顺延（每月取下个月整月）。 */
export function readingNextRange(period: PlanPeriod, startDate: string, endDate: string): ReadingDateRange {
  const after = readingAddDays(endDate, 1);
  if (period === 'week') {
    return { start: after, end: readingAddDays(after, 6) };
  }
  if (period === 'month') {
    return readingDefaultRange('month', after);
  }
  const length = readingDiffDays(startDate, endDate);
  return { start: after, end: readingAddDays(after, length) };
}

/** 默认计划名：“12 月阅读计划”“12/8–12/14 周计划”“阅读计划”。 */
export function readingDefaultPlanTitle(period: PlanPeriod, start: string, end: string): string {
  const s = parseYmd(start);
  if (period === 'month') {
    return `${s.getMonth() + 1} 月阅读计划`;
  }
  if (period === 'week') {
    const e = parseYmd(end);
    return `${s.getMonth() + 1}/${s.getDate()}–${e.getMonth() + 1}/${e.getDate()} 周计划`;
  }
  return '阅读计划';
}

export const READING_PLAN_TEMPLATES: ReadingPlanTemplate[] = [
  { key: 'daily', label: '每天 20 分钟', hint: '适合养成习惯、亲子共读', period: 'month', dailyMinutes: 20, weeklyDays: null },
  { key: 'books', label: '本月书单', hint: '选几本书，这个月读完', period: 'month', dailyMinutes: null, weeklyDays: 5 },
  { key: 'week', label: '每周 5 天', hint: '每周至少读 5 天、每次 30 分钟', period: 'week', dailyMinutes: 30, weeklyDays: 5 },
  {
    key: 'holiday',
    label: '假期书单',
    hint: '寒暑假 6 周，每天 30 分钟',
    period: 'custom',
    dailyMinutes: 30,
    weeklyDays: null,
    days: 42,
    title: '假期阅读计划'
  },
  { key: 'blank', label: '空白计划', hint: '自己设定', period: 'month', dailyMinutes: null, weeklyDays: null }
];

// ---------- 统计 ----------

function inRange(date: string, from: string, to: string): boolean {
  return date >= from && date <= to;
}

export function readingMinutesBetween(logs: ReadingLog[], from: string, to: string): number {
  return logs.reduce((sum: number, log: ReadingLog): number => (inRange(log.readOn, from, to) ? sum + log.minutes : sum), 0);
}

export function readingDaysBetween(logs: ReadingLog[], from: string, to: string): number {
  return new Set<string>(logs.filter((log: ReadingLog): boolean => inRange(log.readOn, from, to))
    .map<string>((log: ReadingLog): string => log.readOn)).size;
}

/** 每天的阅读分钟。 */
export function readingMinutesByDay(logs: ReadingLog[]): Map<string, number> {
  const map = new Map<string, number>();
  for (const log of logs) {
    map.set(log.readOn, (map.get(log.readOn) ?? 0) + log.minutes);
  }
  return map;
}

/** 连续阅读天数：今天读过从今天算起，否则算到昨天为止（今天还有机会）。 */
export function readingStreakOf(logs: ReadingLog[], today: string): ReadingStreak {
  const days = new Set<string>(logs.map<string>((log: ReadingLog): string => log.readOn));
  const readToday = days.has(today);
  let cursor = readToday ? today : readingAddDays(today, -1);
  let count = 0;
  while (days.has(cursor)) {
    count += 1;
    cursor = readingAddDays(cursor, -1);
  }
  return { days: count, readToday: readToday };
}

/** 月历格子的深浅等级：0 没读，1 < 15 分钟，2 < 30，3 < 60，4 ≥ 60。 */
export function readingHeatLevel(minutes: number): number {
  return minutes <= 0 ? 0 : minutes < 15 ? 1 : minutes < 30 ? 2 : minutes < 60 ? 3 : 4;
}

/** 某月的月历（周一开头，6 行以内）。`month` 从 1 开始。 */
export function readingMonthGrid(year: number, month: number, logs: ReadingLog[]): ReadingCalendarCell[][] {
  const byDay = readingMinutesByDay(logs);
  const first = new Date(year, month - 1, 1);
  const start = readingAddDays(formatDate(first), -((first.getDay() + 6) % 7));
  const last = formatDate(new Date(year, month, 0));
  const weeks: ReadingCalendarCell[][] = [];
  let cursor = start;
  while (cursor <= last && weeks.length < 6) {
    const week: ReadingCalendarCell[] = [];
    for (let i = 0; i < 7; i += 1) {
      const date = parseYmd(cursor);
      const minutes = byDay.get(cursor) ?? 0;
      week.push({
        date: cursor,
        day: date.getDate(),
        inMonth: date.getMonth() === month - 1,
        minutes: minutes,
        level: readingHeatLevel(minutes)
      });
      cursor = readingAddDays(cursor, 1);
    }
    weeks.push(week);
  }
  return weeks;
}

/** 某年每月的分钟与天数，以及当年读完的书。 */
export function readingYearStats(logs: ReadingLog[], books: ReadingBook[], year: number): ReadingYearStats {
  const months: ReadingMonthStats[] = [];
  for (let month = 1; month <= 12; month++) {
    months.push({ month: month, minutes: 0, days: 0 });
  }
  const seen = new Set<string>();
  for (const log of logs) {
    if (!log.readOn.startsWith(`${year}-`)) {
      continue;
    }
    const month = Number(log.readOn.slice(5, 7));
    if (!Number.isInteger(month) || month < 1 || month > 12) {
      continue;
    }
    months[month - 1].minutes += log.minutes;
    if (!seen.has(log.readOn)) {
      seen.add(log.readOn);
      months[month - 1].days += 1;
    }
  }
  const finished = books
    .filter((book: ReadingBook): boolean => book.status === 'finished' && book.finishedOn?.startsWith(`${year}-`) === true)
    .sort((a: ReadingBook, b: ReadingBook): number => (b.finishedOn ?? '').localeCompare(a.finishedOn ?? ''));
  return {
    months: months,
    minutes: months.reduce((sum: number, item: ReadingMonthStats): number => sum + item.minutes, 0),
    days: seen.size,
    finished: finished
  };
}

// ---------- 计划进度 ----------

export function readingPlanProgress(
  plan: ReadingPlan,
  logs: ReadingLog[],
  books: ReadingBook[],
  today: string
): ReadingPlanProgress {
  const totalDays = readingDiffDays(plan.startDate, plan.endDate) + 1;
  const phase: ReadingPlanPhase = today < plan.startDate ? 'upcoming' : today > plan.endDate ? 'ended' : 'active';
  const pastDays = phase === 'upcoming' ? 0 : phase === 'ended' ? totalDays : readingDiffDays(plan.startDate, today);
  const remainingDays = phase === 'ended' ? 0 : phase === 'upcoming' ? totalDays : totalDays - pastDays;
  const minutes = readingMinutesBetween(logs, plan.startDate, plan.endDate);
  const readDays = readingDaysBetween(logs, plan.startDate, plan.endDate);
  const daily = plan.dailyMinutes ?? null;
  const weekly = plan.weeklyDays ?? null;
  const targetMinutes = daily ? daily * totalDays : null;
  const targetDays = weekly ? Math.ceil((totalDays * weekly) / 7) : daily ? totalDays : null;

  const bookById = new Map<string, ReadingBook>();
  for (const book of books) {
    bookById.set(book.id, book);
  }
  const planBooks = plan.books.filter((item: ReadingPlanBook): boolean => bookById.has(item.bookId));
  const booksTotal = planBooks.length;
  const booksDone = planBooks.filter((item: ReadingPlanBook): boolean => bookById.get(item.bookId)?.status === 'finished').length;

  // 只按已经过去的天数比较（今天还没读不算落后）。今天读的已计入，可以抵消。
  let behindDays = 0;
  let aheadDays = 0;
  if (daily) {
    const deficit = daily * pastDays - minutes;
    if (deficit > 0) {
      behindDays = Math.ceil(deficit / daily);
    } else {
      aheadDays = Math.floor(Math.max(0, -deficit) / daily);
    }
  }
  if (targetDays !== null) {
    const expected = weekly ? Math.floor((pastDays * weekly) / 7) : pastDays;
    behindDays = Math.max(behindDays, expected - readDays);
  }
  let behindBooks = 0;
  if (booksTotal) {
    const expected = Math.floor((booksTotal * pastDays) / totalDays);
    const overdue = planBooks.filter(
      (item: ReadingPlanBook): boolean => !!item.due && item.due < today && bookById.get(item.bookId)?.status !== 'finished'
    ).length;
    behindBooks = Math.max(0, expected - booksDone, overdue);
  }
  if (behindDays > 0 || behindBooks > 0) {
    aheadDays = 0;
  }
  const achieved =
    phase === 'ended' &&
    (targetMinutes === null || minutes >= targetMinutes) &&
    (targetDays === null || readDays >= targetDays) &&
    booksDone >= booksTotal &&
    (targetMinutes !== null || targetDays !== null || booksTotal > 0);
  return {
    phase: phase,
    totalDays: totalDays,
    pastDays: pastDays,
    remainingDays: remainingDays,
    startsIn: phase === 'upcoming' ? readingDiffDays(today, plan.startDate) : 0,
    minutes: minutes,
    targetMinutes: targetMinutes,
    readDays: readDays,
    targetDays: targetDays,
    booksDone: booksDone,
    booksTotal: booksTotal,
    behindDays: Math.max(0, behindDays),
    behindBooks: behindBooks,
    aheadDays: aheadDays,
    achieved: achieved
  };
}

/** 进度一句话：“落后 2 天 · 落后 1 本”“超前 1 天”“按计划进行”。 */
export function readingPaceText(progress: ReadingPlanProgress): string {
  if (progress.phase === 'upcoming') {
    return `${progress.startsIn} 天后开始`;
  }
  if (progress.phase === 'ended') {
    return progress.achieved ? '已达成' : '已结束';
  }
  const parts: string[] = [];
  if (progress.behindDays > 0) {
    parts.push(`落后 ${progress.behindDays} 天`);
  }
  if (progress.behindBooks > 0) {
    parts.push(`落后 ${progress.behindBooks} 本`);
  }
  if (parts.length) {
    return parts.join(' · ');
  }
  return progress.aheadDays > 0 ? `超前 ${progress.aheadDays} 天` : '按计划进行';
}

export function readingPaceTone(progress: ReadingPlanProgress): ReadingPaceTone {
  if (progress.phase === 'ended') {
    return progress.achieved ? 'success' : 'muted';
  }
  if (progress.phase === 'upcoming') {
    return 'muted';
  }
  return progress.behindDays > 0 || progress.behindBooks > 0 ? 'warning' : 'success';
}

/** 百分比（0–100，取整），目标为 0 或空时为 0。 */
export function readingPercent(value: number, target: number | null): number {
  return target ? Math.max(0, Math.min(100, Math.round((value / target) * 100))) : 0;
}

// ---------- 书 ----------

/** 书最近读到的页码（取最新一条带页码的记录）。 */
export function readingLastPage(bookId: string, logs: ReadingLog[]): number | null {
  let best: ReadingLog | null = null;
  for (const log of logs) {
    if (log.bookId !== bookId || log.pageTo === null) {
      continue;
    }
    if (!best || log.readOn > best.readOn || (log.readOn === best.readOn && log.createdAt > best.createdAt)) {
      best = log;
    }
  }
  return best?.pageTo ?? null;
}

/** 按书名决定书脊色（同一本书在哪台设备上都一样）。 */
export function readingCoverTone(title: string): string {
  let hash = 0;
  let index = 0;
  while (index < title.length) {
    const codePoint = title.codePointAt(index) ?? 0;
    hash = (hash * 31 + codePoint) >>> 0;
    index += codePoint > 0xffff ? 2 : 1;
  }
  return READING_READER_COLORS[hash % READING_READER_COLORS.length];
}

/** 书名首字（封面占位）。 */
export function readingCoverGlyph(title: string): string {
  const codePoint = title.trim().codePointAt(0);
  return codePoint === undefined ? '书' : String.fromCodePoint(codePoint);
}

export const READING_BOOK_STATUS_ORDER: Record<string, number> = {
  'reading': 0, 'want': 1, 'finished': 2, 'abandoned': 3
};

/** 计时阅读的分钟数：向上取整，至少 1 分钟，最多 600。 */
export function readingTimerMinutes(elapsedMs: number): number {
  return Math.min(READING_MAX_MINUTES, Math.max(1, Math.ceil(elapsedMs / 60_000)));
}

/** “1 小时 5 分钟”。 */
export function readingFormatMinutes(minutes: number): string {
  if (minutes < 60) {
    return `${minutes} 分钟`;
  }
  const hours = Math.floor(minutes / 60);
  const rest = minutes % 60;
  return rest ? `${hours} 小时 ${rest} 分钟` : `${hours} 小时`;
}

/** 计时器显示 “mm:ss” 或 “h:mm:ss”。 */
export function readingFormatClock(elapsedMs: number): string {
  const total = Math.floor(elapsedMs / 1000);
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  return h ? `${h}:${pad(m)}:${pad(s)}` : `${pad(m)}:${pad(s)}`;
}

/** 读者年龄（只有出生年份时按今年减去出生年）。 */
export function readingAgeOf(birthYear: number | null, today: string): number | null {
  return birthYear ? Math.max(0, Number(today.slice(0, 4)) - birthYear) : null;
}

// 排序只依赖日期，避免在比较器中反复扫描全部记录和书架。
function planOrder(plan: ReadingPlan, today: string): number {
  return today < plan.startDate ? 1 : today > plan.endDate ? 2 : 0;
}

export function sortReadingPlans(plans: ReadingPlan[], _logs: ReadingLog[], _books: ReadingBook[],
  today: string): ReadingPlan[] {
  return plans.slice().sort((a: ReadingPlan, b: ReadingPlan): number =>
    planOrder(a, today) - planOrder(b, today) || b.startDate.localeCompare(a.startDate));
}

function bookOrder(status: BookStatus): number {
  return READING_STATUS_KEYS.includes(status) ? READING_BOOK_STATUS_ORDER[status] : READING_STATUS_KEYS.length;
}

export function sortReadingBooks(books: ReadingBook[]): ReadingBook[] {
  return books.slice().sort((a: ReadingBook, b: ReadingBook): number =>
    bookOrder(a.status) - bookOrder(b.status) || b.updatedAt.localeCompare(a.updatedAt));
}

export function validateReadingPlanRange(start: string, end: string): string | null {
  if (!isReadingDate(start) || !isReadingDate(end)) {
    return '日期格式无效';
  }
  if (end < start) {
    return '结束日期不能早于开始日期';
  }
  return readingDiffDays(start, end) + 1 > READING_MAX_PLAN_DAYS ? `计划最长 ${READING_MAX_PLAN_DAYS} 天` : null;
}

export function validateReadingLogDate(readOn: string, today: string): string | null {
  if (!isReadingDate(readOn) || !isReadingDate(today)) {
    return '日期格式无效';
  }
  const days = readingDiffDays(readOn, today);
  if (days < -1) {
    return '不能记录未来的阅读';
  }
  return days > READING_MAX_BACKFILL_DAYS ? `最多补记 ${READING_MAX_BACKFILL_DAYS} 天内的阅读` : null;
}

export function readingReminderDraft(request: ReadingDailyReminderRequest): RecurringDraft {
  if (request.description.trim() === '') {
    throw new Error('提醒内容不能为空');
  }
  if (!/^([01]\d|2[0-3]):[0-5]\d$/.test(request.time)) {
    throw new Error('提醒时间格式应为 HH:MM');
  }
  const draft = createDefaultRecurringDraft();
  draft.description = request.description.trim();
  draft.repeatMode = request.workdayOnly ? RepeatMode.WORKDAY : RepeatMode.DAILY;
  draft.intervalMinutes = 1440;
  draft.scheduleTime = request.time;
  draft.tagsText = READING_REMINDER_TAG;
  draft.endsOn = request.endsOn ?? '';
  draft.remainingCount = null;
  return draft;
}
