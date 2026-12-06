import { CALENDAR_DAY_MS, localDayIndex } from './time';

export const LUNAR_MIN_YEAR: number = 1900;
export const LUNAR_MAX_YEAR: number = 2100;

// 与 taskReminder/crates/core/src/lunar.rs 一致，以香港天文台公布的农历为准。
// 低四位表示闰月月份，0x10000 表示闰月为大月，0x8000 至 0x10 表示常规月大小。
const LUNAR_INFO: number[] = [
    0x04bd8, 0x04ae0, 0x0a570, 0x054d5, 0x0d260, 0x0d950, 0x16554, 0x056a0, 0x09ad0, 0x055d2,  // 1900–1909
    0x04ae0, 0x0a5b6, 0x0a4d0, 0x0d250, 0x1d255, 0x0b540, 0x0d6a0, 0x0ada2, 0x095b0, 0x14977,  // 1910–1919
    0x04970, 0x0a4b0, 0x0b4b5, 0x06a50, 0x06d40, 0x1ab54, 0x02b60, 0x09570, 0x052f2, 0x04970,  // 1920–1929
    0x06566, 0x0d4a0, 0x0ea50, 0x16a95, 0x05ad0, 0x02b60, 0x186e3, 0x092e0, 0x1c8d7, 0x0c950,  // 1930–1939
    0x0d4a0, 0x1d8a6, 0x0b550, 0x056a0, 0x1a5b4, 0x025d0, 0x092d0, 0x0d2b2, 0x0a950, 0x0b557,  // 1940–1949
    0x06ca0, 0x0b550, 0x15355, 0x04da0, 0x0a5b0, 0x14573, 0x052b0, 0x0a9a8, 0x0e950, 0x06aa0,  // 1950–1959
    0x0aea6, 0x0ab50, 0x04b60, 0x0aae4, 0x0a570, 0x05260, 0x0f263, 0x0d950, 0x05b57, 0x056a0,  // 1960–1969
    0x096d0, 0x04dd5, 0x04ad0, 0x0a4d0, 0x0d4d4, 0x0d250, 0x0d558, 0x0b540, 0x0b6a0, 0x195a6,  // 1970–1979
    0x095b0, 0x049b0, 0x0a974, 0x0a4b0, 0x0b27a, 0x06a50, 0x06d40, 0x0af46, 0x0ab60, 0x09570,  // 1980–1989
    0x04af5, 0x04970, 0x064b0, 0x074a3, 0x0ea50, 0x06b58, 0x05ac0, 0x0ab60, 0x096d5, 0x092e0,  // 1990–1999
    0x0c960, 0x0d954, 0x0d4a0, 0x0da50, 0x07552, 0x056a0, 0x0abb7, 0x025d0, 0x092d0, 0x0cab5,  // 2000–2009
    0x0a950, 0x0b4a0, 0x0baa4, 0x0ad50, 0x055d9, 0x04ba0, 0x0a5b0, 0x15176, 0x052b0, 0x0a930,  // 2010–2019
    0x07954, 0x06aa0, 0x0ad50, 0x05b52, 0x04b60, 0x0a6e6, 0x0a4e0, 0x0d260, 0x0ea65, 0x0d530,  // 2020–2029
    0x05aa0, 0x076a3, 0x096d0, 0x04afb, 0x04ad0, 0x0a4d0, 0x1d0b6, 0x0d250, 0x0d520, 0x0dd45,  // 2030–2039
    0x0b5a0, 0x056d0, 0x055b2, 0x049b0, 0x0a577, 0x0a4b0, 0x0aa50, 0x1b255, 0x06d20, 0x0ada0,  // 2040–2049
    0x14b63, 0x09370, 0x049f8, 0x04970, 0x064b0, 0x168a6, 0x0ea50, 0x06b20, 0x1a6c4, 0x0aae0,  // 2050–2059
    0x092e0, 0x0d2e3, 0x0c960, 0x0d557, 0x0d4a0, 0x0da50, 0x05d55, 0x056a0, 0x0a6d0, 0x055d4,  // 2060–2069
    0x052d0, 0x0a9b8, 0x0a950, 0x0b4a0, 0x0b6a6, 0x0ad50, 0x055a0, 0x0aba4, 0x0a5b0, 0x052b0,  // 2070–2079
    0x0b273, 0x06930, 0x07337, 0x06aa0, 0x0ad50, 0x14b55, 0x04b60, 0x0a570, 0x054e4, 0x0d160,  // 2080–2089
    0x0e968, 0x0d520, 0x0daa0, 0x16aa6, 0x056d0, 0x04ae0, 0x0a9d4, 0x0a2d0, 0x0d150, 0x0f252,  // 2090–2099
    0x0d520, // 2100
];

export interface LunarDate {
  year: number;
  month: number;
  day: number;
  isLeap: boolean;
}

export interface LunarDayLabel {
  text: string;
  festival: boolean;
}

export interface LunarSelectOption {
  value: number;
  label: string;
}

export const LUNAR_MONTH_NAMES: string[] = [
  '正月', '二月', '三月', '四月', '五月', '六月', '七月', '八月', '九月', '十月', '冬月', '腊月'
];

const DAY_TENS: string[] = ['初', '十', '廿'];
const DAY_UNITS: string[] = ['一', '二', '三', '四', '五', '六', '七', '八', '九'];
const FESTIVALS: Record<string, string> = {
  '1-1': '春节', '1-15': '元宵', '5-5': '端午', '7-7': '七夕', '8-15': '中秋',
  '9-9': '重阳', '12-8': '腊八', '12-23': '小年'
};
const FIRST_NEW_YEAR: number = Date.UTC(1900, 0, 31) / CALENDAR_DAY_MS;

