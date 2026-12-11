// 工作日计算（v3.2.8）：两个日期之间的自然日 / 工作日，某天加减 N 个工作日。
// 工作日标记复用本机节假日与调休数据，每天一位（1 为工作日，0 为休息日）。
import { isChinaWorkday } from '../holidays';

const DAY_MS = 86_400_000;
const MAX_FLAG_DAYS = 3700;

/** YYYY-MM-DD → UTC 零点毫秒；格式不对时为 null。 */
export function parseDay(value: string): number | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value.trim());
  if (!match) {
    return null;
  }
  const year = Number(match[1]);
  const month = Number(match[2]) - 1;
  const day = Number(match[3]);
  const date = new Date(0);
  const time = date.setUTCFullYear(year, month, day);
  return date.getUTCMonth() === month && date.getUTCDate() === day ? time : null;
}

export function formatDay(time: number): string {
  return new Date(time).toISOString().slice(0, 10);
}

export function addDayOffset(value: string, days: number): string {
  const time = parseDay(value);
  return time === null ? value : formatDay(time + days * DAY_MS);
}

/** b - a 相差几天。 */
export function diffDays(a: string, b: string): number {
  const ta = parseDay(a);
  const tb = parseDay(b);
  return ta === null || tb === null ? 0 : Math.round((tb - ta) / DAY_MS);
}

const WEEKDAY_NAMES = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"];

export function weekdayName(value: string): string {
  const time = parseDay(value);
  return time === null ? "" : WEEKDAY_NAMES[new Date(time).getUTCDay()];
}

function isWeekend(time: number): boolean {
  const day = new Date(time).getUTCDay();
  return day === 0 || day === 6;
}

export function workdayFlagsForRange(startYmd: string, days: number): string {
  const start = parseDay(startYmd);
  if (start === null) {
    throw new Error('日期格式无效');
  }
  if (!Number.isInteger(days) || days < 0) {
    throw new RangeError('天数须为非负整数');
  }
  if (days > MAX_FLAG_DAYS) {
    throw new RangeError(`一次最多查询 ${MAX_FLAG_DAYS} 天`);
  }
  const flags: string[] = [];
  for (let day = 0; day < days; day++) {
    const utc = new Date(start + day * DAY_MS);
    const local = new Date(0);
    local.setFullYear(utc.getUTCFullYear(), utc.getUTCMonth(), utc.getUTCDate());
    local.setHours(12, 0, 0, 0);
    flags.push(isChinaWorkday(local) ? '1' : '0');
  }
  return flags.join('');
}

export interface RangeSummary {
  /** 自然日。 */
  natural: number;
  workdays: number;
  rest: number;
  /** 休息日中落在周末的。 */
  weekendRest: number;
  /** 休息日中落在周一至周五的（法定节假日）。 */
  holidayRest: number;
  /** 周末调休上班的天数。 */
  makeupWork: number;
}

/**
 * 统计 [from, to] 区间：`flags` 从 `flagsStart` 起每天一个字符。`includeStart` 为假时不算开始那天
 * （“从今天起过 N 天”的算法）。from 晚于 to 时两者互换。
 */
export function summarizeRange(
  from: string,
  to: string,
  flags: string,
  flagsStart: string,
  includeStart: boolean = true
): RangeSummary | null {
  let start = parseDay(from);
  let end = parseDay(to);
  const base = parseDay(flagsStart);
  if (start === null || end === null || base === null) {
    return null;
  }
  if (start > end) {
    const first = end;
    end = start;
    start = first;
  }
  if (!includeStart) {
    start += DAY_MS;
  }
  const summary: RangeSummary = { natural: 0, workdays: 0, rest: 0, weekendRest: 0, holidayRest: 0, makeupWork: 0 };
  for (let time = start; time <= end; time += DAY_MS) {
    const flag = flags[Math.round((time - base) / DAY_MS)];
    if (flag === undefined) {
      return null;
    }
    summary.natural += 1;
    if (flag === "1") {
      summary.workdays += 1;
      if (isWeekend(time)) {
        summary.makeupWork += 1;
      }
    } else {
      summary.rest += 1;
      if (isWeekend(time)) {
        summary.weekendRest += 1;
      } else {
        summary.holidayRest += 1;
      }
    }
  }
  return summary;
}

/**
 * 从 `from` 起加（n > 0）或减（n < 0）n 个工作日，不算 `from` 当天；n 为 0 时返回 `from`。
 * 标记不够覆盖时返回 null。
 */
export function addWorkdays(from: string, n: number, flags: string, flagsStart: string): string | null {
  const start = parseDay(from);
  const base = parseDay(flagsStart);
  if (start === null || base === null || !Number.isInteger(n)) {
    return null;
  }
  if (n === 0) {
    return from;
  }
  const step = n > 0 ? 1 : -1;
  let remaining = Math.abs(n);
  let index = Math.round((start - base) / DAY_MS);
  while (remaining > 0) {
    index += step;
    const flag = flags[index];
    if (flag === undefined || index < 0) {
      return null;
    }
    if (flag === "1") {
      remaining -= 1;
    }
  }
  return formatDay(base + index * DAY_MS);
}

/** 加减 n 个工作日需要的标记范围：往前 / 往后多留一些天数（每个工作日按 3 天估，至少 30 天）。 */
export interface WorkdayFlagWindow {
  start: string;
  days: number;
}

export function flagWindowFor(from: string, n: number): WorkdayFlagWindow {
  const span = Math.max(30, Math.abs(n) * 3 + 30);
  return n >= 0 ? { start: from, days: span + 1 } : { start: addDayOffset(from, -span), days: span + 1 };
}
