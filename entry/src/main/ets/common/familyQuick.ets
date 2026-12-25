// 家庭日历快速添加自然语言解析（v3.2.27），对齐主仓库 `src/workbench/apps/family/quick.ts`。

import {
  addYmdDays,
  familyDefaultReminders,
  formatYmd,
  isFamilyPersonActive,
  normalizeFamilyReminders,
  parseYmd,
  weekdayOfYmd
} from './familyRules';
import { solarToLunar } from './lunar';
import { parseQuickTaskInput } from './nlp';
import { RecurringDraft, WEEKDAY_MASK_WORKDAYS } from './recurrence';
import { formatTimeHM, now, parseBusinessDateTime } from './time';
import { FamilyEntryKind, FamilyPerson, FamilyRule } from '../models/familyModels';

export interface FamilyQuickEntry {
  title: string;
  kind: FamilyEntryKind;
  startDate: string | null;
  startTime: string | null;
  endDate: string | null;
  endTime: string | null;
  rule: FamilyRule | null;
  people: string[];
  reminders: number[];
  warning: string;
}

export interface FamilyQuickParseOptions {
  people: ReadonlyArray<FamilyPerson>;
  ref?: Date;
  defaultDate?: string | null;
  kind?: FamilyEntryKind | null;
}

interface MentionTakeResult {
  rest: string;
  ids: string[];
}

interface NameMatchHit {
  id: string;
  at: number;
}

interface RepeatConversion {
  rule: FamilyRule | null;
  startDate: string;
  warning: string;
}

interface DateRangeMatch {
  whole: string;
  from: string;
  to: string;
}

const NUM = '(?:\\d{1,2}|[零一二两三四五六七八九十]{1,3})';
const PERIOD = '(?:凌晨|早上|早晨|上午|中午|下午|傍晚|晚上|晚间|夜里|夜间)';
const TO = '\\s*(?:到|至|-|–|—|~|～)\\s*';
const CLOCK = `(?:\\d{1,2}\\s*[:：]\\s*\\d{2}|${NUM}\\s*[点时](?:\\s*(?:半|一刻|三刻|${NUM}\\s*分?))?)`;
const CLOCK_RANGE = new RegExp(`(${PERIOD})?\\s*(${CLOCK}|\\d{1,2})${TO}(${PERIOD})?\\s*(${CLOCK})`);
const DATE_RANGE = new RegExp(`(${NUM})\\s*月\\s*(${NUM})\\s*[日号]?${TO}(?:(${NUM})\\s*月\\s*)?(${NUM})\\s*[日号]`);
const WEEK_RANGE = new RegExp(
  `((?:下下|下|这|本)?(?:周|星期|礼拜)[一二三四五六日天])${TO}((?:下下|下|这|本)?(?:周|星期|礼拜)[一二三四五六日天])`
);
const ALL_DAY = /(?:全天|一整天|整天)/;
const SINGLE_MONTH_DAY = new RegExp(`(${NUM})\\s*月\\s*(${NUM})\\s*[日号]`);
const SINGLE_WEEKDAY = /(下下|下|这|本)?(?:周|星期|礼拜)([一二三四五六日天])/;
const HAS_CLOCK = new RegExp(`${CLOCK}|${PERIOD}|[今明后][早晚]|[早晚]|分钟|小时|钟头`);
const HAS_EXPLICIT_DATE = /(?:今天|今日|明天|明日|后天|大后天|下下?[周星期礼拜]|[这本]?[周星期礼拜][一二三四五六日天]|\d{4}[-\/年]\d{1,2}|\d{1,2}\s*月\s*\d{1,2}|[零一二两三四五六七八九十]{1,3}\s*月\s*[零一二两三四五六七八九十]{1,3}|农历|月底|月末)/;

function parseSmallCnNumber(raw: string): number {
  const trimmed = raw.trim();
  if (/^\d+$/.test(trimmed)) {
    return Number(trimmed);
  }
  const digits: Record<string, number> = {
    '零': 0, '一': 1, '二': 2, '两': 2, '三': 3, '四': 4, '五': 5, '六': 6, '七': 7, '八': 8, '九': 9
  };
  if (trimmed === '十') {
    return 10;
  }
  const tenIdx = trimmed.indexOf('十');
  if (tenIdx >= 0) {
    const left = tenIdx === 0 ? 1 : (digits[trimmed.slice(0, tenIdx)] ?? 0);
    const right = tenIdx === trimmed.length - 1 ? 0 : (digits[trimmed.slice(tenIdx + 1)] ?? 0);
    return left * 10 + right;
  }
  return digits[trimmed] ?? 0;
}

