import { isKnownRepeatMode, parseRepeatMode, RepeatMode, RepeatModeValue } from '../models/kinds';
import { SyncRecurringTaskRow } from '../models/syncModels';
import { addDays, addMinutes, compareBusinessDateTime, formatDate, formatDateTime, now, parseBusinessDateTime } from './time';

const WEEKDAY_LABELS: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
const CRON_WEEKDAYS: string[] = ['SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT'];
const CRON_MONTHS: string[] = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];

// 与桌面端 holidays-cn.json 内置日期同步。未覆盖的年份按周一至周五计算。
interface HolidayRange {
  start: string;
  end: string;
}

const HOLIDAYS: HolidayRange[] = [
  { start: '2025-01-01', end: '2025-01-01' },
  { start: '2025-01-28', end: '2025-02-04' },
  { start: '2025-04-04', end: '2025-04-06' },
  { start: '2025-05-01', end: '2025-05-05' },
  { start: '2025-05-31', end: '2025-06-02' },
  { start: '2025-10-01', end: '2025-10-08' },
  { start: '2026-01-01', end: '2026-01-03' },
  { start: '2026-02-15', end: '2026-02-23' },
  { start: '2026-04-04', end: '2026-04-06' },
  { start: '2026-05-01', end: '2026-05-05' },
  { start: '2026-06-19', end: '2026-06-21' },
  { start: '2026-09-25', end: '2026-09-27' },
  { start: '2026-10-01', end: '2026-10-07' }
];

const MAKEUP_WORKDAYS: string[] = [
  '2025-01-26', '2025-02-08', '2025-04-27', '2025-09-28', '2025-10-11',
  '2026-01-04', '2026-02-14', '2026-02-28', '2026-05-09', '2026-09-20', '2026-10-10'
];

export function describeRepeatMode(value: RepeatModeValue): string {
  switch (parseRepeatMode(value)) {
    case RepeatMode.INTERVAL_RANGE: return '区间间隔';
    case RepeatMode.DAILY: return '每天固定时间';
    case RepeatMode.WEEKLY: return '每周固定时间';
    case RepeatMode.MONTHLY: return '每月固定时间';
    case RepeatMode.WORKDAY: return '法定工作日';
    case RepeatMode.MONTHLY_LAST_DAY: return '每月最后一天';
    case RepeatMode.MONTHLY_LAST_WORKDAY: return '每月最后一个工作日';
    case RepeatMode.CRON: return 'Cron 表达式';
    default: return `需升级（${value}）`;
  }
}

export function weekdaysToMask(weekdays: ReadonlyArray<number>): number {
  let mask = 0;
  for (const weekday of weekdays) {
    if (Number.isInteger(weekday) && weekday >= 1 && weekday <= 7) {
      mask |= 1 << (weekday - 1);
    }
  }
  return mask;
}

export function weekdayMaskToLabels(mask: number): string[] {
  const labels: string[] = [];
  for (let index = 0; index < WEEKDAY_LABELS.length; index++) {
    if ((mask & (1 << index)) !== 0) {
      labels.push(WEEKDAY_LABELS[index]);
    }
  }
  return labels;
}

export function earliestWeekdayFromMask(mask: number): number | null {
  for (let day = 1; day <= 7; day++) {
    if ((mask & (1 << (day - 1))) !== 0) {
      return day;
    }
  }
  return null;
}

function isWorkday(date: Date): boolean {
  const day = formatDate(date);
  if (MAKEUP_WORKDAYS.includes(day)) {
    return true;
  }
  for (const range of HOLIDAYS) {
    if (day >= range.start && day <= range.end) {
      return false;
    }
  }
  return date.getDay() >= 1 && date.getDay() <= 5;
}

function clockMinutes(value: string | null): number | null {
  const parts = /^(\d{1,2}):([0-5]\d)(?::[0-5]\d)?$/.exec(value?.trim() ?? '');
  if (parts === null || Number(parts[1]) > 23) {
    return null;
  }
  return Number(parts[1]) * 60 + Number(parts[2]);
}

function minutesOfDay(date: Date): number {
  return date.getHours() * 60 + date.getMinutes();
}

function atMinute(date: Date, minutes: number): Date {
  const result = new Date(date.getTime());
  result.setHours(Math.floor(minutes / 60), minutes % 60, 0, 0);
  return result;
}

export function isQuietTime(start: string, end: string, ref: Date = now()): boolean {
  const from = clockMinutes(start);
  const to = clockMinutes(end);
  if (from === null || to === null || from === to) {
    return false;
  }
  const minute = minutesOfDay(ref);
  return from < to ? minute >= from && minute < to : minute >= from || minute < to;
}

function regularEnded(row: SyncRecurringTaskRow, candidate: Date): boolean {
  if (row.remainingCount !== null && row.remainingCount <= 0) {
    return true;
  }
  const end = row.endsOn?.trim() ?? '';
  if (end === '') {
    return false;
  }
  const date = parseBusinessDateTime(end.length === 10 ? end + 'T00:00' : end);
  return date === null || formatDate(candidate) > formatDate(date);
}

