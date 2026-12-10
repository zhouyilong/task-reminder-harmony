import { ReminderAction, ReminderKind, TaskStatus, TimeSessionKind } from '../models/kinds';
import { SyncRecurringTaskRow, SyncReminderRecordRow, SyncTaskRow, SyncTimeSessionRow } from '../models/syncModels';
import { taskAnchorTime } from './due';
import { FocusRank, rankFocusByTask, sessionsBetween } from './focusStats';
import { isChinaWorkday } from './holidays';
import { tagsFromDb } from './normalize';
import { firstRecurringTriggerInRange, weekMondayOf } from './recurrence';
import { addDays, compareBusinessDateTime, formatDate, formatDateTime, formatTimeHM, parseBusinessDateTime } from './time';

export type ReviewScope = 'day' | 'week';

export interface ReviewPrefs {
  onFirstOpen: boolean;
  weekly: boolean;
  offworkTime: string;
  workdaysOnly: boolean;
}

export interface ReviewState {
  daily: string;
  weekly: string;
}

export interface ReviewRequest {
  scope: ReviewScope;
  key: string;
}

export const DEFAULT_REVIEW_PREFS: ReviewPrefs = { onFirstOpen: true, weekly: true, offworkTime: '', workdaysOnly: true };
export const REVIEW_STATE_KEY = 'review_state';
export const REVIEW_LIST_LIMIT = 8;

export interface ReviewPlanItem {
  key: string;
  time: string;
  title: string;
  kind: 'task' | 'recurring';
  task?: SyncTaskRow;
}

export interface ReviewDayBucket {
  date: string;
  completions: number;
}

export interface ReviewTagSummary {
  tag: string;
  total: number;
  handled: number;
  handledRate: number;
}

export interface ReviewFocusTop {
  title: string;
  seconds: number;
}

export interface ReviewBuildInput {
  now: Date;
  tasks: ReadonlyArray<SyncTaskRow>;
  recurringTasks: ReadonlyArray<SyncRecurringTaskRow>;
  records: ReadonlyArray<SyncReminderRecordRow>;
  sessions: ReadonlyArray<SyncTimeSessionRow>;
}

export interface ReviewData {
  scope: ReviewScope;
  start: string;
  end: string;
  completed: SyncTaskRow[];
  completedTotal: number;
  recurringDone: number;
  reminderTotal: number;
  handledRate: number | null;
  overdue: SyncTaskRow[];
  overdueTotal: number;
  plan: ReviewPlanItem[];
  planTotal: number;
  planLabel: string;
  focusSeconds: number;
  pomodoros: number;
  buckets: ReviewDayBucket[];
  topTags: ReviewTagSummary[];
  topFocus: ReviewFocusTop[];
}

function parseDay(key: string): Date | null {
  return typeof key === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(key) ?
    parseBusinessDateTime(key + 'T00:00:00') : null;
}

export function normalizeReviewPrefs(raw: Partial<ReviewPrefs> | null): ReviewPrefs {
  const clock = typeof raw?.offworkTime === 'string' ? raw.offworkTime.trim() : '';
  const parts = /^([01]?\d|2[0-3]):([0-5]\d)(?::[0-5]\d)?$/.exec(clock);
  return {
    onFirstOpen: raw?.onFirstOpen !== false,
    weekly: raw?.weekly !== false,
    offworkTime: parts === null ? '' : parts[1].padStart(2, '0') + ':' + parts[2],
    workdaysOnly: raw?.workdaysOnly !== false
  };
}

export function parseReviewState(raw: string | null): ReviewState {
  const state: ReviewState = { daily: '', weekly: '' };
  if (raw !== null) {
    try {
      const saved = JSON.parse(raw) as Partial<ReviewState> | null;
      if (typeof saved?.daily === 'string' && parseDay(saved.daily) !== null) {
        state.daily = saved.daily;
      }
      if (typeof saved?.weekly === 'string' && parseDay(saved.weekly) !== null) {
        state.weekly = saved.weekly;
      }
    } catch (error) {
      return state;
    }
  }
  return state;
}

export function advanceReviewState(state: ReviewState, scope: ReviewScope, key: string): ReviewState {
  if (parseDay(key) === null) {
    return state;
  }
  if (scope === 'day' && key > state.daily) {
    return { daily: key, weekly: state.weekly };
  }
  if (scope === 'week' && key > state.weekly) {
    return { daily: state.daily, weekly: key };
  }
  return state;
}

