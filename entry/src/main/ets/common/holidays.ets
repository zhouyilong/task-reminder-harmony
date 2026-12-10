import { addDays, formatDate, parseBusinessDateTime } from './time';

export interface HolidayYearRule {
  off: ReadonlyArray<string | ReadonlyArray<string>>;
  work: ReadonlyArray<string | ReadonlyArray<string>>;
}

export interface HolidayCalendar {
  off: Set<string>;
  work: Set<string>;
  years: number[];
}

// 与主仓库 src-tauri/data/holidays-cn.json 同构。
const BUILTIN_HOLIDAYS = `{
  "2025": {
    "off": ["2025-01-01", ["2025-01-28", "2025-02-04"], ["2025-04-04", "2025-04-06"],
      ["2025-05-01", "2025-05-05"], ["2025-05-31", "2025-06-02"], ["2025-10-01", "2025-10-08"]],
    "work": ["2025-01-26", "2025-02-08", "2025-04-27", "2025-09-28", "2025-10-11"]
  },
  "2026": {
    "off": [["2026-01-01", "2026-01-03"], ["2026-02-15", "2026-02-23"], ["2026-04-04", "2026-04-06"],
      ["2026-05-01", "2026-05-05"], ["2026-06-19", "2026-06-21"], ["2026-09-25", "2026-09-27"],
      ["2026-10-01", "2026-10-07"]],
    "work": ["2026-01-04", "2026-02-14", "2026-02-28", "2026-05-09", "2026-09-20", "2026-10-10"]
  },
  "2027": {
    "off": [["2027-01-01", "2027-01-03"], ["2027-02-05", "2027-02-13"], ["2027-04-03", "2027-04-05"],
      ["2027-05-01", "2027-05-05"], "2027-06-09", "2027-09-15", ["2027-10-01", "2027-10-07"]],
    "work": ["2027-01-31", "2027-02-14", "2027-05-08", "2027-09-26", "2027-10-09"]
  }
}`;

function parseDay(value: string): Date | null {
  return typeof value === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(value) ?
    parseBusinessDateTime(value + 'T00:00:00') : null;
}

function addHolidayDates(target: Set<string>, entries: ReadonlyArray<string | ReadonlyArray<string>>): void {
  if (!Array.isArray(entries)) {
    return;
  }
  const checked: ReadonlyArray<string | ReadonlyArray<string>> = entries;
  for (const entry of checked) {
    if (typeof entry === 'string') {
      if (parseDay(entry) !== null) {
        target.add(entry);
      }
    } else if (Array.isArray(entry) && entry.length === 2) {
      const range: ReadonlyArray<string> = entry;
      const start = parseDay(range[0]);
      const end = parseDay(range[1]);
      if (start !== null && end !== null && range[0] <= range[1]) {
        for (let day = start; formatDate(day) <= range[1]; day = addDays(day, 1)) {
          target.add(formatDate(day));
        }
      }
    }
  }
}

export function parseHolidayCalendar(rawJson: string): HolidayCalendar {
  const calendar: HolidayCalendar = { off: new Set<string>(), work: new Set<string>(), years: [] };
  let years: Record<string, HolidayYearRule> | null;
  try {
    years = JSON.parse(rawJson) as Record<string, HolidayYearRule> | null;
  } catch (error) {
    return calendar;
  }
  if (years === null || typeof years !== 'object' || Array.isArray(years)) {
    return calendar;
  }
  for (const key of Object.keys(years)) {
    const rule = years[key];
    if (!/^\d{4}$/.test(key) || !rule || typeof rule !== 'object' || Array.isArray(rule)) {
      continue;
    }
    addHolidayDates(calendar.off, rule.off);
    addHolidayDates(calendar.work, rule.work);
    calendar.years.push(Number(key));
  }
  calendar.years.sort((a: number, b: number): number => a - b);
  return calendar;
}

const CHINA_HOLIDAYS: HolidayCalendar = parseHolidayCalendar(BUILTIN_HOLIDAYS);

export function isChinaWorkday(date: Date, calendar: HolidayCalendar = CHINA_HOLIDAYS): boolean {
  const key = formatDate(date);
  if (calendar.work.has(key)) {
    return true;
  }
  return !calendar.off.has(key) && date.getDay() >= 1 && date.getDay() <= 5;
}

export function coveredHolidayYears(calendar: HolidayCalendar = CHINA_HOLIDAYS): number[] {
  return calendar.years.slice();
}
