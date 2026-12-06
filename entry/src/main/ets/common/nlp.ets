import { RepeatMode } from '../models/kinds';
import { createDefaultRecurringRow } from '../models/syncModels';
import { computeSingleReminderTime, nextReminderCursor, normalizeReminderOffsets } from './due';
import { normalizeProject, normalizeTags } from './normalize';
import {
  applyRecurringDraft, createDefaultRecurringDraft, formatRecurringRule, maxAdvanceDays, RecurringDraft,
  WEEKDAY_MASK_WEEKEND
} from './recurrence';
import { addDays, addMinutes, formatDateTime, formatTimeHM, now, parseBusinessDateTime } from './time';

export interface ParsedQuickTask {
  title: string;
  tags: string[];
  project: string;
  priority: number;
  urgent: boolean;
  reminderTime: string | null;
  dueAt: string | null;
  reminderOffsets: number[] | null;
  recurringDraft: RecurringDraft | null;
  recurringRuleSummary: string;
}

function removeMatch(value: string, match: RegExpExecArray): string {
  return value.slice(0, match.index) + ' ' + value.slice(match.index + match[0].length);
}

function priorityValue(value: string): number {
  switch (value) {
    case '高':
    case '3': return 3;
    case '中':
    case '2': return 2;
    default: return 1;
  }
}

const CN_DIGITS: Record<string, number> = {
  '零': 0, '〇': 0, '一': 1, '二': 2, '两': 2, '三': 3, '四': 4, '五': 5,
  '六': 6, '七': 7, '八': 8, '九': 9
};
const NUMBER: string = '(?:\\d+|[零〇一二两三四五六七八九十]{1,3})';
const WEEK_WORD: string = '(?:周|星期|礼拜)';
const WEEKDAY: string = '[一二三四五六日天七1-7]';
const WEEKDAY_LIST: string = WEEKDAY + '(?:(?:\\s*[、,，和及至到~\\-]\\s*(?:' + WEEK_WORD +
  ')?|' + WEEK_WORD + ')' + WEEKDAY + '|[一二三四五六日天七])*';
const LUNAR_MONTH: string = '(正|冬|腊|十[一二]?|[一二三四五六七八九]|\\d{1,2})\\s*月\\s*';
const LUNAR_DAY: string = '(初[一二三四五六七八九十]|廿[一二三四五六七八九]|二十|三十|' +
  '十[一二三四五六七八九]?|[一二三四五六七八九]|\\d{1,2})(?!\\d)';
const LEAD_ITEM: string = '(?:' + NUMBER + '|半)?\\s*个?\\s*(?:分钟|小时|钟头|天)';

interface QuickRuleMatch {
  draft: RecurringDraft;
  token: RegExpExecArray;
}

interface QuickClockMatch {
  hour: number;
  minute: number;
  token: RegExpExecArray;
  prefixLength: number;
}

function parseQuickNumber(value: string): number {
  if (/^\d+$/.test(value)) {
    return Number(value);
  }
  const parts = value.split('十');
  if (parts.length === 1) {
    return CN_DIGITS[value] ?? Number.NaN;
  }
  if (parts.length !== 2) {
    return Number.NaN;
  }
  const tens = parts[0] === '' ? 1 : CN_DIGITS[parts[0]];
  const ones = parts[1] === '' ? 0 : CN_DIGITS[parts[1]];
  return tens * 10 + ones;
}

function parseLunarQuickDate(token: RegExpExecArray, draft: RecurringDraft): QuickRuleMatch | null {
  const monthText = token[2];
  const dayText = token[3];
  const month = monthText === '正' ? 1 : monthText === '冬' ? 11 : monthText === '腊' ? 12 : parseQuickNumber(monthText);
  const day = dayText.startsWith('初') ? parseQuickNumber(dayText.slice(1)) :
    dayText.startsWith('廿') ? 20 + parseQuickNumber(dayText.slice(1)) : parseQuickNumber(dayText);
  if (!(month >= 1 && month <= 12 && day >= 1 && day <= 30)) {
    return null;
  }
  draft.repeatMode = RepeatMode.LUNAR_YEARLY;
  draft.scheduleMonth = month;
  draft.scheduleDay = day;
  draft.lunarLeap = token[1] !== undefined;
  return { draft: draft, token: token };
}

