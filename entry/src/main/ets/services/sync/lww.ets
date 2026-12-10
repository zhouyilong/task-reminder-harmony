import { compareBusinessDateTime } from '../../common/time';
import {
  cloneRecurringRow, cloneTaskRow, SyncRecurringTaskRow, SyncReminderRecordRow, SyncTaskRow, SyncTimeSessionRow
} from '../../models/syncModels';

type BusinessTime = string | null | undefined;

const FLOAT_TOLERANCE: number = 1e-6;

// 保留原始时间字符串，使比较不受时区、夏令时或 Date 毫秒精度影响。
export function effectiveCompareTime(updatedAt: BusinessTime, deletedAt: BusinessTime,
  fallback: BusinessTime): string | null {
  const latest = compareBusinessDateTime(updatedAt, deletedAt) >= 0 ? updatedAt : deletedAt;
  if (latest != null && compareBusinessDateTime(latest, null) > 0) {
    return latest;
  }
  return fallback != null && compareBusinessDateTime(fallback, null) > 0 ? fallback : null;
}

export function isIncomingNewer(existing: BusinessTime, incoming: BusinessTime): boolean {
  return compareBusinessDateTime(incoming, existing) > 0;
}

export function hasApplicableRemoteChanges(comparison: number, sameContent: boolean): boolean {
  return !sameContent && comparison >= 0;
}

export function shouldApplyRemoteDecision(comparison: number, existingRevision: string | null,
  pending: string | null, rejectedRevision?: string): boolean {
  if (comparison !== 0) {
    return comparison > 0;
  }
  if (rejectedRevision === undefined) {
    return pending === null;
  }
  return rejectedRevision === existingRevision && pending === rejectedRevision;
}

export function shouldOverwriteTask(existing: SyncTaskRow | null | undefined,
  incoming: SyncTaskRow): boolean {
  return existing == null || isIncomingNewer(
    effectiveCompareTime(existing.updatedAt, existing.deletedAt, existing.createdAt),
    effectiveCompareTime(incoming.updatedAt, incoming.deletedAt, incoming.createdAt));
}

export function shouldOverwriteRecurring(existing: SyncRecurringTaskRow | null | undefined,
  incoming: SyncRecurringTaskRow): boolean {
  return existing == null || isIncomingNewer(
    effectiveCompareTime(existing.updatedAt, existing.deletedAt, existing.createdAt),
    effectiveCompareTime(incoming.updatedAt, incoming.deletedAt, incoming.createdAt));
}

export function shouldOverwriteRecord(existing: SyncReminderRecordRow | null | undefined,
  incoming: SyncReminderRecordRow): boolean {
  return existing == null || isIncomingNewer(
    effectiveCompareTime(existing.updatedAt, existing.deletedAt, existing.triggerTime),
    effectiveCompareTime(incoming.updatedAt, incoming.deletedAt, incoming.triggerTime));
}

function sameNumber(a: number | null, b: number | null): boolean {
  return a === b || (a !== null && b !== null && Math.abs(a - b) <= FLOAT_TOLERANCE);
}

export function inheritAbsentTask(existing: SyncTaskRow, incoming: SyncTaskRow): SyncTaskRow {
  if (incoming.reminderOffsets !== undefined && incoming.isNote !== undefined) {
    return incoming;
  }
  const effective = cloneTaskRow(incoming);
  effective.reminderOffsets = incoming.reminderOffsets === undefined ? existing.reminderOffsets : incoming.reminderOffsets;
  effective.isNote = incoming.isNote === undefined ? existing.isNote : incoming.isNote;
  return effective;
}

export function inheritAbsentRecurring(existing: SyncRecurringTaskRow, incoming: SyncRecurringTaskRow): SyncRecurringTaskRow {
  if (incoming.repeatOptions !== undefined) {
    return incoming;
  }
  const effective = cloneRecurringRow(incoming);
  effective.repeatOptions = existing.repeatOptions;
  return effective;
}

