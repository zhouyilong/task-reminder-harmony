// 时间戳转换（v3.2.8）：秒 / 毫秒时间戳与本地时间、UTC 互转。

export type TimestampUnit = "s" | "ms";

export interface ParsedTimestamp {
  ok: boolean;
  ms?: number;
  unit?: TimestampUnit;
  error?: string;
}

/** 解析时间戳：不超过 11 位按秒，12–14 位按毫秒；可带负号。 */
export function parseTimestamp(text: string): ParsedTimestamp {
  const value = text.trim().replace(/[,_\s]/g, "");
  if (!value) {
    return { ok: false, error: "请输入时间戳" };
  }
  if (!/^-?\d+$/.test(value)) {
    return { ok: false, error: "时间戳只能包含数字" };
  }
  const digits = value.replace("-", "").length;
  if (digits > 14) {
    return { ok: false, error: "位数过多：支持秒（10 位）或毫秒（13 位）" };
  }
  const number = Number(value);
  const unit: TimestampUnit = digits <= 11 ? "s" : "ms";
  const ms = unit === "s" ? number * 1000 : number;
  if (!Number.isFinite(ms) || Math.abs(ms) > 8.64e15) {
    return { ok: false, error: "超出可表示的时间范围" };
  }
  return { ok: true, ms, unit };
}

function pad(value: number, width: number = 2): string {
  return String(value).padStart(width, '0');
}
const WEEKDAYS = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"];

/** 本地时间：2026-12-10 09:00:00 周四。 */
export function formatLocal(ms: number, withWeekday: boolean = true): string {
  const date = new Date(ms);
  const text = `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(
    date.getMinutes()
  )}:${pad(date.getSeconds())}`;
  return withWeekday ? `${text} ${WEEKDAYS[date.getDay()]}` : text;
}

/** UTC：2026-12-10T01:00:00Z（有毫秒时带上）。 */
export function formatUtc(ms: number): string {
  const iso = new Date(ms).toISOString();
  return ms % 1000 === 0 ? iso.replace(".000Z", "Z") : iso;
}

/** 本机时区，如 UTC+8、UTC-3:30。 */
export function formatZone(ms: number): string {
  const offset = -new Date(ms).getTimezoneOffset();
  const sign = offset >= 0 ? "+" : "-";
  const abs = Math.abs(offset);
  const minutes = abs % 60;
  return `UTC${sign}${Math.floor(abs / 60)}${minutes ? `:${pad(minutes)}` : ""}`;
}

export interface ParsedDate {
  ok: boolean;
  ms?: number;
  error?: string;
}

/**
 * 解析日期时间：`YYYY-MM-DD[ HH:mm[:ss]]`（分隔符可为 - / .，日期与时间之间可为空格或 T），按本机时区；
 * 带 `Z` 或 `+08:00` 的 ISO 文本按其时区。
 */
export function parseDateTime(text: string): ParsedDate {
  const value = text.trim();
  if (!value) {
    return { ok: false, error: "请输入日期时间" };
  }
  if (/(Z|[+-]\d{2}:?\d{2})$/i.test(value) && /^\d{4}-\d{2}-\d{2}T/.test(value)) {
    const ms = Date.parse(value);
    return Number.isNaN(ms) ? { ok: false, error: "无法识别的时间" } : { ok: true, ms };
  }
  const match = /^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})(?:[ T](\d{1,2}):(\d{2})(?::(\d{2})(?:\.(\d{1,3}))?)?)?$/.exec(value);
  if (!match) {
    return { ok: false, error: "格式如 2026-12-10 09:00:00" };
  }
  const year = Number(match[1]);
  const month = Number(match[2]) - 1;
  const day = Number(match[3]);
  const hour = Number(match[4] ?? '0');
  const minute = Number(match[5] ?? '0');
  const second = Number(match[6] ?? '0');
  const millis = Number((match[7] ?? '0').padEnd(3, '0'));
  const date = new Date(year, month, day, hour, minute, second, millis);
  if (date.getMonth() !== month || date.getDate() !== day || hour > 23) {
    return { ok: false, error: "日期或时间超出范围" };
  }
  return { ok: true, ms: date.getTime() };
}

interface RelativeTimeUnit {
  size: number;
  name: string;
}

/** 相对时间：刚刚、5 分钟前、3 天后。 */
export function relativeLabel(ms: number, now: number): string {
  const diff = ms - now;
  const abs = Math.abs(diff);
  const suffix = diff < 0 ? "前" : "后";
  if (abs < 60_000) {
    return "刚刚";
  }
  const units: RelativeTimeUnit[] = [
    { size: 365 * 86_400_000, name: "年" },
    { size: 30 * 86_400_000, name: "个月" },
    { size: 86_400_000, name: "天" },
    { size: 3_600_000, name: "小时" },
    { size: 60_000, name: "分钟" },
  ];
  for (const unit of units) {
    if (abs >= unit.size) {
      return `${Math.floor(abs / unit.size)} ${unit.name}${suffix}`;
    }
  }
  return "刚刚";
}
