import { MAX_AGENT_REMINDER_SLOTS, MIN_REMINDER_NOTIFICATION_ID } from '../../common/constants';
import { daysUntil } from '../../common/countdown';
import { computeReminderPoints, reminderOffsetsFromDb } from '../../common/due';
import {
  buildDoneMap,
  familyRecordId,
  familyReminderPoints,
  isCompletionDone,
  isFamilyEntryMine
} from '../../common/familyRules';
import { isChinaWorkday } from '../../common/holidays';
import { buildTargetUri } from '../../common/notificationTarget';
import { nextOffworkTrigger, ReviewPrefs, ReviewState } from '../../common/review';
import {
  computeRecurringAdvanceTrigger, effectiveRecurringTrigger, formatRecurringAnniversary, isQuietTime, regularReminderWindow
} from '../../common/recurrence';
import { addDays, compareBusinessDateTime, formatDate, formatDateTime, now, parseBusinessDateTime } from '../../common/time';
import { FamilyBoardData } from '../../models/familyModels';
import { isKnownRepeatMode, parseRepeatMode, TaskStatus } from '../../models/kinds';
import { cloneRecurringRow, SyncRecurringTaskRow, SyncTaskRow } from '../../models/syncModels';

export const OFFWORK_REVIEW_KEY = 'review:offwork';
export { MIN_REMINDER_NOTIFICATION_ID } from '../../common/constants';
const MAX_REMINDER_NOTIFICATION_ID = 2147483646;
const REMINDER_NOTIFICATION_ID_COUNT = MAX_REMINDER_NOTIFICATION_ID - MIN_REMINDER_NOTIFICATION_ID + 1;
const MAX_FOREGROUND_DELAY_MS = 60000;

export interface ReminderPlan {
  key: string;
  triggerAt: string;
  date: Date;
  title: string;
  content: string;
}

export interface ReminderPlanTarget {
  id: string;
  recurring: boolean;
  advance: boolean;
  offset: number | null;
}

export interface FamilyReminderPlanTarget {
  spaceId: string;
  entryId: string;
  occurrence: string;
  triggerAt: string;
}

export function parseFamilyReminderPlanKey(key: string): FamilyReminderPlanTarget | null {
  if (!key.startsWith('family:')) {
    return null;
  }
  const body = key.slice(7);
  const atIndex = body.lastIndexOf('@');
  if (atIndex <= 0) {
    return null;
  }
  const triggerAt = body.slice(atIndex + 1);
  const parts = body.slice(0, atIndex).split('|');
  if (parts.length !== 3 || parts[0].length === 0 || parts[1].length === 0 || parts[2].length === 0) {
    return null;
  }
  return { spaceId: parts[0], entryId: parts[1], occurrence: parts[2], triggerAt: triggerAt };
}

export function buildFamilyReminderPlans(boards: ReadonlyArray<FamilyBoardData>, userId: string,
  mutedSpaceIds: ReadonlyArray<string>, ref: Date, limit: number = MAX_AGENT_REMINDER_SLOTS,
  recordedIds?: Set<string>, quietStart: string = '', quietEnd: string = ''): ReminderPlan[] {
  if (userId.length === 0 || limit <= 0) {
    return [];
  }
  const horizonEnd = addDays(ref, 14);
  const out: ReminderPlan[] = [];
  for (const board of boards) {
    if (mutedSpaceIds.includes(board.spaceId)) {
      continue;
    }
    const doneMap = buildDoneMap(board.completions);
    for (const entry of board.entries) {
      if (entry.deletedAt !== null || entry.reminders.length === 0 || !isFamilyEntryMine(board, entry, userId)) {
        continue;
      }
      for (const point of familyReminderPoints(entry, ref, horizonEnd)) {
        if (point.at.getTime() <= ref.getTime()) {
          continue;
        }
        if (isCompletionDone(doneMap, entry.id, point.occurrence.key)) {
          continue;
        }
        if (quietStart.length > 0 && quietEnd.length > 0 && isQuietTime(quietStart, quietEnd, point.at)) {
          continue;
        }
        const recId = familyRecordId(userId, entry.id, point.occurrence.key, point.atText);
        if (recordedIds !== undefined && recordedIds.has(recId)) {
          continue;
        }
        const kindLabel = entry.kind === 'todo' ? '家庭待办' : '家庭日程';
        const title = board.spaceName.length > 0 ? `${kindLabel} · ${board.spaceName}` : kindLabel;
        const loc = entry.location.trim().length > 0 ? ` · ${entry.location.trim()}` : '';
        out.push({
          key: `family:${board.spaceId}|${entry.id}|${point.occurrence.key}@${point.atText}`,
          triggerAt: point.atText,
          date: point.at,
          title: title,
          content: (entry.title.trim() + loc).slice(0, 256)
        });
      }
    }
  }
  out.sort((a: ReminderPlan, b: ReminderPlan): number =>
    a.date.getTime() - b.date.getTime() || a.key.localeCompare(b.key));
  return out.slice(0, limit);
}