function quickWeekday(value: string): number {
  return value === '天' || value === '日' ? 7 : parseQuickNumber(value);
}

function quickWeekdayMask(value: string): number {
  const weekdays = value.replace(new RegExp(WEEK_WORD, 'g'), '');
  let mask = 0;
  const ranges = new RegExp('(' + WEEKDAY + ')\\s*[至到~\\-]\\s*(' + WEEKDAY + ')', 'g');
  const remaining = weekdays.replace(ranges, (_range: string, from: string, to: string): string => {
    const end = quickWeekday(to);
    for (let day = quickWeekday(from); day <= end; day++) {
      mask |= 1 << (day - 1);
    }
    return '';
  });
  for (const day of remaining.match(new RegExp(WEEKDAY, 'g')) ?? []) {
    mask |= 1 << (quickWeekday(day) - 1);
  }
  return mask;
}

function parseExtendedQuickRule(title: string, draft: RecurringDraft): QuickRuleMatch | null {
  const lunar = new RegExp('(?:每年\\s*)?(?:农历|阴历)\\s*(闰)?\\s*' + LUNAR_MONTH + LUNAR_DAY +
    '\\s*[日号]?').exec(title);
  if (lunar !== null) {
    return parseLunarQuickDate(lunar, draft);
  }
  const plainPattern = new RegExp('(?:每年\\s*)?(闰)?\\s*' + LUNAR_MONTH + LUNAR_DAY + '\\s*[日号]?', 'g');
  let plain = plainPattern.exec(title);
  while (plain !== null) {
    if (plain[1] !== undefined || /^[正冬腊]$/.test(plain[2]) || /^[初廿]/.test(plain[3])) {
      return parseLunarQuickDate(plain, draft);
    }
    plain = plainPattern.exec(title);
  }
  const yearly = new RegExp('每年\\s*的?\\s*(' + NUMBER + ')\\s*(?:月|[-/.])\\s*(' + NUMBER +
    ')\\s*[日号]?').exec(title);
  if (yearly !== null) {
    const month = parseQuickNumber(yearly[1]);
    const day = parseQuickNumber(yearly[2]);
    if (month >= 1 && month <= 12 && day >= 1 && day <= new Date(2000, month, 0).getDate()) {
      draft.repeatMode = RepeatMode.YEARLY;
      draft.scheduleMonth = month;
      draft.scheduleDay = day;
      return { draft: draft, token: yearly };
    }
  }
  const weeks = new RegExp('(?:(每隔)\\s*(' + NUMBER + ')\\s*个?|每\\s*(' + NUMBER + ')\\s*个?|(隔))\\s*' +
    WEEK_WORD + '\\s*的?\\s*(?:' + WEEK_WORD + ')?\\s*(' + WEEKDAY_LIST + ')').exec(title);
  if (weeks !== null) {
    const interval = weeks[4] ? 2 : weeks[1] ? parseQuickNumber(weeks[2]) + 1 : parseQuickNumber(weeks[3]);
    const mask = quickWeekdayMask(weeks[5]);
    if (interval >= 2 && interval <= 52 && mask !== 0) {
      draft.repeatMode = RepeatMode.EVERY_N_WEEKS;
      draft.repeatInterval = interval;
      draft.scheduleWeekdays = mask;
      return { draft: draft, token: weeks };
    }
  }
  const months = new RegExp('(?:(每隔)\\s*(' + NUMBER + ')\\s*个\\s*月|每\\s*(' + NUMBER +
    ')\\s*个\\s*月|每个?(季度)|每(半年))\\s*的?\\s*(' + NUMBER + ')\\s*[日号]').exec(title);
  if (months !== null) {
    const interval = months[4] ? 3 : months[5] ? 6 :
      months[1] ? parseQuickNumber(months[2]) + 1 : parseQuickNumber(months[3]);
    const day = parseQuickNumber(months[6]);
    if (interval >= 2 && interval <= 12 && day >= 1 && day <= 31) {
      draft.repeatMode = RepeatMode.EVERY_N_MONTHS;
      draft.repeatInterval = interval;
      draft.scheduleDay = day;
      return { draft: draft, token: months };
    }
  }
  return null;
}

