import { SyncTaskRow } from '../models/syncModels';
import { MAX_REMINDER_OFFSET_MINUTES, MAX_REMINDER_OFFSETS_BYTES, MAX_REMINDER_POINTS } from './constants';
import { utf8Length } from './jsonFields';
import { addMinutes, compareBusinessDateTime, formatDateTime, now, parseBusinessDateTime } from './time';

export interface LeadOption {
  value: number;
  label: string;
}

export const NO_REMINDER: number = -1;
export const LEAD_OPTIONS: LeadOption[] = [
  { value: 0, label: '准时提醒' },
  { value: 5, label: '提前 5 分钟' },
  { value: 15, label: '提前 15 分钟' },
  { value: 30, label: '提前 30 分钟' },
  { value: 60, label: '提前 1 小时' },
  { value: 1440, label: '提前 1 天' },
  { value: NO_REMINDER, label: '不提醒' }
];
export const MULTI_LEAD_OPTIONS: LeadOption[] = LEAD_OPTIONS.filter((option: LeadOption): boolean => option.value >= 0);

export function normalizeReminderOffsets(offsets: ReadonlyArray<number>): number[] {
  const valid = new Set<number>();
  for (const value of offsets) {
    if (Number.isInteger(value) && value >= 0 && value <= MAX_REMINDER_OFFSET_MINUTES) {
      valid.add(value);
    }
  }
  return Array.from(valid).sort((a: number, b: number): number => b - a).slice(0, MAX_REMINDER_POINTS);
}

export function reminderOffsetsToDb(offsets: ReadonlyArray<number> | null | undefined): string | null {
  const normalized = normalizeReminderOffsets(offsets ?? []);
  return normalized.length < 2 ? null : JSON.stringify(normalized);
}

export function reminderOffsetsFromDb(raw: string | null | undefined): number[] {
  if (raw === null || raw === undefined || utf8Length(raw) > MAX_REMINDER_OFFSETS_BYTES) {
    return [];
  }
  try {
    const parsed = JSON.parse(raw) as number[];
    if (Array.isArray(parsed)) {
      const offsets = normalizeReminderOffsets(parsed);
      return offsets.length < 2 ? [] : offsets;
    }
  } catch {
    return [];
  }
  return [];
}

export function formatLead(minutes: number): string {
  if (minutes <= 0) {
    return '准时';
  }
  if (minutes % 1440 === 0) {
    return `提前 ${minutes / 1440} 天`;
  }
  if (minutes % 60 === 0) {
    return `提前 ${minutes / 60} 小时`;
  }
  return `提前 ${minutes} 分钟`;
}

export function formatReminderOffsets(dueAt: string | null, rawOffsets: string | null | undefined): string {
  return parseBusinessDateTime(dueAt) === null ? '' : reminderOffsetsFromDb(rawOffsets).map<string>(formatLead).join('、');
}

export function computeReminderPoints(dueAt: string | null, offsets: ReadonlyArray<number>): string[] {
  const local = dueAt?.trim() ?? '';
  if (parseBusinessDateTime(local) === null) {
    return [];
  }
  // 同步协议的截止时间没有时区，按桌面 Rust 调度器的日历钟点减去提前量。
  // UTC 此处只用于算术，避免夏令时切换时多个提醒点乱序。
  const seconds = local.length === 16 ? local + ':00' : local.slice(0, 19);
  const due = new Date(seconds + 'Z');
  const points: string[] = [];
  for (const offset of normalizeReminderOffsets(offsets)) {
    const shifted = addMinutes(due, -offset);
    if (shifted.getUTCFullYear() < 0) {
      return [];
    }
    points.push(shifted.toISOString().slice(0, 19));
  }
  return points;
}

export function nextReminderCursor(dueAt: string | null, offsets: ReadonlyArray<number>, ref: Date = now()):
  string | null {
  const points = computeReminderPoints(dueAt, offsets);
  if (points.length < 2) {
    return null;
  }
  const next = points.find((point: string): boolean => (parseBusinessDateTime(point)?.getTime() ?? 0) > ref.getTime());
  return next ?? points[points.length - 1];
}

export function computeSingleReminderTime(dueAt: string | null, leadMinutes: number): string | null {
  const due = parseBusinessDateTime(dueAt);
  if (due === null || !Number.isFinite(leadMinutes) || leadMinutes < 0) {
    return null;
  }
  const reminder = addMinutes(due, -leadMinutes);
  return Number.isFinite(reminder.getTime()) ? formatDateTime(reminder) : null;
}

export function inferSingleLeadMinutes(dueAt: string | null, reminderTime: string | null): number | null {
  if (reminderTime === null || reminderTime === '') {
    return NO_REMINDER;
  }
  const due = parseBusinessDateTime(dueAt);
  const reminder = parseBusinessDateTime(reminderTime);
  if (due === null || reminder === null) {
    return null;
  }
  const lead = Math.round((due.getTime() - reminder.getTime()) / 60000);
  return MULTI_LEAD_OPTIONS.some((option: LeadOption): boolean => option.value === lead) ? lead : null;
}

export function reminderPointIndexLabel(dueAt: string | null, rawOffsets: string | null | undefined,
  triggerAt: string): string {
  const points = computeReminderPoints(dueAt, reminderOffsetsFromDb(rawOffsets));
  const index = points.findIndex((point: string): boolean => compareBusinessDateTime(point, triggerAt) === 0);
  return index < 0 ? '' : `第 ${index + 1}/${points.length} 次`;
}

export function taskAnchorTime(task: SyncTaskRow): string | null {
  return task.dueAt || task.reminderTime || null;
}