function parseWeekdayToken(prefix: string, dayChar: string, ref: Date): string | null {
  const map: Record<string, number> = { '一': 1, '二': 2, '三': 3, '四': 4, '五': 5, '六': 6, '日': 7, '天': 7 };
  const targetWd = map[dayChar];
  if (targetWd === undefined) {
    return null;
  }
  const todayYmd = formatYmd(ref);
  const currentWd = weekdayOfYmd(todayYmd);
  let delta = targetWd - currentWd;
  if (prefix === '下') {
    delta += 7;
  } else if (prefix === '下下') {
    delta += 14;
  } else if (prefix === '') {
    if (delta < 0) {
      delta += 7;
    }
  }
  return addYmdDays(todayYmd, delta);
}

function parseMonthDayToken(monthRaw: string, dayRaw: string, ref: Date): string | null {
  const m = parseSmallCnNumber(monthRaw);
  const d = parseSmallCnNumber(dayRaw);
  if (m < 1 || m > 12 || d < 1 || d > 31) {
    return null;
  }
  const year = ref.getFullYear();
  const today = formatYmd(ref);
  const pad2 = (v: number): string => (v < 10 ? '0' + v.toString() : v.toString());
  const candidate = `${year}-${pad2(m)}-${pad2(d)}`;
  if (parseYmd(candidate) === null) {
    return null;
  }
  if (candidate < today) {
    const nextYear = `${year + 1}-${pad2(m)}-${pad2(d)}`;
    if (parseYmd(nextYear) !== null) {
      return nextYear;
    }
  }
  return candidate;
}

const MARKS = '#＃@＠!！';

function protectMarks(text: string): string {
  let out = '';
  for (let i = 0; i < text.length; i++) {
    const ch = text.charAt(i);
    const idx = MARKS.indexOf(ch);
    out += idx >= 0 ? String.fromCharCode(0xe000 + idx) : ch;
  }
  return out;
}

function unprotectMarks(text: string): string {
  let out = '';
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code >= 0xe000 && code < 0xe000 + MARKS.length) {
      out += MARKS.charAt(code - 0xe000);
    } else {
      out += text.charAt(i);
    }
  }
  return out;
}

function parseTimeFragment(text: string, ref: Date): Date | null {
  const parsed = parseQuickTaskInput(text, ref);
  return parseBusinessDateTime(parsed.reminderTime ?? parsed.dueAt);
}

function nextMatchingDate(fromYmd: string, match: (ymd: string) => boolean, limit: number = 800): string {
  let key = fromYmd;
  for (let i = 0; i < limit; i++) {
    if (match(key)) {
      return key;
    }
    key = addYmdDays(key, 1);
  }
  return fromYmd;
}

function maskToWeekdays(mask: number): number[] {
  const out: number[] = [];
  for (let day = 1; day <= 7; day++) {
    if ((mask & (1 << (day - 1))) !== 0) {
      out.push(day);
    }
  }
  return out.length > 0 ? out : [1];
}