export function taskContentEqual(a: SyncTaskRow, b: SyncTaskRow): boolean {
  return a.id === b.id &&
    a.description === b.description &&
    a.type === b.type &&
    a.status === b.status &&
    a.createdAt === b.createdAt &&
    a.completedAt === b.completedAt &&
    a.reminderTime === b.reminderTime &&
    a.updatedAt === b.updatedAt &&
    a.deletedAt === b.deletedAt &&
    a.stickyContent === b.stickyContent &&
    sameNumber(a.stickyPosX, b.stickyPosX) &&
    sameNumber(a.stickyPosY, b.stickyPosY) &&
    a.stickyIsOpen === b.stickyIsOpen &&
    sameNumber(a.stickyWidth, b.stickyWidth) &&
    sameNumber(a.stickyHeight, b.stickyHeight) &&
    a.tags === b.tags &&
    a.priority === b.priority &&
    a.dueAt === b.dueAt &&
    a.stickyColor === b.stickyColor &&
    sameNumber(a.sortOrder, b.sortOrder) &&
    a.project === b.project &&
    a.urgent === b.urgent &&
    (a.reminderOffsets ?? null) === (b.reminderOffsets ?? null) &&
    (a.isNote === true) === (b.isNote === true);
}

export function recurringContentEqual(a: SyncRecurringTaskRow, b: SyncRecurringTaskRow): boolean {
  return a.id === b.id &&
    a.description === b.description &&
    a.type === b.type &&
    a.status === b.status &&
    a.createdAt === b.createdAt &&
    a.completedAt === b.completedAt &&
    a.intervalMinutes === b.intervalMinutes &&
    a.lastTriggered === b.lastTriggered &&
    a.nextTrigger === b.nextTrigger &&
    a.isPaused === b.isPaused &&
    a.startTime === b.startTime &&
    a.endTime === b.endTime &&
    a.updatedAt === b.updatedAt &&
    a.deletedAt === b.deletedAt &&
    a.repeatMode === b.repeatMode &&
    a.scheduleTime === b.scheduleTime &&
    a.scheduleWeekday === b.scheduleWeekday &&
    a.scheduleDay === b.scheduleDay &&
    a.cronExpression === b.cronExpression &&
    a.scheduleWeekdays === b.scheduleWeekdays &&
    a.tags === b.tags &&
    a.endsOn === b.endsOn &&
    a.remainingCount === b.remainingCount &&
    a.tempTrigger === b.tempTrigger &&
    a.tempReplaces === b.tempReplaces &&
    (a.repeatOptions ?? null) === (b.repeatOptions ?? null);
}

export function recordContentEqual(a: SyncReminderRecordRow, b: SyncReminderRecordRow): boolean {
  return a.id === b.id &&
    a.reminderId === b.reminderId &&
    a.description === b.description &&
    a.type === b.type &&
    a.triggerTime === b.triggerTime &&
    a.closeTime === b.closeTime &&
    a.action === b.action &&
    a.updatedAt === b.updatedAt &&
    a.deletedAt === b.deletedAt;
}

export function shouldOverwriteTimeSession(existing: SyncTimeSessionRow | null | undefined,
  incoming: SyncTimeSessionRow): boolean {
  return existing == null || isIncomingNewer(
    effectiveCompareTime(existing.updatedAt, existing.deletedAt, existing.startedAt),
    effectiveCompareTime(incoming.updatedAt, incoming.deletedAt, incoming.startedAt));
}

export function timeSessionContentEqual(a: SyncTimeSessionRow, b: SyncTimeSessionRow): boolean {
  return a.id === b.id && a.taskId === b.taskId && a.description === b.description && a.kind === b.kind &&
    a.startedAt === b.startedAt && a.endedAt === b.endedAt && a.durationSeconds === b.durationSeconds &&
    a.plannedSeconds === b.plannedSeconds && a.completed === b.completed && a.updatedAt === b.updatedAt &&
    a.deletedAt === b.deletedAt;
}