export function parseReminderPlanTarget(key: string): ReminderPlanTarget | null {
  if (key.startsWith('task:')) {
    const suffix = /@(\d+)$/.exec(key);
    return {
      id: suffix === null ? key.slice(5) : key.slice(5, suffix.index),
      recurring: false, advance: false, offset: suffix === null ? null : Number(suffix[1])
    };
  }
  if (key.startsWith('recurring:')) {
    const advance = key.endsWith('#advance');
    const id = key.slice(10, advance ? -8 : key.length).replace(/@\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$/, '');
    return { id: id, recurring: true, advance: advance, offset: null };
  }
  return null;
}

export function reminderPlanTargetUri(key: string): string | undefined {
  const familyTarget = parseFamilyReminderPlanKey(key);
  if (familyTarget !== null) {
    return buildTargetUri({
      kind: 'family',
      id: `${familyTarget.spaceId}|${familyTarget.entryId}|${familyTarget.occurrence}`
    });
  }
  const target = parseReminderPlanTarget(key);
  return target === null ? undefined : buildTargetUri({ kind: target.recurring ? 'recurring' : 'task', id: target.id });
}

function pushPlan(plans: ReminderPlan[], key: string, triggerAt: string | null, title: string, content: string): void {
  const date = parseBusinessDateTime(triggerAt);
  if (date !== null && triggerAt !== null) {
    plans.push({ key: key, triggerAt: triggerAt, date: date, title: title, content: content });
  }
}

export function taskReminderPlans(task: SyncTaskRow): ReminderPlan[] {
  const plans: ReminderPlan[] = [];
  if (task.deletedAt !== null || task.status !== TaskStatus.PENDING) {
    return plans;
  }
  const key = 'task:' + task.id;
  const offsets = reminderOffsetsFromDb(task.reminderOffsets);
  const points = computeReminderPoints(task.dueAt, offsets);
  if (points.length < 2) {
    pushPlan(plans, key, task.reminderTime, '待办提醒', task.description);
    return plans;
  }
  for (let index = 0; index < points.length; index++) {
    const title = '待办提醒（第 ' + (index + 1).toString() + '/' + points.length.toString() + ' 次）';
    pushPlan(plans, key + '@' + offsets[index].toString(), points[index], title, task.description);
  }
  return plans;
}

export function pendingTaskReminderCursor(task: SyncTaskRow, ref: Date = now()): string | null {
  const offsets = reminderOffsetsFromDb(task.reminderOffsets);
  const points = computeReminderPoints(task.dueAt, offsets);
  if (points.length < 2 || task.status !== TaskStatus.PENDING || task.deletedAt !== null) {
    return null;
  }
  const current = parseBusinessDateTime(task.reminderTime);
  if (current !== null && current.getTime() > ref.getTime() &&
    points.some((point: string): boolean => compareBusinessDateTime(point, task.reminderTime) === 0)) {
    return null;
  }
  return points.find((point: string): boolean => (parseBusinessDateTime(point)?.getTime() ?? 0) > ref.getTime()) ?? null;
}

export function recurringReminderPlans(row: SyncRecurringTaskRow, ref: Date = now()): ReminderPlan[] {
  const plans: ReminderPlan[] = [];
  if (row.status !== TaskStatus.PENDING || row.isPaused || row.deletedAt !== null) {
    return plans;
  }
  const key = 'recurring:' + row.id;
  const trigger = effectiveRecurringTrigger(row);
  if (trigger !== null) {
    const anniversary = formatRecurringAnniversary(row, trigger);
    const suffix = anniversary === '' ? '' : '（' + anniversary + '）';
    pushPlan(plans, key, trigger, '循环提醒', row.description.trim().slice(0, 256 - suffix.length) + suffix);
  }
  const advance = computeRecurringAdvanceTrigger(row, ref);
  const advanceDate = parseBusinessDateTime(advance);
  if (advance !== null && advanceDate !== null) {
    const days = daysUntil(row.nextTrigger, advanceDate);
    const anniversary = formatRecurringAnniversary(row);
    const suffix = anniversary === '' ? '' : '（' + anniversary + '）';
    const header = '还有 ' + (days ?? 0).toString() + ' 天 · ' + row.nextTrigger.slice(0, 10) + ' · ';
    const description = row.description.trim().slice(0, 256 - header.length - suffix.length);
    pushPlan(plans, key + '#advance', advance, '提前提醒', header + description + suffix);
  }
  return plans;
}