function convertRecurringDraft(draft: RecurringDraft, fromYmd: string): RepeatConversion {
  const countWarning = draft.remainingCount !== null && draft.remainingCount > 0 ?
    '家庭日历不支持“共几次”，可在编辑框里设置结束日期' : '';
  const until = draft.endsOn !== null && draft.endsOn.length > 0 ? draft.endsOn : null;
  const repeatInterval = draft.repeatInterval !== undefined && draft.repeatInterval >= 1 ?
    Math.trunc(draft.repeatInterval) : 1;
  const scheduleMonth = draft.scheduleMonth !== undefined && draft.scheduleMonth >= 1 ?
    draft.scheduleMonth : 1;
  switch (draft.repeatMode) {
    case 'DAILY':
      return {
        rule: { freq: 'daily', interval: 1, weekdays: [], until: until },
        startDate: fromYmd,
        warning: countWarning
      };
    case 'WORKDAY': {
      const weekdays = maskToWeekdays(WEEKDAY_MASK_WORKDAYS);
      return {
        rule: { freq: 'weekly', interval: 1, weekdays: weekdays, until: until },
        startDate: nextMatchingDate(fromYmd, (k: string): boolean => weekdays.includes(weekdayOfYmd(k))),
        warning: countWarning.length > 0 ? countWarning : '按周一至周五重复，不避开法定节假日'
      };
    }
    case 'WEEKLY': {
      const weekdays = maskToWeekdays(draft.scheduleWeekdays);
      return {
        rule: { freq: 'weekly', interval: 1, weekdays: weekdays, until: until },
        startDate: nextMatchingDate(fromYmd, (k: string): boolean => weekdays.includes(weekdayOfYmd(k))),
        warning: countWarning
      };
    }
    case 'EVERY_N_WEEKS': {
      const weekdays = maskToWeekdays(draft.scheduleWeekdays);
      return {
        rule: { freq: 'weekly', interval: repeatInterval, weekdays: weekdays, until: until },
        startDate: nextMatchingDate(fromYmd, (k: string): boolean => weekdays.includes(weekdayOfYmd(k))),
        warning: countWarning
      };
    }
    case 'MONTHLY': {
      const targetDay = draft.scheduleDay;
      return {
        rule: { freq: 'monthly', interval: 1, weekdays: [], until: until },
        startDate: nextMatchingDate(fromYmd, (k: string): boolean => (parseYmd(k)?.getDate() ?? 0) === targetDay),
        warning: countWarning
      };
    }
    case 'MONTHLY_LAST_DAY':
      return {
        rule: { freq: 'monthly', interval: 1, weekdays: [], until: until },
        startDate: nextMatchingDate(fromYmd, (k: string): boolean => (parseYmd(k)?.getDate() ?? 0) === 31),
        warning: countWarning
      };
    case 'EVERY_N_MONTHS': {
      const targetDay = draft.scheduleDay;
      return {
        rule: { freq: 'monthly', interval: repeatInterval, weekdays: [], until: until },
        startDate: nextMatchingDate(fromYmd, (k: string): boolean => (parseYmd(k)?.getDate() ?? 0) === targetDay),
        warning: countWarning
      };
    }
    case 'YEARLY': {
      const m = scheduleMonth;
      const day = draft.scheduleDay;
      return {
        rule: { freq: 'yearly', interval: 1, weekdays: [], until: until },
        startDate: nextMatchingDate(fromYmd, (k: string): boolean => {
          const d = parseYmd(k);
          return d !== null && d.getMonth() + 1 === m && d.getDate() === day;
        }, 1500),
        warning: countWarning
      };
    }
    case 'LUNAR_YEARLY': {
      const m = scheduleMonth;
      const day = draft.scheduleDay;
      return {
        rule: { freq: 'lunarYearly', interval: 1, weekdays: [], until: until },
        startDate: nextMatchingDate(fromYmd, (k: string): boolean => {
          const d = parseYmd(k);
          if (d === null) {
            return false;
          }
          const lunar = solarToLunar(d);
          return lunar !== null && !lunar.isLeap && lunar.month === m && lunar.day === day;
        }, 1500),
        warning: countWarning
      };
    }
    default:
      return {
        rule: null,
        startDate: fromYmd,
        warning: '家庭日历不支持这种重复方式，已按不重复处理'
      };
  }
}

function takeMentions(text: string, people: ReadonlyArray<FamilyPerson>): MentionTakeResult {
  const ids: string[] = [];
  let rest = text;
  const marks: string[] = ['@', '＠'];
  for (const person of people) {
    for (const mark of marks) {
      const token = mark + person.name;
      if (rest.includes(token)) {
        rest = rest.split(token).join(' ');
        if (!ids.includes(person.id)) {
          ids.push(person.id);
        }
      }
    }
  }
  return { rest: rest, ids: ids };
}