export function effectiveRecurringTrigger(row: SyncRecurringTaskRow): string | null {
  if (row.deletedAt !== null || !isKnownRepeatMode(parseRepeatMode(row.repeatMode))) {
    return null;
  }
  const next = parseBusinessDateTime(row.nextTrigger);
  const regular = row.isPaused || next === null || regularEnded(row, next) ? null : row.nextTrigger;
  if (row.tempTrigger === null || parseBusinessDateTime(row.tempTrigger) === null) {
    return regular;
  }
  // 已记录替代目标时，先触发更早且未被替代的常规提醒。
  if (regular !== null && parseBusinessDateTime(row.tempReplaces) !== null &&
    compareBusinessDateTime(row.tempReplaces, regular) !== 0 && compareBusinessDateTime(regular, row.tempTrigger) < 0) {
    return regular;
  }
  return row.tempTrigger;
}

function intervalNext(row: SyncRecurringTaskRow, base: Date): Date | null {
  const start = clockMinutes(row.startTime);
  const end = clockMinutes(row.endTime);
  if ((row.startTime?.trim() && start === null) || (row.endTime?.trim() && end === null) ||
    (start !== null && end !== null && start > end) || !Number.isFinite(row.intervalMinutes)) {
    return null;
  }
  const minute = minutesOfDay(base);
  if (start !== null && minute < start) {
    return atMinute(base, start);
  }
  if (end !== null && minute > end) {
    return atMinute(addDays(base, 1), start ?? 0);
  }
  const next = addMinutes(base, Math.max(1, Math.trunc(row.intervalMinutes)));
  if (end !== null && minutesOfDay(next) > end) {
    return atMinute(addDays(base, 1), start ?? 0);
  }
  return start !== null && minutesOfDay(next) < start ? atMinute(next, start) : next;
}

function calendarDayNext(mode: RepeatModeValue, row: SyncRecurringTaskRow, base: Date, minute: number): Date | null {
  let mask = (row.scheduleWeekdays ?? 0) & 0x7f;
  if (mask === 0 && row.scheduleWeekday !== null) {
    mask = weekdaysToMask([row.scheduleWeekday]);
  }
  const maxDays = mode === RepeatMode.WORKDAY ? 60 : mode === RepeatMode.WEEKLY ? 7 : 1;
  for (let offset = 0; offset <= maxDays; offset++) {
    const candidate = atMinute(addDays(base, offset), minute);
    if (candidate.getTime() <= base.getTime()) {
      continue;
    }
    if (mode === RepeatMode.WEEKLY && (mask & (1 << ((candidate.getDay() + 6) % 7))) === 0) {
      continue;
    }
    if (mode === RepeatMode.WORKDAY && !isWorkday(candidate)) {
      continue;
    }
    return candidate;
  }
  return null;
}

function monthNext(mode: RepeatModeValue, row: SyncRecurringTaskRow, base: Date, minute: number): Date | null {
  const requestedDay = row.scheduleDay ?? 0;
  if (mode === RepeatMode.MONTHLY && (!Number.isInteger(requestedDay) || requestedDay < 1 || requestedDay > 31)) {
    return null;
  }
  for (let offset = 0; offset < 3; offset++) {
    const end = new Date(base.getTime());
    end.setMonth(end.getMonth() + offset + 1, 0);
    if (mode === RepeatMode.MONTHLY) {
      end.setDate(Math.min(requestedDay, end.getDate()));
    } else if (mode === RepeatMode.MONTHLY_LAST_WORKDAY) {
      while (!isWorkday(end)) {
        end.setDate(end.getDate() - 1);
      }
    }
    const candidate = atMinute(end, minute);
    if (candidate.getTime() > base.getTime()) {
      return candidate;
    }
  }
  return null;
}

function cronNumber(value: string, names: string[], min: number): number {
  if (/^\d+$/.test(value)) {
    return Number(value);
  }
  const index = names.indexOf(value.toUpperCase());
  return index < 0 ? Number.NaN : index + min;
}

function cronField(raw: string, min: number, max: number, names: string[] = [],
  allowQuestion: boolean = false): number[] {
  const result = new Set<number>();
  for (const item of raw.split(',')) {
    const parts = item.split('/');
    const step = parts.length === 2 && /^\d+$/.test(parts[1]) ? Number(parts[1]) : 1;
    if (parts.length > 2 || (parts.length === 2 && !/^\d+$/.test(parts[1])) ||
      !Number.isSafeInteger(step) || step < 1) {
      return [];
    }
    const range = parts[0].split('-');
    const wildcard = parts[0] === '*' || (allowQuestion && raw === '?');
    const start = wildcard ? min : cronNumber(range[0], names, min);
    const end = wildcard || (range.length === 1 && parts.length === 2) ? max :
      range.length === 1 ? start : cronNumber(range[1], names, min);
    if (range.length > 2 || !Number.isInteger(start) || !Number.isInteger(end) ||
      start < min || end > max || start > end) {
      return [];
    }
    for (let value = start; value <= end; value += step) {
      result.add(value);
    }
  }
  return Array.from(result).sort((a: number, b: number): number => a - b);
}