export function lunarMonthName(month: number, isLeap: boolean = false): string {
  const label = LUNAR_MONTH_NAMES[month - 1] ?? '';
  return label !== '' && isLeap ? '闰' + label : label;
}

export function lunarDayName(day: number): string {
  if (!Number.isInteger(day) || day < 1 || day > 30) {
    return '';
  }
  if (day === 10) {
    return '初十';
  }
  if (day === 20) {
    return '二十';
  }
  if (day === 30) {
    return '三十';
  }
  return DAY_TENS[Math.floor(day / 10)] + DAY_UNITS[day % 10 - 1];
}

function dayOptions(): LunarSelectOption[] {
  const options: LunarSelectOption[] = [];
  for (let day = 1; day <= 30; day++) {
    options.push({ value: day, label: lunarDayName(day) });
  }
  return options;
}

export const LUNAR_MONTH_OPTIONS: LunarSelectOption[] = LUNAR_MONTH_NAMES.map<LunarSelectOption>(
  (label: string, index: number): LunarSelectOption => ({ value: index + 1, label: label }));
export const LUNAR_DAY_OPTIONS: LunarSelectOption[] = dayOptions();

function lunarInfo(year: number): number | null {
  return Number.isInteger(year) && year >= LUNAR_MIN_YEAR && year <= LUNAR_MAX_YEAR ?
    LUNAR_INFO[year - LUNAR_MIN_YEAR] : null;
}

export function leapMonth(year: number): number | null {
  const month = (lunarInfo(year) ?? 0) & 0xf;
  return month === 0 ? null : month;
}

export function lunarMonthDays(year: number, month: number, isLeap: boolean): number | null {
  const value = lunarInfo(year);
  if (value === null || !Number.isInteger(month) || month < 1 || month > 12) {
    return null;
  }
  if (isLeap) {
    return (value & 0xf) !== month ? null : (value & 0x10000) !== 0 ? 30 : 29;
  }
  return (value & (0x8000 >> (month - 1))) !== 0 ? 30 : 29;
}

function newYearDays(): number[] {
  const starts: number[] = [FIRST_NEW_YEAR];
  let day = FIRST_NEW_YEAR;
  for (let year = LUNAR_MIN_YEAR; year <= LUNAR_MAX_YEAR; year++) {
    const leap = leapMonth(year);
    for (let month = 1; month <= 12; month++) {
      day += lunarMonthDays(year, month, false) ?? 0;
      if (month === leap) {
        day += lunarMonthDays(year, month, true) ?? 0;
      }
    }
    starts.push(day);
  }
  return starts;
}

const NEW_YEAR_DAYS: number[] = newYearDays();

export function lunarToSolar(year: number, month: number, day: number, isLeap: boolean): Date | null {
  const days = lunarMonthDays(year, month, isLeap);
  if (days === null || !Number.isInteger(day) || day < 1 || day > days) {
    return null;
  }
  let index = NEW_YEAR_DAYS[year - LUNAR_MIN_YEAR] + day - 1;
  const leap = leapMonth(year);
  for (let current = 1; current < month; current++) {
    index += lunarMonthDays(year, current, false) ?? 0;
    if (current === leap) {
      index += lunarMonthDays(year, current, true) ?? 0;
    }
  }
  if (isLeap) {
    index += lunarMonthDays(year, month, false) ?? 0;
  }
  const dayUtc = new Date(index * CALENDAR_DAY_MS);
  return new Date(dayUtc.getUTCFullYear(), dayUtc.getUTCMonth(), dayUtc.getUTCDate());
}

export function solarToLunar(date: Date): LunarDate | null {
  const index = localDayIndex(date);
  let low = 0;
  let high = NEW_YEAR_DAYS.length - 1;
  if (!Number.isFinite(index) || index < NEW_YEAR_DAYS[low] || index >= NEW_YEAR_DAYS[high]) {
    return null;
  }
  while (low + 1 < high) {
    const mid = Math.floor((low + high) / 2);
    if (index < NEW_YEAR_DAYS[mid]) {
      high = mid;
    } else {
      low = mid;
    }
  }
  const year = LUNAR_MIN_YEAR + low;
  let offset = index - NEW_YEAR_DAYS[low];
  for (let month = 1; month <= 12; month++) {
    const regularDays = lunarMonthDays(year, month, false) ?? 0;
    if (offset < regularDays) {
      return { year: year, month: month, day: offset + 1, isLeap: false };
    }
    offset -= regularDays;
    const leapDays = lunarMonthDays(year, month, true) ?? 0;
    if (offset < leapDays) {
      return { year: year, month: month, day: offset + 1, isLeap: true };
    }
    offset -= leapDays;
  }
  return null;
}

export function lunarDayLabel(date: Date): LunarDayLabel | null {
  const lunar = solarToLunar(date);
  if (lunar === null) {
    return null;
  }
  if (!lunar.isLeap) {
    const festival = FESTIVALS[`${lunar.month}-${lunar.day}`];
    if (festival !== undefined) {
      return { text: festival, festival: true };
    }
  }
  const lastMonthIsLeap = leapMonth(lunar.year) === 12;
  if (lunar.month === 12 && lunar.isLeap === lastMonthIsLeap &&
    lunar.day === lunarMonthDays(lunar.year, 12, lunar.isLeap)) {
    return { text: '除夕', festival: true };
  }
  return {
    text: lunar.day === 1 ? lunarMonthName(lunar.month, lunar.isLeap) : lunarDayName(lunar.day),
    festival: false
  };
}