function parseQuickRule(title: string, ref: Date): QuickRuleMatch | null {
  const draft = createDefaultRecurringDraft(ref);
  const extended = parseExtendedQuickRule(title, draft);
  if (extended !== null) {
    return extended;
  }
  const interval = new RegExp('每(?:隔)?\\s*(' + NUMBER + '|半)?\\s*个?\\s*(分钟|小时|钟头)').exec(title);
  if (interval !== null) {
    const amount = interval[1] === '半' ? 0.5 : interval[1] ? parseQuickNumber(interval[1]) : 1;
    const minutes = Math.round(amount * (interval[2] === '分钟' ? 1 : 60));
    if (Number.isSafeInteger(minutes) && minutes > 0) {
      draft.intervalMinutes = minutes;
      return { draft: draft, token: interval };
    }
  }
  const monthly = new RegExp('每个?月\\s*(' + NUMBER + ')\\s*[日号]').exec(title);
  if (monthly !== null) {
    const day = parseQuickNumber(monthly[1]);
    if (day >= 1 && day <= 31) {
      draft.repeatMode = RepeatMode.MONTHLY;
      draft.scheduleDay = day;
      return { draft: draft, token: monthly };
    }
  }
  const lastWorkday = /每个?月的?(?:最后一个?|末的?|底的?)工作日/.exec(title);
  if (lastWorkday !== null) {
    draft.repeatMode = RepeatMode.MONTHLY_LAST_WORKDAY;
    return { draft: draft, token: lastWorkday };
  }
  const lastDay = /每个?月的?(?:最后一[天日]|月?末|月?底)/.exec(title);
  if (lastDay !== null) {
    draft.repeatMode = RepeatMode.MONTHLY_LAST_DAY;
    return { draft: draft, token: lastDay };
  }
  const workday = /每个?工作日|(?:^|\s)工作日(?:每天)?/.exec(title);
  if (workday !== null) {
    draft.repeatMode = RepeatMode.WORKDAY;
    return { draft: draft, token: workday };
  }
  const weekend = /每个?周末/.exec(title);
  if (weekend !== null) {
    draft.repeatMode = RepeatMode.WEEKLY;
    draft.scheduleWeekdays = WEEKDAY_MASK_WEEKEND;
    return { draft: draft, token: weekend };
  }
  const weekly = new RegExp('每个?' + WEEK_WORD + '(' + WEEKDAY_LIST + ')').exec(title);
  if (weekly !== null) {
    draft.scheduleWeekdays = quickWeekdayMask(weekly[1]);
    if (draft.scheduleWeekdays !== 0) {
      draft.repeatMode = RepeatMode.WEEKLY;
      return { draft: draft, token: weekly };
    }
  }
  const daily = /每[天日]|天天/.exec(title);
  if (daily !== null) {
    draft.repeatMode = RepeatMode.DAILY;
    return { draft: draft, token: daily };
  }
  return null;
}