export function nextOffworkTrigger(prefs: ReviewPrefs, refDate: Date,
  isWorkdayFn: (date: Date) => boolean = isChinaWorkday): Date | null {
  const clock = normalizeReviewPrefs(prefs).offworkTime;
  if (clock === '') {
    return null;
  }
  for (let offset = 0; offset < 14; offset++) {
    const at = addDays(refDate, offset);
    at.setHours(Number(clock.slice(0, 2)), Number(clock.slice(3)), 0, 0);
    if (at.getTime() > refDate.getTime() && (!prefs.workdaysOnly || isWorkdayFn(at))) {
      return at;
    }
  }
  return null;
}

export function pendingReview(prefs: ReviewPrefs, state: ReviewState, refDate: Date,
  todayIsWorkday: boolean): ReviewRequest | null {
  const lastMonday = weekMondayOf(addDays(refDate, -7));
  if (prefs.weekly && state.weekly < lastMonday) {
    return { scope: 'week', key: lastMonday };
  }
  const today = formatDate(refDate);
  const clock = normalizeReviewPrefs(prefs).offworkTime;
  if (clock !== '' && (!prefs.workdaysOnly || todayIsWorkday) &&
    formatTimeHM(refDate) >= clock && state.daily < today) {
    return { scope: 'day', key: today };
  }
  const yesterday = formatDate(addDays(refDate, -1));
  return prefs.onFirstOpen && state.daily < yesterday ? { scope: 'day', key: yesterday } : null;
}

function monthDayWithWeekday(date: Date): string {
  return `${date.getMonth() + 1} 月 ${date.getDate()} 日 周${'日一二三四五六'.charAt(date.getDay())}`;
}

export function reviewTitle(request: ReviewRequest, refDate: Date): string {
  if (request.scope === 'week') {
    if (request.key === weekMondayOf(addDays(refDate, -7))) {
      return '上周回顾';
    }
    if (request.key === weekMondayOf(refDate)) {
      return '本周回顾';
    }
  } else {
    if (request.key === formatDate(refDate)) {
      return '今日回顾';
    }
    if (request.key === formatDate(addDays(refDate, -1))) {
      return '昨日回顾';
    }
  }
  const date = parseDay(request.key);
  return date === null ? '回顾' : monthDayWithWeekday(date) + (request.scope === 'week' ? ' 那一周' : ' 回顾');
}

export function reviewSubtitle(request: ReviewRequest): string {
  const date = parseDay(request.key);
  if (date === null) {
    return '';
  }
  return request.scope === 'day' ? monthDayWithWeekday(date) :
    `${request.key.slice(5).replace('-', '/')} - ${formatDate(addDays(date, 6)).slice(5).replace('-', '/')}`;
}

function planLabelOf(request: ReviewRequest, ref: Date): string {
  if (request.scope === 'week') {
    return request.key === weekMondayOf(addDays(ref, -7)) ? '本周要做什么' : '下周要做什么';
  }
  if (request.key === formatDate(ref)) {
    return '明天要做什么';
  }
  return request.key === formatDate(addDays(ref, -1)) ? '今天要做什么' : '接下来要做什么';
}

function inRange(value: string | null, start: string, end: string): boolean {
  return value !== null && compareBusinessDateTime(value, start) >= 0 && compareBusinessDateTime(value, end) <= 0;
}

