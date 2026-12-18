import { isExtendedRepeatMode, isKnownRepeatMode, parseRepeatMode, RepeatMode, RepeatModeValue, TaskStatus } from '../models/kinds';
import { cloneRecurringRow, createDefaultRecurringRow, SyncRecurringTaskRow } from '../models/syncModels';
import { MAX_REPEAT_OPTIONS_BYTES } from './constants';
import { isChinaWorkday } from './holidays';
import { utf8Length } from './jsonFields';
import { leapMonth, lunarDayName, lunarMonthDays, lunarMonthName, lunarToSolar, LUNAR_MAX_YEAR,
  LUNAR_MIN_YEAR, solarToLunar } from './lunar';
import { tagsToDb } from './normalize';
import { addDays, addMinutes, compareBusinessDateTime, formatDate, formatDateTime,
  localDayIndex, now, parseBusinessDateTime } from './time';

export const MAX_REPEAT_COUNT: number = 9999;
export const MAX_REST_PERIODS: number = 6;
export const WEEKDAY_MASK_ALL: number = 0x7f;
export const WEEKDAY_MASK_WORKDAYS: number = 0x1f;
export const WEEKDAY_MASK_WEEKEND: number = 0x60;
export const WORKDAY_ONLY_HINT: string = '遇法定节假日和周末跳过，调休上班日照常提醒';
export const REST_PERIODS_HINT: string = '落在休息时段的提醒直接跳过，结束后不补，其余仍按原来的间隔';
export const ADVANCE_WORKDAY_HINT: string = '提前的那天是周末或法定节假日时继续往前，在最近的工作日提醒';

export interface RestPeriod {
  start: string;
  end: string;
}

const DEFAULT_REST_PERIODS: RestPeriod[] = [
  { start: '12:00', end: '14:00' },
  { start: '18:00', end: '19:00' },
  { start: '22:00', end: '08:00' }
];
const ALL_RESTING_ERROR: string = '按这个间隔，提醒全部落在休息时段内，请调整间隔或休息时段';
const MAX_REST_STEPS: number = 2 * 24 * 60 + 1;

export interface RepeatModeOption {
  value: RepeatModeValue;
  label: string;
}

export const REPEAT_MODE_OPTIONS: RepeatModeOption[] = [
  { value: RepeatMode.INTERVAL_RANGE, label: '区间间隔' },
  { value: RepeatMode.DAILY, label: '每天固定时间' },
  { value: RepeatMode.WORKDAY, label: '法定工作日' },
  { value: RepeatMode.WEEKLY, label: '每周固定时间' },
  { value: RepeatMode.MONTHLY, label: '每月固定时间' },
  { value: RepeatMode.MONTHLY_LAST_DAY, label: '每月最后一天' },
  { value: RepeatMode.MONTHLY_LAST_WORKDAY, label: '每月最后一个工作日' },
  { value: RepeatMode.YEARLY, label: '每年公历' },
  { value: RepeatMode.LUNAR_YEARLY, label: '每年农历' },
  { value: RepeatMode.EVERY_N_WEEKS, label: '每隔几周' },
  { value: RepeatMode.EVERY_N_MONTHS, label: '每隔几个月' },
  { value: RepeatMode.CRON, label: 'Cron 表达式' }
];

export interface RecurringDraft {
  description: string;
  repeatMode: RepeatModeValue;
  intervalMinutes: number;
  startTime: string;
  endTime: string;
  scheduleTime: string;
  scheduleWeekdays: number;
  scheduleDay: number;
  cronExpression: string;
  tagsText: string;
  endsOn: string;
  remainingCount: number | null;
  // 现有编辑页仍会提交旧格式草稿，工厂和读库转换会填满这些字段。
  scheduleMonth?: number;
  lunarLeap?: boolean;
  lunarIncludeLeap?: boolean;
  repeatInterval?: number;
  anchorDate?: string;
  anchorMonth?: string;
  advanceDays?: number;
  advanceWorkday?: boolean;
  sinceYear?: number | null;
  workdayOnly?: boolean;
  todoOnTrigger?: boolean;
  restPeriods?: RestPeriod[];
}

export interface PreparedRecurringResult {
  row: SyncRecurringTaskRow | null;
  error: string | null;
}

const READ_ONLY_MODE_ERROR: string = '该循环模式当前版本仅支持只读展示';
const NO_WORKDAY_OCCURRENCE: string =
  '该规则在可预见的时间内都不会落在法定工作日，请取消“仅法定工作日生效”或修改规则';
const WEEKDAY_LABELS: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
const CRON_WEEKDAYS: string[] = ['SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT'];
const CRON_MONTHS: string[] = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];

export function describeRepeatMode(value: RepeatModeValue): string {
  const mode = parseRepeatMode(value);
  const option = REPEAT_MODE_OPTIONS.find((item: RepeatModeOption): boolean => item.value === mode);
  return option?.label ?? `需升级（${value}）`;
}

export function supportsWorkdayOnly(mode: RepeatModeValue): boolean {
  return isKnownRepeatMode(mode) && mode !== RepeatMode.WORKDAY && mode !== RepeatMode.MONTHLY_LAST_WORKDAY;
}

export const TODO_ON_TRIGGER_HINT = '到点时新建一条待办：标题为提醒描述，当天 17:30 截止（晚于 17:30 则次日），出现在便签集合；一天最多一条，删掉的不会再生成';

export function supportsTodoOnTrigger(mode: RepeatModeValue): boolean {
  return isKnownRepeatMode(mode) && mode !== RepeatMode.INTERVAL_RANGE;
}

export function isTodoOnTriggerRecurring(row: SyncRecurringTaskRow): boolean {
  return supportsTodoOnTrigger(parseRepeatMode(row.repeatMode)) && parseRepeatOptions(row.repeatOptions).todoOnTrigger === true;
}

export function isWorkdayOnlyRecurring(row: SyncRecurringTaskRow): boolean {
  return supportsWorkdayOnly(parseRepeatMode(row.repeatMode)) && parseRepeatOptions(row.repeatOptions).workdayOnly === true;
}

export function isAdvanceWorkdayRecurring(row: SyncRecurringTaskRow): boolean {
  const options = parseRepeatOptions(row.repeatOptions);
  return options.advanceWorkday === true && (options.advanceDays ?? 0) > 0;
}

export function nextRestPeriod(current: ReadonlyArray<RestPeriod>): RestPeriod {
  for (const preset of DEFAULT_REST_PERIODS) {
    if (!current.some((item: RestPeriod): boolean => item.start === preset.start)) {
      return { start: preset.start, end: preset.end };
    }
  }
  return { start: DEFAULT_REST_PERIODS[0].start, end: DEFAULT_REST_PERIODS[0].end };
}

export function formatRestPeriods(periods: ReadonlyArray<RestPeriod>): string {
  if (periods.length === 0) {
    return '';
  }
  const segments: string[] = [];
  for (const period of periods) {
    segments.push(`${period.start} - ${period.end}`);
  }
  return `${segments.join('、')} 不提醒`;
}

export function restPeriodsOf(row: SyncRecurringTaskRow): RestPeriod[] {
  if (parseRepeatMode(row.repeatMode) !== RepeatMode.INTERVAL_RANGE) {
    return [];
  }
  return parseRepeatOptions(row.repeatOptions).restPeriods ?? [];
}