function parseQuickClock(title: string): QuickClockMatch | null {
  const clock = /(^|[^\d:：])(\d{1,2})[:：]([0-5]\d)(?![\d:：])/.exec(title);
  if (clock !== null && Number(clock[2]) < 24) {
    return { hour: Number(clock[2]), minute: Number(clock[3]), token: clock, prefixLength: clock[1].length };
  }
  const spoken = new RegExp('(凌晨|早上|上午|中午|下午|傍晚|晚上)?\\s*(' + NUMBER +
    ')\\s*[点时](?!间|钟头)(?:\\s*(半|一刻|三刻|(' + NUMBER + ')\\s*分))?').exec(title);
  if (spoken !== null) {
    let hour = parseQuickNumber(spoken[2]);
    const minute = spoken[3] === '半' ? 30 : spoken[3] === '一刻' ? 15 : spoken[3] === '三刻' ? 45 :
      spoken[4] ? parseQuickNumber(spoken[4]) : 0;
    if (hour >= 0 && hour < 24 && minute >= 0 && minute < 60) {
      if (/^(下午|傍晚|晚上|中午)$/.test(spoken[1] ?? '') && hour < 12) {
        hour += 12;
      }
      return { hour: hour, minute: minute, token: spoken, prefixLength: 0 };
    }
  }
  return null;
}

function withoutQuickClock(title: string, clock: QuickClockMatch): string {
  return title.slice(0, clock.token.index + clock.prefixLength) + ' ' +
    title.slice(clock.token.index + clock.token[0].length);
}

function parseQuickLeadList(value: string): number[] {
  const pattern = new RegExp('(' + NUMBER + '|半)?\\s*个?\\s*(分钟|小时|钟头|天)', 'g');
  const offsets: number[] = [];
  let item = pattern.exec(value);
  while (item !== null) {
    const amount = item[1] === '半' ? 0.5 : item[1] ? parseQuickNumber(item[1]) : 1;
    const unit = item[2] === '分钟' ? 1 : item[2] === '天' ? 1440 : 60;
    offsets.push(Math.round(amount * unit));
    item = pattern.exec(value);
  }
  return normalizeReminderOffsets(offsets);
}

