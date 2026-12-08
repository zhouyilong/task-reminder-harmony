import { TimeSessionKind } from '../models/kinds';
import { SyncTimeSessionRow } from '../models/syncModels';
import { addDays, compareBusinessDateTime, formatDate, now } from './time';

export interface FocusRank {
  taskId: string;
  description: string;
  seconds: number;
  count: number;
}

export interface FocusDayBucket {
  date: string;
  seconds: number;
}

export interface FocusSummary {
  todaySeconds: number;
  todayPomodoros: number;
  weekSeconds: number;
  weekRanks: FocusRank[];
  weekDays: FocusDayBucket[];
}

export function formatFocusDuration(seconds: number): string {
  const minutes = Number.isFinite(seconds) ? Math.floor(Math.max(0, seconds) / 60) : 0;
  if (minutes === 0) {
    return '不到 1 分钟';
  }
  const hours = Math.floor(minutes / 60);
  if (hours === 0) {
    return `${minutes} 分钟`;
  }
  const rest = minutes % 60;
  return rest === 0 ? `${hours} 小时` : `${hours} 小时 ${rest} 分`;
}

export function focusSecondsByTask(sessions: ReadonlyArray<SyncTimeSessionRow>): Map<string, number> {
  const totals = new Map<string, number>();
  for (const session of sessions) {
    if (session.taskId && !session.deletedAt) {
      const previous = totals.get(session.taskId) ?? 0;
      totals.set(session.taskId, previous + Math.max(0, session.durationSeconds));
    }
  }
  return totals;
}

export function sessionsBetween(sessions: ReadonlyArray<SyncTimeSessionRow>, start: string,
  end: string): SyncTimeSessionRow[] {
  return sessions.filter((row: SyncTimeSessionRow): boolean => !row.deletedAt &&
    compareBusinessDateTime(row.startedAt, start) >= 0 && compareBusinessDateTime(row.startedAt, end) <= 0);
}

export function rankFocusByTask(sessions: ReadonlyArray<SyncTimeSessionRow>,
  taskTitles: ReadonlyMap<string, string> = new Map<string, string>()): FocusRank[] {
  const ranks = new Map<string, FocusRank>();
  for (const session of sessions) {
    if (session.deletedAt) {
      continue;
    }
    const id = session.taskId ?? '';
    const initial: FocusRank = {
      taskId: id, description: id === '' ? '未关联任务' : taskTitles.get(id) ?? session.description, seconds: 0, count: 0
    };
    const rank = ranks.get(id) ?? initial;
    rank.seconds += Math.max(0, session.durationSeconds);
    rank.count++;
    ranks.set(id, rank);
  }
  return Array.from(ranks.values()).sort((a: FocusRank, b: FocusRank): number =>
    b.seconds - a.seconds || a.description.localeCompare(b.description, 'zh-CN'));
}

export function summarizeFocus(sessions: ReadonlyArray<SyncTimeSessionRow>,
  taskTitles: ReadonlyMap<string, string> = new Map<string, string>(), refDate: Date = now()): FocusSummary {
  const today = formatDate(refDate);
  const monday = addDays(refDate, -((refDate.getDay() + 6) % 7));
  const sunday = addDays(monday, 6);
  const week = sessionsBetween(sessions, formatDate(monday) + 'T00:00:00', formatDate(sunday) + 'T23:59:59.999999999');
  const weekDays: FocusDayBucket[] = [];
  const secondsByDate = new Map<string, number>();
  let weekSeconds = 0;
  let todayPomodoros = 0;
  for (const session of week) {
    const date = session.startedAt.trim().slice(0, 10);
    const seconds = Math.max(0, session.durationSeconds);
    secondsByDate.set(date, (secondsByDate.get(date) ?? 0) + seconds);
    weekSeconds += seconds;
    if (date === today && session.kind === TimeSessionKind.POMODORO && session.completed) {
      todayPomodoros++;
    }
  }
  for (let index = 0; index < 7; index++) {
    const date = formatDate(addDays(monday, index));
    weekDays.push({ date: date, seconds: secondsByDate.get(date) ?? 0 });
  }
  return {
    todaySeconds: secondsByDate.get(today) ?? 0, todayPomodoros: todayPomodoros, weekSeconds: weekSeconds,
    weekRanks: rankFocusByTask(week, taskTitles), weekDays: weekDays
  };
}