function findNamesInTitle(title: string, people: ReadonlyArray<FamilyPerson>): string[] {
  const hits: NameMatchHit[] = [];
  let probe = title;
  for (const person of people) {
    if (Array.from(person.name).length <= 1) {
      continue;
    }
    const at = probe.indexOf(person.name);
    if (at < 0) {
      continue;
    }
    hits.push({ id: person.id, at: at });
    probe = probe.split(person.name).join('\u0000'.repeat(person.name.length));
  }
  hits.sort((a: NameMatchHit, b: NameMatchHit): number => a.at - b.at);
  return hits.map<string>((h: NameMatchHit): string => h.id);
}

export function parseFamilyQuickInput(input: string, options: FamilyQuickParseOptions): FamilyQuickEntry {
  const ref = options.ref ?? now();
  const today = formatYmd(ref);
  const activePeople = options.people
    .filter((p: FamilyPerson): boolean => isFamilyPersonActive(p))
    .sort((a: FamilyPerson, b: FamilyPerson): number => b.name.length - a.name.length);
  const mentioned = takeMentions(input.trim(), activePeople);
  let text = protectMarks(mentioned.rest);
  let endTime: string | null = null;
  let endDate: string | null = null;
  let warning = '';

  const allDayWord = ALL_DAY.test(text);
  if (allDayWord) {
    text = text.replace(ALL_DAY, ' ');
  }

  // 时间段：如 “下午3点到5点”“14:00-15:30”
  const clocks = CLOCK_RANGE.exec(text);
  if (clocks !== null) {
    const whole = clocks[0];
    const period = clocks[1] ?? '';
    const rawStart = clocks[2] ?? '';
    const endPeriod = clocks[3] ?? '';
    const rawEnd = clocks[4] ?? '';
    const startPart = /^\d+$/.test(rawStart) ? `${rawStart}点` : rawStart;
    const fromDt = parseTimeFragment(`明天${period}${startPart}`, ref);
    const candidates: string[] = endPeriod.length > 0 ? [endPeriod] : [period, '下午'];
    let toDt: Date | null = null;
    for (const cand of candidates) {
      const dt = parseTimeFragment(`明天${cand}${rawEnd}`, ref);
      if (fromDt !== null && dt !== null && dt.getTime() > fromDt.getTime()) {
        toDt = dt;
        break;
      }
    }
    if (fromDt !== null && toDt !== null) {
      endTime = formatTimeHM(toDt);
      text = text.replace(whole, `${period}${startPart} `);
    }
  }

  // 日期段：如 “10月1日到3日”“周五到周日”
  let explicitDate: string | null = null;
  const dates = DATE_RANGE.exec(text);
  const weeks = dates !== null ? null : WEEK_RANGE.exec(text);
  let range: DateRangeMatch | null = null;
  if (dates !== null) {
    const fromYmd = parseMonthDayToken(dates[1], dates[2], ref);
    const toYmd = parseMonthDayToken(dates[3] ?? dates[1], dates[4], ref);
    if (fromYmd !== null && toYmd !== null && toYmd > fromYmd) {
      explicitDate = fromYmd;
      endDate = toYmd;
      text = text.replace(dates[0], ' ');
    }
  } else if (weeks !== null && !/[每逐]\s*(?:个)?\s*$/.test(text.slice(0, weeks.index))) {
    range = { whole: weeks[0], from: weeks[1], to: weeks[2] };
    const mFrom = SINGLE_WEEKDAY.exec(range.from);
    const mTo = SINGLE_WEEKDAY.exec(range.to);
    if (mFrom !== null && mTo !== null) {
      const fromYmd = parseWeekdayToken(mFrom[1] ?? '', mFrom[2], ref);
      let toYmd = parseWeekdayToken(mTo[1] ?? '', mTo[2], ref);
      if (fromYmd !== null && toYmd !== null) {
        if (toYmd <= fromYmd) {
          toYmd = addYmdDays(toYmd, 7);
        }
        explicitDate = fromYmd;
        endDate = toYmd;
        text = text.replace(range.whole, ' ');
      }
    }
  }

  // 非重复语句里的单次日期词（“周六”“下周三”“10月1日”“大后天”），先提取并从文本移除。
  if (explicitDate === null && !/[每逐]\s*(?:个)?/.test(text)) {
    const mdMatch = SINGLE_MONTH_DAY.exec(text);
    if (mdMatch !== null) {
      const ymd = parseMonthDayToken(mdMatch[1], mdMatch[2], ref);
      if (ymd !== null) {
        explicitDate = ymd;
        text = text.replace(mdMatch[0], ' ');
      }
    } else {
      const wdMatch = SINGLE_WEEKDAY.exec(text);
      if (wdMatch !== null) {
        const ymd = parseWeekdayToken(wdMatch[1] ?? '', wdMatch[2], ref);
        if (ymd !== null) {
          explicitDate = ymd;
          text = text.replace(wdMatch[0], ' ');
        }
      } else if (text.includes('大后天')) {
        explicitDate = addYmdDays(today, 3);
        text = text.replace('大后天', ' ');
      }
    }
  }

  const parsed = parseQuickTaskInput(text, ref);
  const saidClock = HAS_CLOCK.test(text);
  const saidDate = explicitDate !== null || HAS_EXPLICIT_DATE.test(text) || range !== null;
  const relative = /(?:\d|[零一二两三四五六七八九十])+\s*(?:分钟|小时|钟头)后/.test(text);
  const at = parseBusinessDateTime(parsed.dueAt ?? parsed.reminderTime);
  let startDate: string | null = null;
  let startTime: string | null = null;
  let rule: FamilyRule | null = null;
  const extraReminders: number[] = [];

  if (parsed.recurringDraft !== null) {
    const draft = parsed.recurringDraft;
    startTime = saidClock ? draft.scheduleTime : null;
    const defaultDate = options.defaultDate ?? null;
    const baseFrom = defaultDate !== null && defaultDate > today ? defaultDate : today;
    const effectiveFrom = startTime !== null && baseFrom === today && startTime <= formatTimeHM(ref) ?
      addYmdDays(today, 1) : baseFrom;
    const converted = convertRecurringDraft(draft, effectiveFrom);
    rule = converted.rule;
    startDate = converted.startDate;
    warning = converted.warning;
    const advanceDays = draft.advanceDays;
    if (advanceDays !== undefined && advanceDays > 0) {
      extraReminders.push(advanceDays * 1440 - (startTime !== null ? 0 : 540));
    }
  } else if (at !== null) {
    startTime = saidClock ? formatTimeHM(at) : null;
    startDate = explicitDate ?? formatYmd(at);
    if (!saidDate && !relative && options.defaultDate !== null && options.defaultDate !== undefined &&
      options.defaultDate.length > 0) {
      startDate = options.defaultDate;
    }
  } else if (explicitDate !== null) {
    startDate = explicitDate;
  } else {
    startDate = options.defaultDate ?? null;
  }

  if (startTime === null) {
    endTime = null;
  }
  if (endDate !== null && startTime !== null && endTime === null) {
    startTime = null;
  }
  if (endDate !== null && startDate !== null && endDate <= startDate) {
    endDate = null;
  }

  const kind: FamilyEntryKind = options.kind ?? (endTime !== null || endDate !== null || allDayWord ? 'event' : 'todo');
  if (kind === 'event' && startDate === null) {
    startDate = today;
  }
  if (kind === 'todo') {
    endTime = null;
    endDate = null;
  }

  const spoken: number[] = [];
  if (parsed.reminderOffsets !== null && parsed.reminderOffsets.length > 0) {
    for (const m of parsed.reminderOffsets) {
      spoken.push(startTime !== null ? m : m - 540);
    }
  }
  const baseReminders = spoken.length > 0 ? spoken : familyDefaultReminders(kind, startDate !== null, startTime === null);
  const title = unprotectMarks(parsed.title).trim();
  const combinedPeople: string[] = [];
  for (const id of mentioned.ids.concat(findNamesInTitle(title, activePeople))) {
    if (!combinedPeople.includes(id)) {
      combinedPeople.push(id);
    }
  }

  return {
    title: title,
    kind: kind,
    startDate: startDate,
    startTime: startTime,
    endDate: endDate,
    endTime: endTime,
    rule: rule,
    people: combinedPeople,
    reminders: startDate !== null ? normalizeFamilyReminders(extraReminders.concat(baseReminders)) : [],
    warning: warning
  };
}