export function parseQuickTaskInput(raw: string, ref: Date = now()): ParsedQuickTask {
  const tags: string[] = [];
  const tagPattern: RegExp = /(^|[\s,，、])([#＃]+[^\s#＃@＠!！,，、]+)/;
  let title = raw;
  let tagMatch = tagPattern.exec(title);
  while (tagMatch !== null) {
    tags.push(tagMatch[2]);
    title = removeMatch(title, tagMatch);
    tagMatch = tagPattern.exec(title);
  }

  const projectMatch = /(^|[\s,，、])([@＠]+[^\s@＠#＃!！,，、]+)/.exec(title);
  let project = '';
  if (projectMatch !== null) {
    project = normalizeProject(projectMatch[2]);
    title = removeMatch(title, projectMatch);
  }

  const priorityMatch = /(^|[\s,，、])[!！]([高中低123])(?=$|[\s,，、])/.exec(title);
  let priority = 0;
  if (priorityMatch !== null) {
    priority = priorityValue(priorityMatch[2]);
    title = removeMatch(title, priorityMatch);
  }

  const urgentMatch = /(^|[\s,，、])[!！]?加急(?=$|[\s:：,，、])/.exec(title);
  if (urgentMatch !== null) {
    title = removeMatch(title, urgentMatch);
  }

  const rule = parseQuickRule(title, ref);
  if (rule !== null) {
    title = removeMatch(title, rule.token);
    const advance = new RegExp('提前\\s*(' + NUMBER + ')\\s*天(?:提醒(?:我)?)?').exec(title);
    if (advance !== null) {
      const days = parseQuickNumber(advance[1]);
      if (days >= 1 && days <= maxAdvanceDays(rule.draft.repeatMode, rule.draft.repeatInterval)) {
        rule.draft.advanceDays = days;
        title = removeMatch(title, advance);
      }
    }
    const clock = parseQuickClock(title);
    if (clock !== null) {
      const time = new Date(ref.getTime());
      time.setHours(clock.hour, clock.minute, 0, 0);
      rule.draft.scheduleTime = formatTimeHM(time);
      title = withoutQuickClock(title, clock);
    }
    rule.draft.description = cleanQuickTitle(title);
    rule.draft.tagsText = normalizeTags(tags).join(',');
    const row = createDefaultRecurringRow('', formatDateTime(ref));
    applyRecurringDraft(row, rule.draft, ref);
    return {
      title: rule.draft.description,
      tags: normalizeTags(tags),
      project: project,
      priority: priority,
      urgent: urgentMatch !== null,
      reminderTime: null,
      dueAt: null,
      reminderOffsets: null,
      recurringDraft: rule.draft,
      recurringRuleSummary: formatRecurringRule(row)
    };
  }

  const lead = new RegExp('提前\\s*(' + LEAD_ITEM + '(?:\\s*[、,，和及与跟]\\s*' + LEAD_ITEM +
    ')*)(?:\\s*提醒(?:我)?)?').exec(title);
  const offsets = lead === null ? [] : parseQuickLeadList(lead[1]);
  // 保留提前量的位置，直到确认识别到了对应的截止时间。
  const timeInput = lead === null || offsets.length === 0 ? title :
    title.slice(0, lead.index) + ' '.repeat(lead[0].length) + title.slice(lead.index + lead[0].length);
  let target: Date | null = null;
  const relative = /(\d+)\s*(分钟|小时)\s*后/.exec(timeInput);
  if (relative !== null) {
    const minutes = Number(relative[1]) * (relative[2] === '小时' ? 60 : 1);
    const candidate = addMinutes(ref, minutes);
    if (Number.isFinite(candidate.getTime()) && candidate.getFullYear() <= 9999) {
      candidate.setSeconds(0, 0);
      target = candidate;
      title = removeMatch(timeInput, relative);
    }
  }

  if (target === null) {
    const day = /(今天|明天|后天)/.exec(timeInput);
    const clock = parseQuickClock(timeInput);
    if (day !== null || clock !== null) {
      const offset = day === null || day[0] === '今天' ? 0 : day[0] === '明天' ? 1 : 2;
      target = addDays(ref, offset);
      target.setHours(clock?.hour ?? 9, clock?.minute ?? 0, 0, 0);
      title = clock !== null ? withoutQuickClock(timeInput, clock) : timeInput;
      if (day !== null) {
        title = title.replace(day[0], ' ');
      } else if (target.getTime() <= ref.getTime()) {
        target = addDays(target, 1);
      }
    }
  }

  let reminderTime = target === null ? null : formatDateTime(target);
  const explicitDue = target === null ? null : /(?:截止(?:时间|日期)?(?:到|于|是)?|DDL)[:：]?/i.exec(title);
  if (explicitDue !== null) {
    title = removeMatch(title, explicitDue);
  }
  const dueAt = explicitDue !== null || offsets.length > 0 ? reminderTime : null;
  let reminderOffsets: number[] | null = null;
  if (dueAt !== null && target !== null && offsets.length > 0) {
    if (offsets.length === 1) {
      reminderTime = computeSingleReminderTime(dueAt, offsets[0]);
    } else {
      reminderTime = nextReminderCursor(dueAt, offsets, ref);
      const next = parseBusinessDateTime(reminderTime);
      if (next !== null && next.getTime() > ref.getTime()) {
        reminderOffsets = offsets;
      } else if (target.getTime() > ref.getTime()) {
        reminderTime = null;
      }
    }
  }
  return {
    title: cleanQuickTitle(title),
    tags: normalizeTags(tags),
    project: project,
    priority: priority,
    urgent: urgentMatch !== null,
    reminderTime: reminderTime,
    dueAt: dueAt,
    reminderOffsets: reminderOffsets,
    recurringDraft: null,
    recurringRuleSummary: ''
  };
}

function cleanQuickTitle(title: string): string {
  return title.replace(/\s+/g, ' ')
    .replace(/^[\s,，、。:：;；—-]+|[\s,，、。:：;；—-]+$/g, '')
    .replace(/^(?:提醒我|提醒|记得)\s*/, '').trim();
}