// 同一条规则可以同时占用多个系统槽位。以实际触发时刻标识，每次补排和桌面推进后仍可复用。
export function projectedRecurringPlans(row: SyncRecurringTaskRow, ref: Date,
  limit: number = MAX_AGENT_REMINDER_SLOTS, quietStart: string = '', quietEnd: string = ''): ReminderPlan[] {
  if (row.status !== TaskStatus.PENDING || row.isPaused || row.deletedAt !== null ||
    !isKnownRepeatMode(parseRepeatMode(row.repeatMode)) || limit <= 0) {
    return [];
  }
  const projected = cloneRecurringRow(row);
  projected.tempTrigger = null;
  projected.tempReplaces = null;
  const plans = new Map<string, ReminderPlan>();
  const prefix = 'recurring:' + row.id + '@';
  const temporary = parseBusinessDateTime(row.tempTrigger);
  if (temporary !== null && row.tempTrigger !== null && temporary.getTime() > ref.getTime() &&
    !isQuietTime(quietStart, quietEnd, temporary)) {
    const anniversary = formatRecurringAnniversary(row, row.tempTrigger);
    const suffix = anniversary === '' ? '' : '（' + anniversary + '）';
    const key = prefix + formatDateTime(temporary);
    plans.set(key, { key: key, date: temporary, triggerAt: row.tempTrigger, title: '循环提醒',
      content: row.description.trim().slice(0, 256 - suffix.length) + suffix });
  }
  for (const next of regularReminderWindow(row, ref, limit, quietStart, quietEnd)) {
    projected.nextTrigger = next;
    for (const plan of recurringReminderPlans(projected, ref)) {
      if (plan.date.getTime() > ref.getTime()) {
        plan.key = prefix + formatDateTime(plan.date) + (plan.key.endsWith('#advance') ? '#advance' : '');
        plans.set(plan.key, plan);
      }
    }
  }
  return Array.from(plans.values()).sort((a: ReminderPlan, b: ReminderPlan) => a.date.getTime() - b.date.getTime())
    .slice(0, limit);
}

export function currentRecurringOccurrence(row: SyncRecurringTaskRow, plan: ReminderPlan): ReminderPlan | null {
  const before = new Date(plan.date.getTime() - 1);
  return findReminderOccurrence(projectedRecurringPlans(row, before, 2), plan);
}

export function offworkReviewPlan(prefs: ReviewPrefs, state: ReviewState, refDate: Date): ReminderPlan | null {
  const lastDay = formatDate(addDays(refDate, 13));
  let at = nextOffworkTrigger(prefs, refDate, isChinaWorkday);
  while (at !== null && formatDate(at) <= state.daily && formatDate(at) <= lastDay) {
    at = nextOffworkTrigger(prefs, at, isChinaWorkday);
  }
  if (at === null || formatDate(at) > lastDay) {
    return null;
  }
  return {
    key: OFFWORK_REVIEW_KEY, triggerAt: formatDateTime(at), date: at,
    title: '今日回顾', content: '辛苦了，来看看今天的完成情况与明日安排吧'
  };
}

export function findReminderOccurrence(plans: ReminderPlan[], target: ReminderPlan): ReminderPlan | null {
  return plans.find((plan: ReminderPlan): boolean =>
    plan.key === target.key && compareBusinessDateTime(plan.triggerAt, target.triggerAt) === 0) ?? null;
}

export class ReminderNotificationIds {
  private readonly byKey = new Map<string, number>();
  private readonly used = new Set<number>();

  forKey(key: string): number {
    const existing = this.byKey.get(key);
    if (existing !== undefined) {
      return existing;
    }
    let hash = 2166136261;
    for (let index = 0; index < key.length; index++) {
      hash = Math.imul(hash ^ key.charCodeAt(index), 16777619) >>> 0;
    }
    let id = MIN_REMINDER_NOTIFICATION_ID + hash % REMINDER_NOTIFICATION_ID_COUNT;
    while (this.used.has(id)) {
      id = id === MAX_REMINDER_NOTIFICATION_ID ? MIN_REMINDER_NOTIFICATION_ID : id + 1;
    }
    this.byKey.set(key, id);
    this.used.add(id);
    return id;
  }
}

export function reminderOccurrenceKey(plan: ReminderPlan): string {
  return plan.key + '@' + plan.triggerAt;
}

export function isForegroundReminderDue(plan: ReminderPlan, currentTime: number, fired: Set<string>): boolean {
  return plan.date.getTime() <= currentTime && !fired.has(reminderOccurrenceKey(plan));
}

export function foregroundReminderDelay(plan: ReminderPlan, currentTime: number): number {
  return Math.min(MAX_FOREGROUND_DELAY_MS, Math.max(0, plan.date.getTime() - currentTime));
}
