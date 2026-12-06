import { util } from '@kit.ArkTS';

const BUSINESS_PATTERN: RegExp = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2})(?:\.(\d+))?)?$/;
const UTC_PATTERN: RegExp = /^(\d{4}-\d{2}-\d{2})[Tt](\d{2}:\d{2}:\d{2}(?:\.\d+)?)([Zz]|[+-](?:[01]\d|2[0-3]):[0-5]\d)$/;
let fixedNow: Date | null = null;

export function fixNow(date: Date | null): void {
  fixedNow = date === null ? null : new Date(date.getTime());
}

export function now(): Date {
  return fixedNow === null ? new Date() : new Date(fixedNow.getTime());
}

export function nowString(): string {
  return formatDateTime(now());
}

function pad(value: number, width: number = 2): string {
  return value.toString().padStart(width, '0');
}

export function formatDate(date: Date): string {
  return `${pad(date.getFullYear(), 4)}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

export function formatTimeHM(date: Date): string {
  return `${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

export function formatDateTime(date: Date): string {
  return `${formatDate(date)}T${formatTimeHM(date)}:${pad(date.getSeconds())}`;
}

function isValidBusinessParts(parts: RegExpExecArray): boolean {
  const year = Number(parts[1]);
  const month = Number(parts[2]);
  const day = Number(parts[3]);
  const monthEnd = new Date(0);
  monthEnd.setUTCFullYear(year, month, 0);
  return month >= 1 && month <= 12 && day >= 1 && day <= monthEnd.getUTCDate() &&
    Number(parts[4]) <= 23 && Number(parts[5]) <= 59 && Number(parts[6] ?? '0') <= 59;
}

export function parseBusinessDateTime(value: string | null | undefined): Date | null {
  const parts = BUSINESS_PATTERN.exec(value?.trim() ?? '');
  if (parts === null || !isValidBusinessParts(parts)) {
    return null;
  }
  const date = new Date(0);
  date.setFullYear(Number(parts[1]), Number(parts[2]) - 1, Number(parts[3]));
  const fraction = (parts[7] ?? '').padEnd(3, '0').slice(0, 3);
  date.setHours(Number(parts[4]), Number(parts[5]), Number(parts[6] ?? '0'), Number(fraction));
  return date;
}

// 业务时间按日历字段比较，避免夏令时把两个不同的本地钟点映射到同一时刻。
function businessSortKey(value: string | null | undefined): string {
  const parts = BUSINESS_PATTERN.exec(value?.trim() ?? '');
  if (parts === null || !isValidBusinessParts(parts)) {
    return '';
  }
  const fraction = (parts[7] ?? '').padEnd(9, '0').slice(0, 9);
  return `${parts[1]}${parts[2]}${parts[3]}${parts[4]}${parts[5]}${parts[6] ?? '00'}${fraction}`;
}

export function compareBusinessDateTime(a: string | null | undefined, b: string | null | undefined): number {
  const left = businessSortKey(a);
  const right = businessSortKey(b);
  if (left === right) {
    return 0;
  }
  return left < right ? -1 : 1;
}

export function parseUtcIso(value: string | null | undefined): Date | null {
  const parts = UTC_PATTERN.exec(value?.trim() ?? '');
  if (parts === null) {
    return null;
  }
  const localPart = `${parts[1]}T${parts[2]}`;
  if (businessSortKey(localPart) === '') {
    return null;
  }
  const millis = Date.parse(localPart + parts[3].toUpperCase());
  return Number.isFinite(millis) ? new Date(millis) : null;
}

export function addMinutes(base: Date, minutes: number): Date {
  return new Date(base.getTime() + minutes * 60000);
}

export function addDays(base: Date, days: number): Date {
  const result = new Date(base.getTime());
  result.setDate(result.getDate() + days);
  return result;
}

export function isSameLocalDay(a: Date, b: Date): boolean {
  return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
}

export function isToday(value: string | null | undefined, ref: Date = now()): boolean {
  const date = parseBusinessDateTime(value);
  return date !== null && isSameLocalDay(date, ref);
}

export function isOverdue(value: string | null | undefined, ref: Date = now()): boolean {
  const date = parseBusinessDateTime(value);
  return date !== null && date.getTime() < ref.getTime();
}

export function formatRelativeBusinessTime(value: string | null | undefined, ref: Date = now()): string {
  const date = parseBusinessDateTime(value);
  if (date === null) {
    return '';
  }
  const time = formatTimeHM(date);
  if (isSameLocalDay(date, ref)) {
    return `今天 ${time}`;
  }
  if (isSameLocalDay(date, addDays(ref, 1))) {
    return `明天 ${time}`;
  }
  if (isSameLocalDay(date, addDays(ref, 2))) {
    return `后天 ${time}`;
  }
  if (isSameLocalDay(date, addDays(ref, -1))) {
    return `昨天 ${time}`;
  }
  return `${formatDate(date)} ${time}`;
}

export function formatChatTimestamp(utcIso: string | null | undefined, ref: Date = now()): string {
  const date = parseUtcIso(utcIso);
  if (date === null) {
    return '';
  }
  const time = formatTimeHM(date);
  if (isSameLocalDay(date, ref)) {
    return time;
  }
  if (isSameLocalDay(date, addDays(ref, -1))) {
    return `昨天 ${time}`;
  }
  return `${formatDate(date)} ${time}`;
}

export function monthsAgoCutoff(months: number, ref: Date = now()): string {
  const cutoff = new Date(ref.getTime());
  cutoff.setDate(1);
  cutoff.setMonth(cutoff.getMonth() - Math.max(0, Math.trunc(months)));
  const monthEnd = new Date(cutoff.getTime());
  monthEnd.setMonth(monthEnd.getMonth() + 1, 0);
  cutoff.setDate(Math.min(ref.getDate(), monthEnd.getDate()));
  return formatDateTime(cutoff);
}

export function generateUuidV4(): string {
  return util.generateRandomUUID();
}

export const CALENDAR_DAY_MS: number = 86400000;

// 用 UTC 计算本地日历日编号，跨夏令时也恰好相差一天。
export function localDayIndex(date: Date): number {
  const utc = new Date(0);
  utc.setUTCFullYear(date.getFullYear(), date.getMonth(), date.getDate());
  return utc.getTime() / CALENDAR_DAY_MS;
}