export function buildReviewData(request: ReviewRequest, input: ReviewBuildInput): ReviewData {
  const first = parseDay(request.key) ?? input.now;
  const isWeek = request.scope === 'week';
  const last = addDays(first, isWeek ? 6 : 0);
  const start = formatDate(first);
  const end = formatDate(last);
  const from = start + 'T00:00:00';
  const to = end + 'T23:59:59.999999999';
  const planFrom = formatDate(addDays(last, 1)) + 'T00:00:00';
  const planTo = formatDate(addDays(last, isWeek ? 7 : 1)) + 'T23:59:59.999999999';
  const nowText = formatDateTime(input.now);
  const completed: SyncTaskRow[] = [];
  const overdue: SyncTaskRow[] = [];
  const plan: ReviewPlanItem[] = [];
  const taskTitles = new Map<string, string>();
  const taskTags = new Map<string, string[]>();
  const recurringTags = new Map<string, string[]>();
  const buckets = new Map<string, ReviewDayBucket>();
  if (isWeek) {
    for (let index = 0; index < 7; index++) {
      const date = formatDate(addDays(first, index));
      buckets.set(date, { date: date, completions: 0 });
    }
  }
  for (const task of input.tasks) {
    if (task.deletedAt) {
      continue;
    }
    taskTitles.set(task.id, task.description);
    taskTags.set(task.id, tagsFromDb(task.tags));
    if (task.status === TaskStatus.COMPLETED) {
      if (inRange(task.completedAt, from, to)) {
        completed.push(task);
        addCompletion(buckets, task.completedAt ?? '');
      }
      continue;
    }
    if (task.isNote === true) {
      continue;
    }
    const anchor = taskAnchorTime(task);
    if (anchor !== null && compareBusinessDateTime(anchor, null) > 0) {
      if (compareBusinessDateTime(anchor, nowText) < 0) {
        overdue.push(task);
      }
      if (inRange(anchor, planFrom, planTo)) {
        plan.push({ key: 'task-' + task.id, time: anchor, title: task.description, kind: 'task', task: task });
      }
    }
  }
  const previews = new Map<string, ReviewPlanItem>();
  for (const task of input.recurringTasks) {
    if (task.deletedAt) {
      continue;
    }
    recurringTags.set(task.id, tagsFromDb(task.tags));
    const preview = firstRecurringTriggerInRange(task, planFrom, planTo);
    const current = previews.get(task.id);
    if (preview !== null && (current === undefined || compareBusinessDateTime(preview, current.time) < 0)) {
      previews.set(task.id, { key: 'recurring-' + task.id, time: preview, title: task.description, kind: 'recurring' });
    }
  }
  for (const item of previews.values()) {
    plan.push(item);
  }
  completed.sort((a: SyncTaskRow, b: SyncTaskRow): number => compareBusinessDateTime(a.completedAt, b.completedAt));
  overdue.sort((a: SyncTaskRow, b: SyncTaskRow): number => compareBusinessDateTime(taskAnchorTime(a), taskAnchorTime(b)));
  plan.sort((a: ReviewPlanItem, b: ReviewPlanItem): number => compareBusinessDateTime(a.time, b.time));

  let reminderTotal = 0;
  let handled = 0;
  let recurringDone = 0;
  const tags = new Map<string, ReviewTagSummary>();
  for (const record of input.records) {
    if (record.deletedAt || !inRange(record.triggerTime, from, to)) {
      continue;
    }
    reminderTotal++;
    const completedReminder = record.action === ReminderAction.COMPLETED;
    const handledReminder = completedReminder || record.action === ReminderAction.DISMISSED;
    if (handledReminder) {
      handled++;
    }
    const recurring = record.type === ReminderKind.RECURRING;
    if (recurring && handledReminder) {
      recurringDone++;
    }
    if (recurring && completedReminder) {
      addCompletion(buckets, record.triggerTime);
    }
    const source = recurring ? recurringTags : taskTags;
    for (const tag of source.get(record.reminderId) ?? []) {
      const key = tag.toLowerCase();
      const initial: ReviewTagSummary = { tag: tag, total: 0, handled: 0, handledRate: 0 };
      const summary = tags.get(key) ?? initial;
      summary.total++;
      summary.handled += handledReminder ? 1 : 0;
      summary.handledRate = summary.handled / summary.total;
      tags.set(key, summary);
    }
  }
  const topTags = Array.from(tags.values()).sort((a: ReviewTagSummary, b: ReviewTagSummary): number =>
    b.total - a.total || a.tag.localeCompare(b.tag, 'zh-CN')).slice(0, 5);

  const sessions = sessionsBetween(input.sessions, from, to);
  let focusSeconds = 0;
  let pomodoros = 0;
  for (const session of sessions) {
    focusSeconds += Math.max(0, session.durationSeconds);
    if (session.kind === TimeSessionKind.POMODORO && session.completed) {
      pomodoros++;
    }
  }
  const topFocus = rankFocusByTask(sessions, taskTitles)
    .filter((rank: FocusRank): boolean => rank.taskId !== '').slice(0, 3)
    .map<ReviewFocusTop>((rank: FocusRank): ReviewFocusTop => ({ title: rank.description, seconds: rank.seconds }));

  return {
    scope: request.scope, start: start, end: end,
    completed: completed.slice(0, REVIEW_LIST_LIMIT), completedTotal: completed.length, recurringDone: recurringDone,
    reminderTotal: reminderTotal, handledRate: reminderTotal === 0 ? null : handled / reminderTotal,
    overdue: overdue.slice(0, REVIEW_LIST_LIMIT), overdueTotal: overdue.length,
    plan: plan.slice(0, REVIEW_LIST_LIMIT), planTotal: plan.length, planLabel: planLabelOf(request, input.now),
    focusSeconds: focusSeconds, pomodoros: pomodoros, buckets: Array.from(buckets.values()),
    topTags: topTags, topFocus: topFocus
  };
}

function addCompletion(buckets: Map<string, ReviewDayBucket>, time: string): void {
  const bucket = buckets.get(time.trim().slice(0, 10));
  if (bucket !== undefined) {
    bucket.completions++;
  }
}

export function isReviewEmpty(data: ReviewData): boolean {
  return data.completedTotal === 0 && data.recurringDone === 0 && data.overdueTotal === 0 &&
    data.planTotal === 0 && data.focusSeconds === 0;
}