function cronWeekdays(field: string, unix: boolean): number[] {
  if (!unix) {
    return cronField(field, 1, 7, CRON_WEEKDAYS, true).map((value: number): number => value - 1);
  }
  const result: number[] = [];
  for (const item of field.split(',')) {
    // Unix 周字段 0 和 7 均为周日。通配或单值的步进在周六截止。
    const base = item.split('/')[0];
    const max = base === '*' || (!base.includes('-') && base !== '7') ? 6 : 7;
    const weekdays = cronField(item, 0, max, CRON_WEEKDAYS, field === '?');
    if (weekdays.length === 0) {
      return [];
    }
    for (const value of weekdays) {
      result.push(value % 7);
    }
  }
  return result;
}

interface CronClock {
  hours: number[];
  minutes: number[];
  seconds: number[];
}

function cronTimeOnDay(day: Date, base: Date, clock: CronClock, candidate: Date): Date | null {
  const sameDay = formatDate(day) === formatDate(base);
  candidate.setTime(day.getTime());
  for (const hour of clock.hours) {
    if (sameDay && hour < base.getHours()) {
      continue;
    }
    for (const minute of clock.minutes) {
      if (sameDay && hour === base.getHours() && minute < base.getMinutes()) {
        continue;
      }
      for (const second of clock.seconds) {
        candidate.setHours(hour, minute, second, 0);
        if (candidate.getHours() === hour && candidate.getMinutes() === minute && candidate.getTime() > base.getTime()) {
          return candidate;
        }
      }
    }
  }
  return null;
}

function cronNext(expression: string | null, base: Date): Date | null {
  const parts = (expression ?? '').trim().split(/\s+/);
  if (parts.length < 5 || parts.length > 7) {
    return null;
  }
  const unix = parts.length === 5;
  const offset = unix ? 0 : 1;
  const clock: CronClock = {
    seconds: unix ? [0] : cronField(parts[0], 0, 59),
    minutes: cronField(parts[offset], 0, 59),
    hours: cronField(parts[offset + 1], 0, 23)
  };
  const days = cronField(parts[offset + 2], 1, 31, [], true);
  const months = cronField(parts[offset + 3], 1, 12, CRON_MONTHS);
  const weekdays = cronWeekdays(parts[offset + 4], unix);
  const years = cronField(parts.length === 7 ? parts[6] : '*', 1970, 2100);
  if (clock.seconds.length === 0 || clock.minutes.length === 0 || clock.hours.length === 0 ||
    days.length === 0 || months.length === 0 || weekdays.length === 0 || years.length === 0) {
    return null;
  }
  const day = atMinute(base, 0);
  const candidate = new Date(base.getTime());
  if (years[0] > base.getFullYear()) {
    day.setFullYear(years[0], 0, 1);
  }
  while (day.getFullYear() <= years[years.length - 1]) {
    // 桌面端 Cron 同时匹配月内日期与星期。
    if (years.includes(day.getFullYear()) && months.includes(day.getMonth() + 1) &&
      days.includes(day.getDate()) && weekdays.includes(day.getDay())) {
      const match = cronTimeOnDay(day, base, clock, candidate);
      if (match !== null) {
        return match;
      }
    }
    day.setDate(day.getDate() + 1);
  }
  return null;
}

export function computeNextTrigger(row: SyncRecurringTaskRow, base: Date = now()): string | null {
  if (row.deletedAt !== null || !Number.isFinite(base.getTime())) {
    return null;
  }
  const mode = parseRepeatMode(row.repeatMode);
  let next: Date | null = null;
  if (mode === RepeatMode.INTERVAL_RANGE) {
    next = intervalNext(row, base);
  } else if (mode === RepeatMode.CRON) {
    next = cronNext(row.cronExpression, base);
  } else {
    const minute = clockMinutes(row.scheduleTime);
    if (minute === null) {
      return null;
    }
    switch (mode) {
      case RepeatMode.DAILY:
      case RepeatMode.WEEKLY:
      case RepeatMode.WORKDAY:
        next = calendarDayNext(mode, row, base, minute);
        break;
      case RepeatMode.MONTHLY:
      case RepeatMode.MONTHLY_LAST_DAY:
      case RepeatMode.MONTHLY_LAST_WORKDAY:
        next = monthNext(mode, row, base, minute);
        break;
      default:
        return null;
    }
  }
  if (next === null || !Number.isFinite(next.getTime()) || next.getTime() <= base.getTime() || regularEnded(row, next)) {
    return null;
  }
  const formatted = formatDateTime(next);
  // 秒精度的存储值同样必须严格晚于基准。
  return compareBusinessDateTime(formatted, formatDateTime(base)) > 0 ? formatted : null;
}