export function isTimeInRestPeriod(period: RestPeriod, date: Date): boolean {
  const start = clockMinutes(period.start);
  const end = clockMinutes(period.end);
  if (start === null || end === null || start === end) {
    return false;
  }
  const minute = minutesOfDay(date);
  return start < end ? minute >= start && minute < end : minute >= start || minute < end;
}

export function isRestingTime(row: SyncRecurringTaskRow, date: Date): boolean {
  const periods = restPeriodsOf(row);
  for (const period of periods) {
    if (isTimeInRestPeriod(period, date)) {
      return true;
    }
  }
  return false;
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

function recurringWeekdayMask(row: SyncRecurringTaskRow): number {
  const mask = (row.scheduleWeekdays ?? 0) & WEEKDAY_MASK_ALL;
  return mask !== 0 || row.scheduleWeekday === null ? mask : weekdaysToMask([row.scheduleWeekday]);
}

export function createDefaultRecurringDraft(ref: Date = now()): RecurringDraft {
  return {
    description: '',
    repeatMode: RepeatMode.INTERVAL_RANGE,
    intervalMinutes: 60,
    startTime: '08:00',
    endTime: '17:30',
    scheduleTime: '09:00',
    scheduleWeekdays: WEEKDAY_MASK_WORKDAYS,
    scheduleDay: 1,
    cronExpression: '0 9 * * *',
    tagsText: '',
    endsOn: '',
    remainingCount: null,
    scheduleMonth: ref.getMonth() + 1,
    lunarLeap: false,
    lunarIncludeLeap: false,
    repeatInterval: 2,
    anchorDate: weekMondayOf(ref),
    anchorMonth: monthKeyOf(ref),
    advanceDays: 0,
    advanceWorkday: false,
    sinceYear: null,
    workdayOnly: false,
    todoOnTrigger: false,
    restPeriods: []
  };
}

function datePart(value: string | null): string {
  return value?.trim().slice(0, 10) ?? '';
}

export function recurringDraftFromRow(row: SyncRecurringTaskRow, ref: Date = now()): RecurringDraft {
  const options = parseRepeatOptions(row.repeatOptions);
  const mode = parseRepeatMode(row.repeatMode);
  return {
    description: row.description,
    repeatMode: parseRepeatMode(row.repeatMode),
    intervalMinutes: row.intervalMinutes,
    startTime: row.startTime ?? '',
    endTime: row.endTime ?? '',
    scheduleTime: row.scheduleTime ?? '09:00',
    scheduleWeekdays: recurringWeekdayMask(row) || WEEKDAY_MASK_WORKDAYS,
    scheduleDay: row.scheduleDay ?? 1,
    cronExpression: row.cronExpression ?? '',
    tagsText: row.tags,
    endsOn: datePart(row.endsOn),
    remainingCount: row.remainingCount,
    scheduleMonth: options.month ?? ref.getMonth() + 1,
    lunarLeap: options.leap ?? false,
    lunarIncludeLeap: options.includeLeap ?? false,
    repeatInterval: options.interval ?? 2,
    anchorDate: mode === RepeatMode.EVERY_N_WEEKS ? options.anchor ?? weekMondayOf(ref) : weekMondayOf(ref),
    anchorMonth: mode === RepeatMode.EVERY_N_MONTHS ? options.anchor ?? monthKeyOf(ref) : monthKeyOf(ref),
    advanceDays: options.advanceDays ?? 0,
    advanceWorkday: options.advanceWorkday === true,
    sinceYear: options.sinceYear ?? null,
    workdayOnly: options.workdayOnly === true,
    todoOnTrigger: isTodoOnTriggerRecurring(row),
    restPeriods: cloneRestPeriods(options.restPeriods)
  };
}

function isRecurringDate(value: string): boolean {
  return value.length === 10 && parseBusinessDateTime(`${value}T00:00`) !== null;
}

export function isRecurringEnded(row: SyncRecurringTaskRow): boolean {
  if (row.remainingCount !== null && row.remainingCount <= 0) {
    return true;
  }
  const end = datePart(row.endsOn);
  return isRecurringDate(end) && parseBusinessDateTime(row.nextTrigger) !== null && datePart(row.nextTrigger) > end;
}

function normalizeRecurringClock(value: string | null): string | null {
  const parts = /^(\d{1,2}):(\d{1,2})(?::[0-5]\d)?$/.exec(value?.trim() ?? '');
  if (parts === null || Number(parts[1]) > 23 || Number(parts[2]) > 59) {
    return null;
  }
  return `${parts[1].padStart(2, '0')}:${parts[2].padStart(2, '0')}`;
}

export function formatRecurringRule(row: SyncRecurringTaskRow): string {
  const options = parseRepeatOptions(row.repeatOptions);
  const rule = formatBaseRecurringRule(row, options);
  const advance = options.advanceDays ?? 0;
  const avoid = options.advanceWorkday === true ? '，避开非工作日' : '';
  const withAdvance = advance > 0 ? `${rule}（提前 ${advance} 天${avoid}）` : rule;
  const withWorkday = isWorkdayOnlyRecurring(row) ? withAdvance + ' · 仅工作日' : withAdvance;
  return isTodoOnTriggerRecurring(row) ? withWorkday + ' · 生成待办' : withWorkday;
}

function formatBaseRecurringRule(row: SyncRecurringTaskRow, options: RepeatOptionsData): string {
  const time = normalizeRecurringClock(row.scheduleTime) ?? '-';
  switch (parseRepeatMode(row.repeatMode)) {
    case RepeatMode.DAILY: return `每天 ${time}`;
    case RepeatMode.WEEKLY: return `${weekdayMaskToLabels(recurringWeekdayMask(row)).join('、') || '-'} ${time}`;
    case RepeatMode.WORKDAY: return `法定工作日 ${time}`;
    case RepeatMode.MONTHLY: return `每月 ${row.scheduleDay || '-'} 日 ${time}`;
    case RepeatMode.MONTHLY_LAST_DAY: return `每月最后一天 ${time}`;
    case RepeatMode.MONTHLY_LAST_WORKDAY: return `每月最后一个工作日 ${time}`;
    case RepeatMode.YEARLY: return `每年 ${options.month ?? '-'} 月 ${row.scheduleDay ?? '-'} 日 ${time}`;
    case RepeatMode.LUNAR_YEARLY: {
      const month = lunarMonthName(options.month ?? 0, options.leap === true);
      const day = lunarDayName(row.scheduleDay ?? 0);
      const suffix = options.includeLeap === true && options.leap !== true ? '（含闰月）' : '';
      return `每年农历${month}${day}${suffix} ${time}`;
    }
    case RepeatMode.EVERY_N_WEEKS: {
      return `每 ${options.interval ?? '-'} 周${describeEveryWeeksDays(recurringWeekdayMask(row))} ${time}`;
    }
    case RepeatMode.EVERY_N_MONTHS: {
      const interval = options.interval === 3 ? '每季度' : `每 ${options.interval ?? '-'} 个月`;
      return `${interval} ${row.scheduleDay ?? '-'} 日 ${time}`;
    }
    case RepeatMode.CRON: return row.cronExpression || '-';
    case RepeatMode.INTERVAL_RANGE: {
      const start = normalizeRecurringClock(row.startTime) ?? '00:00';
      const end = normalizeRecurringClock(row.endTime) ?? '23:59';
      const rest = formatRestPeriods(options.restPeriods ?? []);
      return `每 ${row.intervalMinutes} 分钟（${start} - ${end}${rest !== '' ? '，' + rest : ''}）`;
    }
    default: return `需升级（${row.repeatMode}）`;
  }
}

function describeEveryWeeksDays(mask: number): string {
  switch (mask) {
    case WEEKDAY_MASK_ALL: return '每天';
    case WEEKDAY_MASK_WORKDAYS: return '的周一至周五';
    case WEEKDAY_MASK_WEEKEND: return '的周末';
    case 0: return '的-';
    default: {
      const days = weekdayMaskToLabels(mask).map<string>((name: string): string => name.slice(1));
      return `的周${days.join('、')}`;
    }
  }
}

export function formatRecurringEnd(row: SyncRecurringTaskRow, ref: Date = now()): string {
  const parts: string[] = [];
  const end = datePart(row.endsOn);
  if (isRecurringDate(end)) {
    const year = Number(end.slice(0, 4));
    const yearLabel = year === ref.getFullYear() ? '' : `${year}年`;
    parts.push(`到 ${yearLabel}${Number(end.slice(5, 7))}月${Number(end.slice(8, 10))}日`);
  }
  if (row.remainingCount !== null) {
    parts.push(`剩 ${Math.max(0, row.remainingCount)} 次`);
  }
  return parts.join('，');
}

function validateRecurringRule(draft: RecurringDraft): string | null {
  if (draft.repeatMode === RepeatMode.INTERVAL_RANGE) {
    if (!Number.isFinite(draft.intervalMinutes) || draft.intervalMinutes < 1) {
      return '间隔分钟数必须大于 0';
    }
    const start = normalizeRecurringClock(draft.startTime);
    const end = normalizeRecurringClock(draft.endTime);
    if ((start === null && draft.startTime.trim() !== '') || (end === null && draft.endTime.trim() !== '')) {
      return '开始和结束时间格式无效，应为 HH:MM';
    }
    if (start !== null && end !== null && start > end) {
      return '开始时间不能晚于结束时间';
    }
    return validateRestPeriods(draft.restPeriods);
  }
  if (draft.repeatMode === RepeatMode.CRON) {
    return draft.cronExpression.trim() === '' ? 'Cron 表达式不能为空' : null;
  }
  if (normalizeRecurringClock(draft.scheduleTime) === null) {
    return '触发时间格式无效，应为 HH:MM';
  }
  if (isExtendedRepeatMode(draft.repeatMode)) {
    return validateExtendedRule(draft);
  }
  if (draft.repeatMode === RepeatMode.WEEKLY) {
    const mask = draft.scheduleWeekdays;
    if (!Number.isInteger(mask) || mask < 0 || mask > WEEKDAY_MASK_ALL) {
      return '每周模式中的周几无效';
    }
    return mask === 0 ? '每周模式至少需要选择一天' : null;
  }
  if (draft.repeatMode === RepeatMode.MONTHLY &&
    (!Number.isInteger(draft.scheduleDay) || draft.scheduleDay < 1 || draft.scheduleDay > 31)) {
    return '每月模式中的几号必须是 1 到 31 之间的整数';
  }
  return null;
}

export function validateRecurringDraft(draft: RecurringDraft): string | null {
  if (draft.description.trim() === '') {
    return '请输入循环提醒内容';
  }
  if (!isKnownRepeatMode(draft.repeatMode)) {
    return '未知的循环模式';
  }
  const ruleError = validateRecurringRule(draft);
  if (ruleError !== null) {
    return ruleError;
  }
  const endsOn = draft.endsOn.trim();
  if (endsOn !== '' && !isRecurringDate(endsOn)) {
    return '结束日期格式无效';
  }
  const count = draft.remainingCount;
  if (count !== null && (!Number.isInteger(count) || count < 0 || count > MAX_REPEAT_COUNT)) {
    return `次数需为 0 到 ${MAX_REPEAT_COUNT} 之间的整数`;
  }
  if (isAnnualMode(draft.repeatMode) && draft.sinceYear !== null && draft.sinceYear !== undefined &&
    !inRange(draft.sinceYear, 1, 9999)) {
    return '起始年份无效';
  }
  const maximum = maxAdvanceDays(draft.repeatMode, draft.repeatInterval);
  if (!inRange(draft.advanceDays ?? 0, 0, maximum)) {
    return maximum === 0 ? '该循环模式不支持提前提醒' : `提前天数最多 ${maximum} 天`;
  }
  return null;
}

export function applyRecurringDraft(row: SyncRecurringTaskRow, draft: RecurringDraft, base: Date = now()): void {
  const mode = draft.repeatMode;
  const interval = draft.intervalMinutes;
  row.description = draft.description.trim();
  row.repeatMode = mode;
  row.intervalMinutes = Number.isFinite(interval) ? Math.max(1, Math.trunc(interval)) : 1;
  row.startTime = mode === RepeatMode.INTERVAL_RANGE ? normalizeRecurringClock(draft.startTime) : null;
  row.endTime = mode === RepeatMode.INTERVAL_RANGE ? normalizeRecurringClock(draft.endTime) : null;
  row.scheduleTime = mode === RepeatMode.INTERVAL_RANGE || mode === RepeatMode.CRON ?
    null : normalizeRecurringClock(draft.scheduleTime);
  row.scheduleWeekdays = mode === RepeatMode.WEEKLY || mode === RepeatMode.EVERY_N_WEEKS ? draft.scheduleWeekdays : null;
  row.scheduleWeekday = row.scheduleWeekdays === null ? null : earliestWeekdayFromMask(row.scheduleWeekdays);
  row.scheduleDay = mode === RepeatMode.MONTHLY || mode === RepeatMode.EVERY_N_MONTHS || isAnnualMode(mode) ?
    draft.scheduleDay : null;
  row.cronExpression = mode === RepeatMode.CRON ? draft.cronExpression.trim() : null;
  row.tags = tagsToDb(draft.tagsText.split(/[,，]/));
  row.endsOn = draft.endsOn.trim() || null;
  row.remainingCount = draft.remainingCount;
  const anchorDay = parseBusinessDateTime((draft.anchorDate || weekMondayOf(base)) + 'T00:00:00');
  const options: RepeatOptionsData = {
    month: draft.scheduleMonth,
    leap: draft.lunarLeap,
    includeLeap: draft.lunarIncludeLeap,
    interval: draft.repeatInterval,
    anchor: mode === RepeatMode.EVERY_N_WEEKS && anchorDay !== null ?
      weekMondayOf(anchorDay) : draft.anchorMonth || monthKeyOf(base),
    advanceDays: draft.advanceDays,
    advanceWorkday: draft.advanceWorkday,
    sinceYear: draft.sinceYear ?? undefined,
    workdayOnly: draft.workdayOnly,
    todoOnTrigger: draft.todoOnTrigger,
    restPeriods: draft.restPeriods
  };
  row.repeatOptions = serializeRepeatOptions(mode, options, row.repeatOptions);
}

function prepareRecurringTrigger(row: SyncRecurringTaskRow, base: Date): PreparedRecurringResult {
  const result = computeRawOccurrence(row, base);
  if (result.next === null) {
    const fallback = parseRepeatMode(row.repeatMode) === RepeatMode.CRON ?
      'Cron 表达式无效或没有未来触发时间' : '无法计算下次提醒时间';
    return { row: null, error: result.error ?? fallback };
  }
  row.nextTrigger = result.next;
  return { row: row, error: null };
}

export function prepareCreateRecurring(draft: RecurringDraft, base: Date = now(), id?: string,
  timestamp?: string): PreparedRecurringResult {
  const error = validateRecurringDraft(draft);
  if (error !== null) {
    return { row: null, error: error };
  }
  const row = createDefaultRecurringRow(id, timestamp ?? formatDateTime(base));
  applyRecurringDraft(row, draft, base);
  const prepared = prepareRecurringTrigger(row, base);
  if (prepared.row !== null && isRecurringEnded(row)) {
    const reason = row.remainingCount === 0 ? '提醒次数需大于 0' :
      `结束日期早于第一次提醒（${row.nextTrigger.replace('T', ' ')}）`;
    return { row: null, error: reason };
  }
  return prepared;
}

export function prepareUpdateRecurring(existing: SyncRecurringTaskRow, draft: RecurringDraft,
  base: Date = now()): PreparedRecurringResult {
  if (!isKnownRepeatMode(parseRepeatMode(existing.repeatMode))) {
    return { row: null, error: READ_ONLY_MODE_ERROR };
  }
  const merged = parseRepeatMode(existing.repeatMode) === draft.repeatMode ? inheritDraftOptions(draft, existing, base) : draft;
  const error = validateRecurringDraft(merged);
  if (error !== null) {
    return { row: null, error: error };
  }
  const row = cloneRecurringRow(existing);
  applyRecurringDraft(row, merged, base);
  const prepared = prepareRecurringTrigger(row, base);
  if (prepared.row !== null) {
    const wasEnded = existing.isPaused && isRecurringEnded(existing);
    row.isPaused = isRecurringEnded(row) || (existing.isPaused && !wasEnded);
  }
  return prepared;
}

export function prepareResumeRecurring(existing: SyncRecurringTaskRow, base: Date = now()): PreparedRecurringResult {
  if (!isKnownRepeatMode(parseRepeatMode(existing.repeatMode))) {
    return { row: null, error: READ_ONLY_MODE_ERROR };
  }
  const row = cloneRecurringRow(existing);
  const prepared = prepareRecurringTrigger(row, base);
  if (prepared.row !== null) {
    if (isRecurringEnded(row)) {
      return { row: null, error: `已到结束条件（${formatRecurringEnd(row, base)}），请先编辑结束条件` };
    }
    row.isPaused = false;
  }
  return prepared;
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

// 调度沿用旧行为，遇到无法解析的结束日期时停止常规提醒。
function regularEnded(row: SyncRecurringTaskRow, candidateDay: string): boolean {
  if (row.remainingCount !== null && row.remainingCount <= 0) {
    return true;
  }
  const end = row.endsOn?.trim() ?? '';
  if (end === '') {
    return false;
  }
  const date = parseBusinessDateTime(end.length === 10 ? end + 'T00:00' : end);
  return date === null || candidateDay > formatDate(date);
}

export function effectiveRecurringTrigger(row: SyncRecurringTaskRow): string | null {
  if (row.deletedAt !== null || !isKnownRepeatMode(parseRepeatMode(row.repeatMode))) {
    return null;
  }
  const next = parseBusinessDateTime(row.nextTrigger);
  const regular = row.isPaused || next === null || regularEnded(row, formatDate(next)) ||
    skipNonWorkday(row, next) || isRestingTime(row, next) ? null : row.nextTrigger;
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
  const mask = recurringWeekdayMask(row);
  const maxDays = mode === RepeatMode.WORKDAY ? 60 : mode === RepeatMode.WEEKLY ? 7 : 1;
  for (let offset = 0; offset <= maxDays; offset++) {
    const candidate = atMinute(addDays(base, offset), minute);
    if (candidate.getTime() <= base.getTime()) {
      continue;
    }
    if (mode === RepeatMode.WEEKLY && (mask & (1 << ((candidate.getDay() + 6) % 7))) === 0) {
      continue;
    }
    if (mode === RepeatMode.WORKDAY && !isChinaWorkday(candidate)) {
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
      while (!isChinaWorkday(end)) {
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

interface BaseOccurrenceResult {
  next: Date | null;
  error: string | null;
}

function intervalNextWithRest(row: SyncRecurringTaskRow, base: Date): BaseOccurrenceResult {
  const periods = restPeriodsOf(row);
  let next = intervalNext(row, base);
  if (next === null || periods.length === 0) {
    return { next: next, error: null };
  }
  for (let step = 0; step < MAX_REST_STEPS; step++) {
    let resting = false;
    for (const period of periods) {
      if (isTimeInRestPeriod(period, next)) {
        resting = true;
        break;
      }
    }
    if (!resting) {
      return { next: next, error: null };
    }
    const following = intervalNext(row, next);
    if (following === null) {
      return { next: null, error: null };
    }
    next = following;
  }
  return { next: null, error: ALL_RESTING_ERROR };
}

function baseOccurrence(row: SyncRecurringTaskRow, mode: RepeatModeValue, base: Date): BaseOccurrenceResult {
  let next: Date | null = null;
  if (mode === RepeatMode.INTERVAL_RANGE) {
    const intervalResult = intervalNextWithRest(row, base);
    if (intervalResult.error !== null) {
      return intervalResult;
    }
    next = intervalResult.next;
  } else if (mode === RepeatMode.CRON) {
    next = cronNext(row.cronExpression, base);
  } else {
    const minute = clockMinutes(row.scheduleTime);
    if (minute === null) {
      return { next: null, error: null };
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
      case RepeatMode.YEARLY:
      case RepeatMode.LUNAR_YEARLY:
      case RepeatMode.EVERY_N_WEEKS:
      case RepeatMode.EVERY_N_MONTHS:
        next = extendedNext(mode, row, base, minute);
        break;
      default:
        return { next: null, error: null };
    }
  }
  if (next === null || !Number.isFinite(next.getTime()) || next.getTime() <= base.getTime()) {
    return { next: null, error: null };
  }
  // 秒精度的存储值同样必须严格晚于基准。
  return { next: compareBusinessDateTime(formatDateTime(next), formatDateTime(base)) > 0 ? next : null, error: null };
}

function endOfLocalDay(date: Date): Date {
  const end = new Date(date.getTime());
  end.setHours(23, 59, 59, 0);
  return end;
}

function skipNonWorkday(row: SyncRecurringTaskRow, date: Date): boolean {
  return !isChinaWorkday(date) && isWorkdayOnlyRecurring(row);
}

interface RawRecurringOccurrence {
  next: string | null;
  error: string | null;
}

function computeRawOccurrence(row: SyncRecurringTaskRow, base: Date): RawRecurringOccurrence {
  if (row.deletedAt !== null || !Number.isFinite(base.getTime())) {
    return { next: null, error: null };
  }
  const mode = parseRepeatMode(row.repeatMode);
  let result = baseOccurrence(row, mode, base);
  if (result.error !== null) {
    return { next: null, error: result.error };
  }
  let next = result.next;
  if (next !== null && skipNonWorkday(row, next)) {
    const limit = localDayIndex(base) + (isAnnualMode(mode) ? 30 : 2) * 366;
    while (next !== null && localDayIndex(next) <= limit) {
      if (isChinaWorkday(next)) {
        return { next: formatDateTime(next), error: null };
      }
      result = baseOccurrence(row, mode, endOfLocalDay(next));
      if (result.error !== null) {
        return { next: null, error: result.error };
      }
      next = result.next;
    }
    return { next: null, error: NO_WORKDAY_OCCURRENCE };
  }
  return { next: next === null ? null : formatDateTime(next), error: null };
}

export function computeRawNextTrigger(row: SyncRecurringTaskRow, base: Date = now()): string | null {
  return computeRawOccurrence(row, base).next;
}

export function computeNextTrigger(row: SyncRecurringTaskRow, base: Date = now()): string | null {
  const next = computeRawNextTrigger(row, base);
  return next === null || regularEnded(row, datePart(next)) ? null : next;
}

export interface RepeatOptionsData {
  month?: number;
  lunar?: boolean;
  leap?: boolean;
  includeLeap?: boolean;
  interval?: number;
  anchor?: string;
  advanceDays?: number;
  advanceWorkday?: boolean;
  sinceYear?: number;
  workdayOnly?: boolean;
  todoOnTrigger?: boolean;
  restPeriods?: RestPeriod[];
}

const RULE_KEYS: string[] = ['month', 'leap', 'includeLeap', 'interval', 'anchor', 'advanceDays', 'advanceWorkday',
  'sinceYear', 'workdayOnly', 'todoOnTrigger', 'restPeriods'];

export const ADVANCE_DAYS_OPTIONS: number[] = [0, 1, 2, 3, 7, 14, 30];

function inRange(value: number, min: number, max: number): boolean {
  return Number.isInteger(value) && value >= min && value <= max;
}

function isAnnualMode(mode: RepeatModeValue): boolean {
  return mode === RepeatMode.YEARLY || mode === RepeatMode.LUNAR_YEARLY;
}

export function maxAdvanceDays(mode: RepeatModeValue, interval: number = 2): number {
  switch (mode) {
    case RepeatMode.MONTHLY:
    case RepeatMode.MONTHLY_LAST_DAY:
    case RepeatMode.MONTHLY_LAST_WORKDAY:
      return 14;
    case RepeatMode.EVERY_N_WEEKS:
      return Math.min(30, Math.max(0, 7 * interval - 1));
    case RepeatMode.EVERY_N_MONTHS:
    case RepeatMode.YEARLY:
    case RepeatMode.LUNAR_YEARLY:
      return 30;
    default:
      return 0;
  }
}

function readRepeatOptions(raw: string | null | undefined): Record<string, Object | null> | null {
  if (raw === undefined || raw === null || utf8Length(raw) > MAX_REPEAT_OPTIONS_BYTES) {
    return null;
  }
  try {
    const value = JSON.parse(raw) as Record<string, Object | null> | null;
    return value !== null && typeof value === 'object' && !Array.isArray(value) ? value : null;
  } catch {
    return null;
  }
}

function optionInteger(value: Object | null | undefined): number | undefined {
  return typeof value === 'number' && Number.isInteger(value) ? value : undefined;
}

function optionBoolean(value: Object | null | undefined): boolean | undefined {
  return typeof value === 'boolean' ? value : undefined;
}

function cloneRestPeriods(periods: ReadonlyArray<RestPeriod> | undefined): RestPeriod[] {
  if (periods === undefined || periods.length === 0) {
    return [];
  }
  const result: RestPeriod[] = [];
  for (const period of periods) {
    result.push({ start: period.start, end: period.end });
  }
  return result;
}

function normalizeRestPeriods(periods: ReadonlyArray<RestPeriod> | undefined): RestPeriod[] {
  if (periods === undefined || periods.length === 0) {
    return [];
  }
  const normalized: RestPeriod[] = [];
  for (const item of periods) {
    const start = normalizeRecurringClock(item.start);
    const end = normalizeRecurringClock(item.end);
    if (start === null || end === null || start === end) {
      continue;
    }
    normalized.push({ start: start, end: end });
  }
  normalized.sort((a: RestPeriod, b: RestPeriod): number =>
    a.start !== b.start ? a.start.localeCompare(b.start) : a.end.localeCompare(b.end));
  const deduped: RestPeriod[] = [];
  for (const item of normalized) {
    const prev = deduped.length > 0 ? deduped[deduped.length - 1] : null;
    if (prev !== null && prev.start === item.start && prev.end === item.end) {
      continue;
    }
    deduped.push(item);
    if (deduped.length >= MAX_REST_PERIODS) {
      break;
    }
  }
  return deduped;
}

function validateRestPeriods(periods: ReadonlyArray<RestPeriod> | undefined): string | null {
  if (periods === undefined || periods.length === 0) {
    return null;
  }
  const seen = new Set<string>();
  for (const item of periods) {
    if (item.start.trim() === '' || item.end.trim() === '') {
      return '请填写休息时段的开始和结束时间';
    }
    const start = normalizeRecurringClock(item.start);
    const end = normalizeRecurringClock(item.end);
    if (start === null || end === null) {
      return '休息时段格式无效，应为 HH:MM';
    }
    if (start === end) {
      return '休息时段的开始和结束不能相同';
    }
    seen.add(`${start}-${end}`);
  }
  return seen.size > MAX_REST_PERIODS ? `休息时段最多 ${MAX_REST_PERIODS} 段` : null;
}

function parseRawRestPeriods(value: Object | null | undefined): RestPeriod[] | undefined {
  if (!Array.isArray(value)) {
    return undefined;
  }
  const items = value as Array<Object | null>;
  const raw: RestPeriod[] = [];
  for (const item of items) {
    if (item === null || typeof item !== 'object') {
      continue;
    }
    const record = item as Record<string, Object | null>;
    const start = record['start'];
    const end = record['end'];
    if (typeof start === 'string' && typeof end === 'string') {
      raw.push({ start: start, end: end });
    }
  }
  const normalized = normalizeRestPeriods(raw);
  return normalized.length > 0 ? normalized : undefined;
}

export function parseRepeatOptions(raw: string | null | undefined): RepeatOptionsData {
  const data = readRepeatOptions(raw);
  if (data === null) {
    const empty: RepeatOptionsData = {};
    return empty;
  }
  const anchor = data['anchor'];
  return {
    month: optionInteger(data['month']),
    lunar: optionBoolean(data['lunar']),
    leap: optionBoolean(data['leap']),
    includeLeap: optionBoolean(data['includeLeap']),
    interval: optionInteger(data['interval']),
    anchor: typeof anchor === 'string' ? anchor : undefined,
    advanceDays: optionInteger(data['advanceDays']),
    advanceWorkday: optionBoolean(data['advanceWorkday']),
    sinceYear: optionInteger(data['sinceYear']),
    workdayOnly: optionBoolean(data['workdayOnly']),
    todoOnTrigger: optionBoolean(data['todoOnTrigger']),
    restPeriods: parseRawRestPeriods(data['restPeriods'])
  };
}

export function serializeRepeatOptions(mode: RepeatModeValue, data: RepeatOptionsData,
  existingRaw?: string | null): string | null {
  if (!isKnownRepeatMode(mode)) {
    return existingRaw ?? null;
  }
  const options: RepeatOptionsData = {};
  if (supportsWorkdayOnly(mode) && data.workdayOnly === true) {
    options.workdayOnly = true;
  }
  if (supportsTodoOnTrigger(mode) && data.todoOnTrigger === true) {
    options.todoOnTrigger = true;
  }
  if (mode === RepeatMode.INTERVAL_RANGE) {
    const rest = normalizeRestPeriods(data.restPeriods);
    if (rest.length > 0) {
      options.restPeriods = rest;
    }
  }
  if (isAnnualMode(mode)) {
    options.month = data.month;
    options.sinceYear = data.sinceYear;
    if (mode === RepeatMode.LUNAR_YEARLY) {
      options.lunar = data.lunar;
      if (data.leap === true) {
        options.leap = true;
      } else if (data.includeLeap === true) {
        options.includeLeap = true;
      }
    }
  }
  if (mode === RepeatMode.EVERY_N_WEEKS || mode === RepeatMode.EVERY_N_MONTHS) {
    options.interval = data.interval;
    options.anchor = data.anchor;
  }
  const advance = data.advanceDays ?? 0;
  if (inRange(advance, 1, maxAdvanceDays(mode, data.interval))) {
    options.advanceDays = advance;
    if (data.advanceWorkday === true) {
      options.advanceWorkday = true;
    }
  }
  const fields: string[] = [];
  const encoded = JSON.stringify(options).slice(1, -1);
  if (encoded !== '') {
    fields.push(encoded);
  }
  const previous = readRepeatOptions(existingRaw);
  if (previous !== null) {
    for (const key of Object.keys(previous)) {
      // lunar 是协议的可选提示，Rust 核心不把它当成按模式清理的规则键。
      if (!RULE_KEYS.includes(key) && !(key === 'lunar' && options.lunar !== undefined)) {
        fields.push(JSON.stringify(key) + ':' + JSON.stringify(previous[key]));
      }
    }
  }
  return fields.length === 0 ? null : '{' + fields.join(',') + '}';
}

export function recurringDraftNeedsRepeatOptions(draft: RecurringDraft): boolean {
  return isExtendedRepeatMode(draft.repeatMode) || (draft.advanceDays ?? 0) > 0 ||
    (draft.sinceYear !== null && draft.sinceYear !== undefined) ||
    (draft.workdayOnly === true && supportsWorkdayOnly(draft.repeatMode)) ||
    (draft.todoOnTrigger === true && supportsTodoOnTrigger(draft.repeatMode)) ||
    (draft.repeatMode === RepeatMode.INTERVAL_RANGE && (draft.restPeriods?.length ?? 0) > 0);
}

function inheritDraftOptions(draft: RecurringDraft, row: SyncRecurringTaskRow, base: Date): RecurringDraft {
  const previous = recurringDraftFromRow(row, base);
  return {
    description: draft.description,
    repeatMode: draft.repeatMode,
    intervalMinutes: draft.intervalMinutes,
    startTime: draft.startTime,
    endTime: draft.endTime,
    scheduleTime: draft.scheduleTime,
    scheduleWeekdays: draft.scheduleWeekdays,
    scheduleDay: draft.scheduleDay,
    cronExpression: draft.cronExpression,
    tagsText: draft.tagsText,
    endsOn: draft.endsOn,
    remainingCount: draft.remainingCount,
    scheduleMonth: draft.scheduleMonth ?? previous.scheduleMonth,
    lunarLeap: draft.lunarLeap ?? previous.lunarLeap,
    lunarIncludeLeap: draft.lunarIncludeLeap ?? previous.lunarIncludeLeap,
    repeatInterval: draft.repeatInterval ?? previous.repeatInterval,
    anchorDate: draft.anchorDate ?? previous.anchorDate,
    anchorMonth: draft.anchorMonth ?? previous.anchorMonth,
    advanceDays: draft.advanceDays ?? previous.advanceDays,
    advanceWorkday: draft.advanceWorkday ?? previous.advanceWorkday,
    sinceYear: draft.sinceYear === undefined ? previous.sinceYear : draft.sinceYear,
    workdayOnly: draft.workdayOnly ?? previous.workdayOnly,
    todoOnTrigger: draft.todoOnTrigger ?? previous.todoOnTrigger,
    restPeriods: draft.restPeriods === undefined ? previous.restPeriods : cloneRestPeriods(draft.restPeriods)
  };
}

export function weekMondayOf(date: Date): string {
  return formatDate(addDays(date, -((date.getDay() + 6) % 7)));
}

export function monthKeyOf(date: Date): string {
  return formatDate(date).slice(0, 7);
}

function parseMonthAnchor(value: string): Date | null {
  return /^\d{4}-\d{2}$/.test(value) ? parseBusinessDateTime(value + '-01T00:00:00') : null;
}

function validateExtendedRule(draft: RecurringDraft): string | null {
  const mode = draft.repeatMode;
  if (isAnnualMode(mode)) {
    const month = draft.scheduleMonth ?? 0;
    if (!inRange(month, 1, 12)) {
      return '请选择月份';
    }
    const maxDay = mode === RepeatMode.LUNAR_YEARLY ? 30 : new Date(2000, month, 0).getDate();
    if (!inRange(draft.scheduleDay, 1, maxDay)) {
      return mode === RepeatMode.LUNAR_YEARLY ? '农历日期需在初一到三十之间' : `${month} 月没有 ${draft.scheduleDay} 日`;
    }
    return null;
  }

  const interval = draft.repeatInterval ?? 0;
  if (mode === RepeatMode.EVERY_N_WEEKS) {
    if (!inRange(interval, 2, 52)) {
      return '间隔需为 2 到 52 周';
    }
    if (!inRange(draft.scheduleWeekdays, 1, WEEKDAY_MASK_ALL)) {
      return '每隔几周模式至少需要选择一个有效的星期';
    }
    return draft.anchorDate && !isRecurringDate(draft.anchorDate) ? '起始周格式无效' : null;
  }
  if (!inRange(interval, 2, 12)) {
    return '间隔需为 2 到 12 个月';
  }
  if (!inRange(draft.scheduleDay, 1, 31)) {
    return '每隔几个月模式中的几号必须是 1 到 31 之间的整数';
  }
  return draft.anchorMonth && parseMonthAnchor(draft.anchorMonth) === null ? '起始月格式无效' : null;
}

function solarMonthTrigger(year: number, month: number, day: number, minute: number): Date {
  const end = new Date(0);
  end.setFullYear(year, month, 0);
  end.setDate(Math.min(day, end.getDate()));
  return atMinute(end, minute);
}

function lunarMonthTrigger(year: number, month: number, day: number, leap: boolean, minute: number): Date | null {
  const length = lunarMonthDays(year, month, leap);
  const date = length === null ? null : lunarToSolar(year, month, Math.min(day, length), leap);
  return date === null ? null : atMinute(date, minute);
}

function annualNext(mode: RepeatModeValue, options: RepeatOptionsData, base: Date, day: number, minute: number):
  Date | null {
  const month = options.month ?? 0;
  if (!inRange(month, 1, 12) || !inRange(day, 1, mode === RepeatMode.LUNAR_YEARLY ? 30 : 31)) {
    return null;
  }
  if (mode === RepeatMode.YEARLY) {
    const year = base.getFullYear();
    const candidate = solarMonthTrigger(year, month, day, minute);
    return candidate.getTime() > base.getTime() ? candidate : solarMonthTrigger(year + 1, month, day, minute);
  }
  const start = solarToLunar(base)?.year ?? Math.max(LUNAR_MIN_YEAR, base.getFullYear() - 1);
  for (let year = start; year <= Math.min(start + 2, LUNAR_MAX_YEAR); year++) {
    const hasLeap = leapMonth(year) === month;
    const useLeap = options.leap === true && hasLeap;
    const candidate = lunarMonthTrigger(year, month, day, useLeap, minute);
    if (candidate !== null && candidate.getTime() > base.getTime()) {
      return candidate;
    }
    if (hasLeap && !useLeap && options.includeLeap === true) {
      const extra = lunarMonthTrigger(year, month, day, true, minute);
      if (extra !== null && extra.getTime() > base.getTime()) {
        return extra;
      }
    }
  }
  return null;
}

function everyWeeksNext(row: SyncRecurringTaskRow, options: RepeatOptionsData, base: Date, minute: number): Date | null {
  const interval = options.interval ?? 0;
  const anchor = parseBusinessDateTime((options.anchor ?? '') + 'T00:00:00');
  const mask = recurringWeekdayMask(row);
  if (!inRange(interval, 2, 52) || mask === 0 || anchor === null) {
    return null;
  }
  const mondayIndex = localDayIndex(anchor) - (anchor.getDay() + 6) % 7;
  const start = localDayIndex(base) < mondayIndex ? addDays(anchor, -((anchor.getDay() + 6) % 7)) : base;
  for (let offset = 0; offset < interval * 7 + 7; offset++) {
    const day = addDays(start, offset);
    const week = Math.floor((localDayIndex(day) - mondayIndex) / 7);
    if (week % interval === 0 && (mask & (1 << ((day.getDay() + 6) % 7))) !== 0) {
      const candidate = atMinute(day, minute);
      if (candidate.getTime() > base.getTime()) {
        return candidate;
      }
    }
  }
  return null;
}

function everyMonthsNext(options: RepeatOptionsData, base: Date, day: number, minute: number): Date | null {
  const interval = options.interval ?? 0;
  const anchor = parseMonthAnchor(options.anchor ?? '');
  if (!inRange(interval, 2, 12) || !inRange(day, 1, 31) || anchor === null) {
    return null;
  }
  const first = anchor.getFullYear() * 12 + anchor.getMonth();
  const current = Math.max(first, base.getFullYear() * 12 + base.getMonth());
  let next = current + (interval - (current - first) % interval) % interval;
  const candidate = solarMonthTrigger(Math.floor(next / 12), next % 12 + 1, day, minute);
  if (candidate.getTime() > base.getTime()) {
    return candidate;
  }
  next += interval;
  return solarMonthTrigger(Math.floor(next / 12), next % 12 + 1, day, minute);
}

function extendedNext(mode: RepeatModeValue, row: SyncRecurringTaskRow, base: Date, minute: number): Date | null {
  const options = parseRepeatOptions(row.repeatOptions);
  if (isAnnualMode(mode)) {
    return annualNext(mode, options, base, row.scheduleDay ?? 0, minute);
  }
  if (mode === RepeatMode.EVERY_N_WEEKS) {
    return everyWeeksNext(row, options, base, minute);
  }
  return everyMonthsNext(options, base, row.scheduleDay ?? 0, minute);
}

export function upcomingRecurringTriggers(row: SyncRecurringTaskRow, count: number = 3, base: Date = now()): string[] {
  const result: string[] = [];
  if (!Number.isFinite(count) || !Number.isFinite(base.getTime()) || row.isPaused || row.deletedAt !== null ||
    !isKnownRepeatMode(parseRepeatMode(row.repeatMode))) {
    return result;
  }
  let cursor = base;
  const storedNext = parseBusinessDateTime(row.nextTrigger);
  let next: string | null;
  if (storedNext !== null && storedNext.getTime() > base.getTime() && !regularEnded(row, formatDate(storedNext))) {
    if (skipNonWorkday(row, storedNext)) {
      next = computeNextTrigger(row, endOfLocalDay(storedNext));
    } else if (isRestingTime(row, storedNext)) {
      next = computeNextTrigger(row, storedNext);
    } else {
      next = formatDateTime(storedNext);
    }
  } else {
    next = computeNextTrigger(row, cursor);
  }
  const limit = Math.min(Math.trunc(count), row.remainingCount ?? MAX_REPEAT_COUNT, MAX_REPEAT_COUNT);
  while (next !== null && result.length < limit) {
    result.push(next);
    const date = parseBusinessDateTime(next);
    if (date === null || result.length === limit) {
      break;
    }
    cursor = date;
    next = computeNextTrigger(row, cursor);
  }
  return result;
}

// Use the persisted cursor so interval rules keep their original timing and remaining count.
export function firstRecurringTriggerInRange(row: SyncRecurringTaskRow, start: string, end: string): string | null {
  const mode = parseRepeatMode(row.repeatMode);
  if (row.deletedAt !== null || row.status !== TaskStatus.PENDING || !isKnownRepeatMode(mode)) {
    return null;
  }
  const temporary = row.tempTrigger;
  const temp = temporary !== null && compareBusinessDateTime(temporary, start) >= 0 &&
    compareBusinessDateTime(temporary, end) <= 0 ? temporary : null;
  let next: string | null = row.isPaused ? null : row.nextTrigger;
  let remaining = row.remainingCount ?? Number.POSITIVE_INFINITY;
  const limit = temp ?? end;
  // Calendar rules without a count limit can seek straight to the range.
  if (next !== null && remaining === Number.POSITIVE_INFINITY && mode !== RepeatMode.INTERVAL_RANGE &&
    compareBusinessDateTime(next, start) < 0 && parseBusinessDateTime(next) !== null) {
    const boundary = parseBusinessDateTime(start);
    if (boundary !== null) {
      next = computeNextTrigger(row, new Date(boundary.getTime() - 1));
    }
  }
  while (next !== null && remaining > 0 && compareBusinessDateTime(next, limit) <= 0) {
    const date = parseBusinessDateTime(next);
    if (date === null || regularEnded(row, formatDate(date))) {
      break;
    }
    if (skipNonWorkday(row, date)) {
      next = computeNextTrigger(row, endOfLocalDay(date));
      continue;
    }
    if (isRestingTime(row, date)) {
      next = computeNextTrigger(row, date);
      continue;
    }
    const replaced = parseBusinessDateTime(temporary) !== null && compareBusinessDateTime(next, row.tempReplaces) === 0;
    if (!replaced && compareBusinessDateTime(next, start) >= 0) {
      return next;
    }
    remaining--;
    next = computeNextTrigger(row, date);
  }
  return temp;
}

export function formatRecurringAnniversary(row: SyncRecurringTaskRow, triggerAt: string = row.nextTrigger): string {
  const mode = parseRepeatMode(row.repeatMode);
  const since = parseRepeatOptions(row.repeatOptions).sinceYear ?? 0;
  const date = parseBusinessDateTime(triggerAt);
  if (!isAnnualMode(mode) || !inRange(since, 1, 9999) || date === null) {
    return '';
  }
  const year = mode === RepeatMode.LUNAR_YEARLY ? solarToLunar(date)?.year ?? 0 : date.getFullYear();
  return year > since ? `第 ${year - since} 周年` : '';
}

function shiftAdvanceToWorkday(at: Date, days: number, maxDays: number,
  isWorkday: (date: Date) => boolean = isChinaWorkday): Date {
  const maxExtra = Math.max(0, maxDays - days);
  for (let extra = 0; extra <= maxExtra; extra++) {
    const candidate = addDays(at, -extra);
    if (isWorkday(candidate)) {
      return candidate;
    }
  }
  return at;
}

export function previewRecurringAdvanceTrigger(row: SyncRecurringTaskRow,
  isWorkday: (date: Date) => boolean = isChinaWorkday): string | null {
  const mode = parseRepeatMode(row.repeatMode);
  const next = parseBusinessDateTime(row.nextTrigger);
  if (row.deletedAt !== null || row.isPaused || !isKnownRepeatMode(mode) || next === null ||
    regularEnded(row, formatDate(next)) || skipNonWorkday(row, next)) {
    return null;
  }
  const options = parseRepeatOptions(row.repeatOptions);
  const max = maxAdvanceDays(mode, options.interval);
  const days = options.advanceDays ?? 0;
  if (!inRange(days, 1, max)) {
    return null;
  }
  const raw = addDays(next, -days);
  const shifted = options.advanceWorkday === true ? shiftAdvanceToWorkday(raw, days, max, isWorkday) : raw;
  return formatDateTime(shifted);
}

export function computeRecurringAdvanceTrigger(row: SyncRecurringTaskRow, ref: Date = now(),
  isWorkday: (date: Date) => boolean = isChinaWorkday): string | null {
  const next = parseBusinessDateTime(row.nextTrigger);
  if (next === null || next.getTime() <= ref.getTime() ||
    (parseBusinessDateTime(row.tempTrigger) !== null && compareBusinessDateTime(row.tempReplaces, row.nextTrigger) === 0)) {
    return null;
  }
  const triggerAt = previewRecurringAdvanceTrigger(row, isWorkday);
  if (triggerAt === null) {
    return null;
  }
  return compareBusinessDateTime(triggerAt, row.updatedAt ?? row.createdAt) > 0 &&
    compareBusinessDateTime(triggerAt, row.nextTrigger) < 0 ? triggerAt : null;
}

// 从同步行的原始游标推算本机窗口。已过期和被替代的常规触发都占一次，临时加响不占次数。
// 不写回 nextTrigger / remainingCount，避免与桌面端同时推进同一条同步记录。
export function regularReminderWindow(row: SyncRecurringTaskRow, ref: Date, limit: number,
  quietStart: string = '', quietEnd: string = ''): string[] {
  const result: string[] = [];
  const mode = parseRepeatMode(row.repeatMode);
  if (row.isPaused || row.deletedAt !== null || row.status !== TaskStatus.PENDING || !isKnownRepeatMode(mode)) {
    return result;
  }
  const temp = parseBusinessDateTime(row.tempTrigger);
  let remaining = row.remainingCount ?? Number.POSITIVE_INFINITY;
  let next: string | null = row.nextTrigger;
  let boundary = ref;
  let skippedQuietPeriods = 0;
  const first = parseBusinessDateTime(next);
  if (first === null || regularEnded(row, formatDate(first))) {
    return result;
  }
  if (row.remainingCount === null && mode !== RepeatMode.INTERVAL_RANGE && first.getTime() <= ref.getTime()) {
    next = computeNextTrigger(row, ref);
  }
  while (next !== null && remaining > 0 && result.length < limit) {
    let date = parseBusinessDateTime(next);
    if (date === null) {
      break;
    }
    if (skipNonWorkday(row, date)) {
      next = computeNextTrigger(row, endOfLocalDay(date));
      continue;
    }
    if (isRestingTime(row, date)) {
      next = computeNextTrigger(row, date);
      continue;
    }
    const replaced = temp !== null && compareBusinessDateTime(next, row.tempReplaces) === 0;
    if (!replaced && date.getTime() > boundary.getTime()) {
      if (isQuietTime(quietStart, quietEnd, date)) {
        // 日历规则每天固定钟点。高频规则直接跨过勿扰时段，避免窗口全部落在夜间。
        if ((mode !== RepeatMode.INTERVAL_RANGE && mode !== RepeatMode.CRON) || ++skippedQuietPeriods > limit) {
          break;
        }
        const endMinute = clockMinutes(quietEnd) ?? 0;
        boundary = atMinute(endMinute <= minutesOfDay(date) ? addDays(date, 1) : date, endMinute);
        boundary.setMilliseconds(-1);
        if (mode === RepeatMode.CRON && row.remainingCount === null) {
          next = computeNextTrigger(row, boundary);
          continue;
        }
      } else {
        result.push(next);
      }
    }
    remaining--;
    if (remaining <= 0 || result.length >= limit) {
      break;
    }
    // 高频间隔按原相位跳过已过期的整段，跨时段和工作日边界仍由规则引擎处理。
    const hasRest = restPeriodsOf(row).length > 0;
    if (mode === RepeatMode.INTERVAL_RANGE && date.getTime() < boundary.getTime() &&
      (!hasRest || row.remainingCount === null)) {
      const step = Math.max(1, Math.trunc(row.intervalMinutes));
      const end = clockMinutes(row.endTime);
      const bounded = end !== null || clockMinutes(row.startTime) !== null || isWorkdayOnlyRecurring(row) || hasRest;
      const until = bounded ? Math.min(boundary.getTime(), atMinute(date, end ?? 1439).getTime()) : boundary.getTime();
      const skip = Math.floor((until - date.getTime()) / (step * 60000));
      if (skip > 0) {
        if (!hasRest) {
          remaining -= skip;
        }
        date = addMinutes(date, skip * step);
      }
    }
    next = computeNextTrigger(row, date);
  }
  return result;
}

// 只供展示。编辑、暂停和同步仍然读取原始记录。
export function recurringForDisplay(row: SyncRecurringTaskRow, ref: Date): SyncRecurringTaskRow {
  if (row.isPaused || row.status !== TaskStatus.PENDING || row.deletedAt !== null ||
    !isKnownRepeatMode(parseRepeatMode(row.repeatMode))) {
    return row;
  }
  const display = cloneRecurringRow(row);
  display.nextTrigger = regularReminderWindow(row, ref, 1)[0] ?? '';
  const temporary = parseBusinessDateTime(row.tempTrigger);
  if (temporary === null || temporary.getTime() <= ref.getTime()) {
    display.tempTrigger = null;
    display.tempReplaces = null;
  } else if (compareBusinessDateTime(display.nextTrigger, row.tempTrigger) < 0 && display.nextTrigger !== '') {
    display.tempTrigger = null;
    display.tempReplaces = null;
  }
  return display;
}
