import { SYNC_FEATURE_RECURRING_REPEAT_OPTIONS } from '../../common/constants';
import { coveredHolidayYears } from '../../common/holidays';
import {
  LUNAR_DAY_OPTIONS,
  LUNAR_MONTH_OPTIONS,
  lunarDayName,
  lunarMonthName,
  LunarSelectOption
} from '../../common/lunar';
import {
  ADVANCE_DAYS_OPTIONS,
  ADVANCE_WORKDAY_HINT,
  createDefaultRecurringDraft,
  describeRepeatMode,
  effectiveRecurringTrigger,
  formatRecurringAnniversary,
  formatRecurringEnd,
  formatRecurringRule,
  formatRestPeriods,
  isRecurringEnded,
  MAX_REPEAT_COUNT,
  MAX_REST_PERIODS,
  maxAdvanceDays,
  monthKeyOf,
  nextRestPeriod,
  PreparedRecurringResult,
  prepareCreateRecurring,
  prepareUpdateRecurring,
  previewRecurringAdvanceTrigger,
  RecurringDraft,
  recurringDraftFromRow,
  REPEAT_MODE_OPTIONS,
  RepeatModeOption,
  REST_PERIODS_HINT,
  RestPeriod,
  supportsTodoOnTrigger,
  supportsWorkdayOnly,
  TODO_ON_TRIGGER_HINT,
  upcomingRecurringTriggers,
  WEEKDAY_MASK_ALL,
  WEEKDAY_MASK_WORKDAYS,
  weekMondayOf,
  WORKDAY_ONLY_HINT
} from '../../common/recurrence';
import {
  addDays,
  formatDate,
  formatRelativeBusinessTime,
  formatTimeHM,
  now,
  parseBusinessDateTime
} from '../../common/time';
import {
  isExtendedRepeatMode,
  isKnownRepeatMode,
  parseRepeatMode,
  RepeatMode,
  RepeatModeValue
} from '../../models/kinds';
import { cloneRecurringRow, SyncRecurringTaskRow } from '../../models/syncModels';
import { AppStore } from '../../stores/AppStore';

interface WeekdayItem {
  label: string;
  bit: number;
}

interface CronPreset {
  label: string;
  expr: string;
}

interface MonthIntervalPreset {
  value: number;
  label: string;
}

const WEEKDAY_ITEMS: WeekdayItem[] = [
  { label: '一', bit: 1 },
  { label: '二', bit: 2 },
  { label: '三', bit: 4 },
  { label: '四', bit: 8 },
  { label: '五', bit: 16 },
  { label: '六', bit: 32 },
  { label: '日', bit: 64 }
];

const WEEKDAY_MASK_WEEKEND: number = 32 | 64;
const WEEK_NAMES: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];

const INTERVAL_PRESETS: number[] = [15, 30, 60, 90, 120];
const SCHEDULE_TIME_PRESETS: string[] = ['09:00', '12:00', '14:00', '18:00', '21:00'];
const MONTH_DAY_PRESETS: number[] = [1, 5, 10, 15, 20, 28];
const SOLAR_MONTHS: number[] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
const LUNAR_DAY_PRESETS: number[] = [1, 5, 8, 15, 23, 30];
const WEEK_INTERVAL_PRESETS: number[] = [2, 3, 4];
const MONTH_INTERVAL_PRESETS: MonthIntervalPreset[] = [
  { value: 2, label: '每 2 个月' },
  { value: 3, label: '每季度' },
  { value: 6, label: '每半年' },
  { value: 12, label: '每 12 个月' }
];

const CRON_PRESETS: CronPreset[] = [
  { label: '每天 09:00', expr: '0 9 * * *' },
  { label: '工作日 09:00', expr: '0 9 * * 1-5' },
  { label: '每小时整点', expr: '0 * * * *' },
  { label: '每周一 10:00', expr: '0 10 * * 1' }
];

@ComponentV2
export struct RecurringDetailView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Require @Param recurringId: string;
  @Local store: AppStore = AppStore.obtain();

  @Local description: string = '';
  @Local repeatMode: RepeatModeValue = RepeatMode.DAILY;
  @Local intervalText: string = '60';
  @Local startTime: string = '08:00';
  @Local endTime: string = '17:30';
  @Local scheduleTime: string = '09:00';
  @Local scheduleWeekdays: number = WEEKDAY_MASK_WORKDAYS;
  @Local scheduleDayText: string = '1';
  @Local cronExpression: string = '0 9 * * *';
  @Local tagsText: string = '';
  @Local endsOn: string = '';
  @Local remainingCountText: string = '';

  // v3.2.0 扩展规则字段
  @Local scheduleMonth: number = 1;
  @Local lunarLeap: boolean = false;
  @Local lunarIncludeLeap: boolean = false;
  @Local repeatIntervalText: string = '2';
  @Local anchorDate: string = '';
  @Local anchorMonth: string = '';
  @Local advanceDays: number = 0;
  @Local advanceWorkday: boolean = false;
  @Local sinceYearText: string = '';
  @Local workdayOnly: boolean = false;
  @Local todoOnTrigger: boolean = false;
  @Local restPeriods: RestPeriod[] = [];
  @Local moreOptionsExpanded: boolean = false;

  @Local readOnlyUnknownMode: boolean = false;
  @Local unknownModeRaw: string = '';
  @Local saving: boolean = false;

  aboutToAppear(): void {
    const defaults: RecurringDraft = createDefaultRecurringDraft();
    if (this.recurringId.length === 0) {
      this.applyDraftToLocal(defaults);
      this.repeatMode = RepeatMode.DAILY;
      return;
    }
    const existing: SyncRecurringTaskRow | null = this.store.getRecurringById(this.recurringId);
    if (existing === null) {
      this.applyDraftToLocal(defaults);
      return;
    }
    const parsedMode = parseRepeatMode(existing.repeatMode);
    if (!isKnownRepeatMode(parsedMode)) {
      this.readOnlyUnknownMode = true;
      this.unknownModeRaw = existing.repeatMode;
    }
    this.applyDraftToLocal(recurringDraftFromRow(existing));
  }

  private applyDraftToLocal(draft: RecurringDraft): void {
    const ref = now();
    this.description = draft.description;
    this.repeatMode = draft.repeatMode;
    this.intervalText = `${draft.intervalMinutes}`;
    this.startTime = draft.startTime;
    this.endTime = draft.endTime;
    this.scheduleTime = draft.scheduleTime;
    this.scheduleWeekdays = draft.scheduleWeekdays;
    this.scheduleDayText = `${draft.scheduleDay}`;
    this.cronExpression = draft.cronExpression;
    this.tagsText = draft.tagsText;
    this.endsOn = draft.endsOn;
    this.remainingCountText = draft.remainingCount !== null ? `${draft.remainingCount}` : '';
    this.scheduleMonth = draft.scheduleMonth ?? (ref.getMonth() + 1);
    this.lunarLeap = draft.lunarLeap ?? false;
    this.lunarIncludeLeap = draft.lunarIncludeLeap ?? false;
    this.repeatIntervalText = `${draft.repeatInterval ?? 2}`;
    this.anchorDate = draft.anchorDate ?? weekMondayOf(ref);
    this.anchorMonth = draft.anchorMonth ?? monthKeyOf(ref);
    this.advanceDays = draft.advanceDays ?? 0;
    this.advanceWorkday = draft.advanceWorkday === true;
    this.sinceYearText = draft.sinceYear !== null && draft.sinceYear !== undefined ? `${draft.sinceYear}` : '';
    this.workdayOnly = draft.workdayOnly === true;
    this.todoOnTrigger = draft.todoOnTrigger === true;
    this.restPeriods = (draft.restPeriods ?? []).map((item: RestPeriod): RestPeriod => {
      return { start: item.start, end: item.end };
    });
    this.moreOptionsExpanded = this.restPeriods.length > 0 || this.workdayOnly || this.todoOnTrigger;
  }

  private getHolidayYearRangeText(): string {
    const years = coveredHolidayYears();
    if (years.length === 0) {
      return '暂无';
    }
    if (years.length === 1) {
      return `${years[0]} 年`;
    }
    return `${years[0]}–${years[years.length - 1]} 年`;
  }

  private supportsRepeatOptions(): boolean {
    return this.store.supportsSyncFeature(SYNC_FEATURE_RECURRING_REPEAT_OPTIONS);
  }

  private isModeDisabled(mode: RepeatModeValue): boolean {
    return isExtendedRepeatMode(mode) && !this.supportsRepeatOptions();
  }

  private isEditMode(): boolean {
    return this.recurringId.length > 0;
  }

  private getExistingRow(): SyncRecurringTaskRow | null {
    if (!this.isEditMode()) {
      return null;
    }
    return this.store.getRecurringById(this.recurringId);
  }

  private parseIntervalMinutes(): number {
    const trimmed = this.intervalText.trim();
    if (trimmed.length === 0 || !/^\d+$/.test(trimmed)) {
      return 0;
    }
    return Number(trimmed);
  }

  private parseScheduleDay(): number {
    const trimmed = this.scheduleDayText.trim();
    if (trimmed.length === 0 || !/^\d+$/.test(trimmed)) {
      return 0;
    }
    return Number(trimmed);
  }

  private parseRepeatInterval(): number {
    const trimmed = this.repeatIntervalText.trim();
    if (trimmed.length === 0 || !/^\d+$/.test(trimmed)) {
      return 0;
    }
    return Number(trimmed);
  }

  private parseSinceYear(): number | null {
    const trimmed = this.sinceYearText.trim();
    if (trimmed.length === 0) {
      return null;
    }
    if (!/^\d+$/.test(trimmed)) {
      return -1;
    }
    return Number(trimmed);
  }

  private parseRemainingCount(): number | null {
    const trimmed = this.remainingCountText.trim();
    if (trimmed.length === 0) {
      return null;
    }
    if (!/^\d+$/.test(trimmed)) {
      return -1;
    }
    return Number(trimmed);
  }

  private getCurrentMaxAdvanceDays(): number {
    const interval = this.parseRepeatInterval();
    return maxAdvanceDays(this.repeatMode, interval >= 2 ? interval : 2);
  }

  private getAvailableAdvanceOptions(): number[] {
    const limit = this.getCurrentMaxAdvanceDays();
    return ADVANCE_DAYS_OPTIONS.filter((days: number): boolean => days <= limit);
  }

  private clampAdvanceDays(): void {
    const limit = this.getCurrentMaxAdvanceDays();
    if (this.advanceDays > limit) {
      this.advanceDays = 0;
    }
  }

  private selectRepeatMode(mode: RepeatModeValue): void {
    if (this.isModeDisabled(mode)) {
      this.store.showToast('请先把服务端升级到 v3.2.0');
      return;
    }
    this.repeatMode = mode;
    if (mode === RepeatMode.LUNAR_YEARLY && this.parseScheduleDay() > 30) {
      this.scheduleDayText = '30';
    }
    if (mode === RepeatMode.EVERY_N_WEEKS) {
      const n = this.parseRepeatInterval();
      if (n < 2 || n > 52) {
        this.repeatIntervalText = '2';
      }
      if (this.anchorDate.trim().length === 0) {
        this.anchorDate = weekMondayOf(now());
      }
    } else if (mode === RepeatMode.EVERY_N_MONTHS) {
      const n = this.parseRepeatInterval();
      if (n < 2 || n > 12) {
        this.repeatIntervalText = '3';
      }
      if (this.anchorMonth.trim().length === 0) {
        this.anchorMonth = monthKeyOf(now());
      }
    }
    this.clampAdvanceDays();
  }

  private buildDraft(): RecurringDraft {
    const isAnnual = this.repeatMode === RepeatMode.YEARLY || this.repeatMode === RepeatMode.LUNAR_YEARLY;
    const maxAdv = this.getCurrentMaxAdvanceDays();
    const safeAdvance = maxAdv > 0 && this.advanceDays <= maxAdv ? this.advanceDays : 0;
    return {
      description: this.description,
      repeatMode: this.repeatMode,
      intervalMinutes: this.parseIntervalMinutes(),
      startTime: this.startTime,
      endTime: this.endTime,
      scheduleTime: this.scheduleTime,
      scheduleWeekdays: this.scheduleWeekdays,
      scheduleDay: this.parseScheduleDay(),
      cronExpression: this.cronExpression,
      tagsText: this.tagsText,
      endsOn: this.endsOn,
      remainingCount: this.parseRemainingCount(),
      scheduleMonth: this.scheduleMonth,
      lunarLeap: this.lunarLeap,
      lunarIncludeLeap: this.lunarLeap ? false : this.lunarIncludeLeap,
      repeatInterval: this.parseRepeatInterval(),
      anchorDate: this.anchorDate,
      anchorMonth: this.anchorMonth,
      advanceDays: safeAdvance,
      advanceWorkday: this.advanceWorkday,
      sinceYear: isAnnual ? this.parseSinceYear() : null,
      workdayOnly: this.workdayOnly,
      todoOnTrigger: this.todoOnTrigger,
      restPeriods: this.restPeriods.map((item: RestPeriod): RestPeriod => {
        return { start: item.start, end: item.end };
      })
    };
  }

  private getPreviewResult(): PreparedRecurringResult {
    const draft = this.buildDraft();
    const previewDraft: RecurringDraft = {
      description: draft.description.trim().length > 0 ? draft.description : '预览',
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
      scheduleMonth: draft.scheduleMonth,
      lunarLeap: draft.lunarLeap,
      lunarIncludeLeap: draft.lunarIncludeLeap,
      repeatInterval: draft.repeatInterval,
      anchorDate: draft.anchorDate,
      anchorMonth: draft.anchorMonth,
      advanceDays: draft.advanceDays,
      advanceWorkday: draft.advanceWorkday,
      sinceYear: draft.sinceYear,
      workdayOnly: draft.workdayOnly,
      todoOnTrigger: draft.todoOnTrigger,
      restPeriods: draft.restPeriods
    };
    const existing = this.getExistingRow();
    if (existing !== null) {
      return prepareUpdateRecurring(existing, previewDraft);
    }
    return prepareCreateRecurring(previewDraft);
  }

  private getUpcomingPreviewList(row: SyncRecurringTaskRow): string[] {
    if (isRecurringEnded(row)) {
      return [];
    }
    const activeCopy = cloneRecurringRow(row);
    activeCopy.isPaused = false;
    return upcomingRecurringTriggers(activeCopy, 3);
  }

  private getAdvancePreviewTrigger(row: SyncRecurringTaskRow): string | null {
    if (isRecurringEnded(row)) {
      return null;
    }
    const activeCopy = cloneRecurringRow(row);
    activeCopy.isPaused = false;
    return previewRecurringAdvanceTrigger(activeCopy);
  }

  private addRestPeriod(): void {
    if (!this.supportsRepeatOptions()) {
      this.store.showToast('请先把服务端升级到 v3.2.0');
      return;
    }
    if (this.restPeriods.length >= MAX_REST_PERIODS) {
      this.store.showToast(`休息时段最多 ${MAX_REST_PERIODS} 段`);
      return;
    }
    const next = nextRestPeriod(this.restPeriods);
    this.restPeriods = this.restPeriods.concat([next]);
  }

  private updateRestPeriod(index: number, start: string, end: string): void {
    const updated: RestPeriod[] = [];
    for (let i = 0; i < this.restPeriods.length; i++) {
      if (i === index) {
        updated.push({ start: start, end: end });
      } else {
        updated.push({ start: this.restPeriods[i].start, end: this.restPeriods[i].end });
      }
    }
    this.restPeriods = updated;
  }

  private removeRestPeriod(index: number): void {
    const updated: RestPeriod[] = [];
    for (let i = 0; i < this.restPeriods.length; i++) {
      if (i !== index) {
        updated.push({ start: this.restPeriods[i].start, end: this.restPeriods[i].end });
      }
    }
    this.restPeriods = updated;
  }

  private getMoreOptionsSummary(): string {
    const active: string[] = [];
    if (this.repeatMode === RepeatMode.INTERVAL_RANGE && this.restPeriods.length > 0) {
      active.push(`休息时段(${this.restPeriods.length})`);
    }
    if (supportsWorkdayOnly(this.repeatMode) && this.workdayOnly) {
      active.push('仅法定工作日');
    }
    if (supportsTodoOnTrigger(this.repeatMode) && this.todoOnTrigger) {
      active.push('生成待办');
    }
    return active.length > 0 ? active.join(' · ') : '未设置';
  }

  private formatTriggerWithWeekday(triggerAt: string): string {
    const dt = parseBusinessDateTime(triggerAt);
    if (dt === null) {
      return triggerAt;
    }
    return `${formatDate(dt)}（${WEEK_NAMES[dt.getDay()]}）${formatTimeHM(dt)}`;
  }

  private needsScheduleTime(): boolean {
    return this.repeatMode !== RepeatMode.INTERVAL_RANGE && this.repeatMode !== RepeatMode.CRON;
  }

  private parseClockToDate(clock: string, fallbackHour: number, fallbackMinute: number): Date {
    const base = now();
    const parts = /^(\d{1,2}):(\d{1,2})/.exec(clock.trim());
    if (parts !== null) {
      const hour = Number(parts[1]);
      const minute = Number(parts[2]);
      if (hour >= 0 && hour <= 23 && minute >= 0 && minute <= 59) {
        base.setHours(hour, minute, 0, 0);
        return base;
      }
    }
    base.setHours(fallbackHour, fallbackMinute, 0, 0);
    return base;
  }

  private openTimePicker(currentClock: string, fallbackHour: number, fallbackMinute: number,
    onPicked: (formatted: string) => void): void {
    const options: TimePickerDialogOptions = {
      selected: this.parseClockToDate(currentClock, fallbackHour, fallbackMinute),
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        const hh = `${value.hour}`.padStart(2, '0');
        const mm = `${value.minute}`.padStart(2, '0');
        onPicked(`${hh}:${mm}`);
      }
    };
    this.getUIContext().showTimePickerDialog(options);
  }

  private openEndDatePicker(): void {
    const parsed = this.endsOn.trim().length > 0
      ? parseBusinessDateTime(`${this.endsOn.trim()}T00:00:00`)
      : null;
    const initialDate = parsed !== null ? parsed : now();
    const options: DatePickerDialogOptions = {
      start: new Date(2020, 0, 1),
      end: new Date(2099, 11, 31),
      selected: initialDate,
      showTime: false,
      onDateAccept: (value: Date) => {
        this.endsOn = formatDate(value);
      }
    };
    this.getUIContext().showDatePickerDialog(options);
  }

  private openAnchorWeekPicker(): void {
    const parsed = this.anchorDate.trim().length > 0
      ? parseBusinessDateTime(`${this.anchorDate.trim()}T00:00:00`)
      : null;
    const initialDate = parsed !== null ? parsed : now();
    const options: DatePickerDialogOptions = {
      start: new Date(2020, 0, 1),
      end: new Date(2099, 11, 31),
      selected: initialDate,
      showTime: false,
      onDateAccept: (value: Date) => {
        this.anchorDate = weekMondayOf(value);
      }
    };
    this.getUIContext().showDatePickerDialog(options);
  }

  private openAnchorMonthPicker(): void {
    const parsed = this.anchorMonth.trim().length === 7
      ? parseBusinessDateTime(`${this.anchorMonth.trim()}-01T00:00:00`)
      : null;
    const initialDate = parsed !== null ? parsed : now();
    const options: DatePickerDialogOptions = {
      start: new Date(2020, 0, 1),
      end: new Date(2099, 11, 31),
      selected: initialDate,
      showTime: false,
      onDateAccept: (value: Date) => {
        this.anchorMonth = monthKeyOf(value);
      }
    };
    this.getUIContext().showDatePickerDialog(options);
  }

  private openLunarDayPicker(): void {
    const range: string[] = LUNAR_DAY_OPTIONS.map((item: LunarSelectOption): string => item.label);
    const currentDay = this.parseScheduleDay();
    const selectedIndex = currentDay >= 1 && currentDay <= 30 ? currentDay - 1 : 0;
    const options: TextPickerDialogOptions = {
      range: range,
      selected: selectedIndex,
      onAccept: (value: TextPickerResult) => {
        const index = typeof value.index === 'number' ? value.index : 0;
        this.scheduleDayText = `${index + 1}`;
      }
    };
    this.getUIContext().showTextPickerDialog(options);
  }

  private toggleWeekdayBit(bit: number): void {
    if ((this.scheduleWeekdays & bit) !== 0) {
      this.scheduleWeekdays = this.scheduleWeekdays & (~bit & WEEKDAY_MASK_ALL);
    } else {
      this.scheduleWeekdays = (this.scheduleWeekdays | bit) & WEEKDAY_MASK_ALL;
    }
  }

  private stepScheduleDay(delta: number, maxDay: number = 31): void {
    const current = this.parseScheduleDay();
    const base = current >= 1 && current <= maxDay ? current : 1;
    const next = Math.min(maxDay, Math.max(1, base + delta));
    this.scheduleDayText = `${next}`;
  }

  private stepRepeatInterval(delta: number, maxVal: number): void {
    const current = this.parseRepeatInterval();
    const base = current >= 2 && current <= maxVal ? current : 2;
    const next = Math.min(maxVal, Math.max(2, base + delta));
    this.repeatIntervalText = `${next}`;
    this.clampAdvanceDays();
  }

  private getSolarMaxDayForMonth(month: number): number {
    return new Date(2000, month, 0).getDate();
  }

  private getNextMonthKey(offsetMonths: number): string {
    const d = now();
    d.setDate(1);
    d.setMonth(d.getMonth() + offsetMonths);
    return monthKeyOf(d);
  }

  private getStatusLabel(row: SyncRecurringTaskRow): string {
    if (!isKnownRepeatMode(parseRepeatMode(row.repeatMode))) {
      return '需升级';
    }
    if (row.isPaused && isRecurringEnded(row)) {
      return '已结束';
    }
    return row.isPaused ? '已暂停' : '运行中';
  }

  private getStatusTextColor(row: SyncRecurringTaskRow): Resource {
    if (!isKnownRepeatMode(parseRepeatMode(row.repeatMode))) {
      return $r('app.color.semantic_warning_text');
    }
    if (row.isPaused && isRecurringEnded(row)) {
      return $r('app.color.text_muted');
    }
    return row.isPaused ? $r('app.color.semantic_warning_text') : $r('app.color.semantic_success_text');
  }

  private getStatusBgColor(row: SyncRecurringTaskRow): Resource {
    if (!isKnownRepeatMode(parseRepeatMode(row.repeatMode))) {
      return $r('app.color.semantic_warning_soft');
    }
    if (row.isPaused && isRecurringEnded(row)) {
      return $r('app.color.bg_muted');
    }
    return row.isPaused ? $r('app.color.semantic_warning_soft') : $r('app.color.semantic_success_soft');
  }

  private getEndHint(): string {
    const hasDate = this.endsOn.trim().length > 0;
    const count = this.parseRemainingCount();
    if (hasDate && count !== null && count >= 0) {
      return '同时设置日期与次数时，先到的条件生效';
    }
    if (this.isEditMode() && count === 0) {
      return '次数已用完，改为大于 0 后保存将自动恢复运行';
    }
    return '';
  }

  private async handleSave(): Promise<void> {
    if (this.saving || this.readOnlyUnknownMode) {
      return;
    }
    this.saving = true;
    try {
      const draft = this.buildDraft();
      if (this.isEditMode()) {
        await this.store.updateRecurring(this.recurringId, draft);
      } else {
        await this.store.createRecurring(draft);
      }
      this.navPathStack.pop();
    } catch (error) {
      const msg = (error as Error).message;
      this.store.showToast(msg.length > 0 ? msg : '保存循环提醒失败');
    } finally {
      this.saving = false;
    }
  }

  @Builder
  private buildScheduleTimeSection() {
    Column({ space: 10 }) {
      Row() {
        Text('触发时间')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
        Blank()
        Row({ space: 4 }) {
          Text(this.scheduleTime.length > 0 ? this.scheduleTime : '请选择')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_text'))
          Text('›')
            .fontSize(16)
            .fontColor($r('app.color.text_faint'))
        }
        .padding({ left: 10, right: 8, top: 6, bottom: 6 })
        .backgroundColor($r('app.color.brand_soft'))
        .borderRadius(10)
        .onClick(() => {
          this.openTimePicker(this.scheduleTime, 9, 0, (picked: string) => {
            this.scheduleTime = picked;
          });
        })
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(SCHEDULE_TIME_PRESETS, (preset: string) => {
          Text(preset)
            .fontSize(12)
            .fontWeight(this.scheduleTime === preset ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.scheduleTime === preset
              ? $r('app.color.text_on_brand')
              : $r('app.color.text_primary'))
            .backgroundColor(this.scheduleTime === preset
              ? $r('app.color.brand_primary')
              : $r('app.color.bg_muted'))
            .padding({ left: 11, right: 11, top: 5, bottom: 5 })
            .borderRadius(999)
            .margin({ right: 8, bottom: 6 })
            .onClick(() => {
              this.scheduleTime = preset;
            })
        }, (preset: string) => preset)
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  private buildIntervalSection() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Text('间隔分钟')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
        Blank()
        TextInput({ text: this.intervalText, placeholder: '分钟' })
          .type(InputType.Number)
          .width(96)
          .height(38)
          .fontSize(14)
          .textAlign(TextAlign.Center)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_input'))
          .borderRadius(10)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .onChange((val: string) => {
            this.intervalText = val;
          })
        Text('分钟')
          .fontSize(13)
          .fontColor($r('app.color.text_muted'))
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(INTERVAL_PRESETS, (mins: number) => {
          Text(`${mins} 分钟`)
            .fontSize(12)
            .fontWeight(this.intervalText.trim() === `${mins}` ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.intervalText.trim() === `${mins}`
              ? $r('app.color.text_on_brand')
              : $r('app.color.text_primary'))
            .backgroundColor(this.intervalText.trim() === `${mins}`
              ? $r('app.color.brand_primary')
              : $r('app.color.bg_muted'))
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(999)
            .margin({ right: 8, bottom: 6 })
            .onClick(() => {
              this.intervalText = `${mins}`;
            })
        }, (mins: number) => `${mins}`)
      }
      .width('100%')

      Divider().color($r('app.color.border_subtle'))

      // 开始时间
      Row({ space: 8 }) {
        Text('开始时间')
          .fontSize(14)
          .fontColor($r('app.color.text_title'))
        Blank()
        if (this.startTime.trim().length > 0) {
          Text('不限')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .backgroundColor($r('app.color.bg_muted'))
            .padding({ left: 8, right: 8, top: 5, bottom: 5 })
            .borderRadius(999)
            .onClick(() => {
              this.startTime = '';
            })
        }
        Row({ space: 4 }) {
          Text(this.startTime.trim().length > 0 ? this.startTime : '不限（00:00）')
            .fontSize(13)
            .fontColor(this.startTime.trim().length > 0
              ? $r('app.color.brand_text')
              : $r('app.color.text_faint'))
          Text('›')
            .fontSize(15)
            .fontColor($r('app.color.text_faint'))
        }
        .padding({ left: 10, right: 8, top: 6, bottom: 6 })
        .backgroundColor(this.startTime.trim().length > 0 ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
        .borderRadius(10)
        .onClick(() => {
          this.openTimePicker(this.startTime, 8, 0, (picked: string) => {
            this.startTime = picked;
          });
        })
      }
      .width('100%')

      // 结束时间
      Row({ space: 8 }) {
        Text('结束时间')
          .fontSize(14)
          .fontColor($r('app.color.text_title'))
        Blank()
        if (this.endTime.trim().length > 0) {
          Text('不限')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .backgroundColor($r('app.color.bg_muted'))
            .padding({ left: 8, right: 8, top: 5, bottom: 5 })
            .borderRadius(999)
            .onClick(() => {
              this.endTime = '';
            })
        }
        Row({ space: 4 }) {
          Text(this.endTime.trim().length > 0 ? this.endTime : '不限（23:59）')
            .fontSize(13)
            .fontColor(this.endTime.trim().length > 0
              ? $r('app.color.brand_text')
              : $r('app.color.text_faint'))
          Text('›')
            .fontSize(15)
            .fontColor($r('app.color.text_faint'))
        }
        .padding({ left: 10, right: 8, top: 6, bottom: 6 })
        .backgroundColor(this.endTime.trim().length > 0 ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
        .borderRadius(10)
        .onClick(() => {
          this.openTimePicker(this.endTime, 17, 30, (picked: string) => {
            this.endTime = picked;
          });
        })
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  private buildWeeklySection() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('重复星期')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
        Blank()
        Text('工作日')
          .fontSize(11)
          .fontColor(this.scheduleWeekdays === WEEKDAY_MASK_WORKDAYS
            ? $r('app.color.brand_text')
            : $r('app.color.text_muted'))
          .backgroundColor(this.scheduleWeekdays === WEEKDAY_MASK_WORKDAYS
            ? $r('app.color.brand_soft')
            : $r('app.color.bg_muted'))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(999)
          .onClick(() => {
            this.scheduleWeekdays = WEEKDAY_MASK_WORKDAYS;
          })

        Text('每天')
          .fontSize(11)
          .fontColor(this.scheduleWeekdays === WEEKDAY_MASK_ALL
            ? $r('app.color.brand_text')
            : $r('app.color.text_muted'))
          .backgroundColor(this.scheduleWeekdays === WEEKDAY_MASK_ALL
            ? $r('app.color.brand_soft')
            : $r('app.color.bg_muted'))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(999)
          .onClick(() => {
            this.scheduleWeekdays = WEEKDAY_MASK_ALL;
          })

        Text('周末')
          .fontSize(11)
          .fontColor(this.scheduleWeekdays === WEEKDAY_MASK_WEEKEND
            ? $r('app.color.brand_text')
            : $r('app.color.text_muted'))
          .backgroundColor(this.scheduleWeekdays === WEEKDAY_MASK_WEEKEND
            ? $r('app.color.brand_soft')
            : $r('app.color.bg_muted'))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(999)
          .onClick(() => {
            this.scheduleWeekdays = WEEKDAY_MASK_WEEKEND;
          })
      }
      .width('100%')

      Row({ space: 6 }) {
        ForEach(WEEKDAY_ITEMS, (day: WeekdayItem) => {
          Text(day.label)
            .layoutWeight(1)
            .height(36)
            .textAlign(TextAlign.Center)
            .fontSize(13)
            .fontWeight((this.scheduleWeekdays & day.bit) !== 0 ? FontWeight.Bold : FontWeight.Regular)
            .fontColor((this.scheduleWeekdays & day.bit) !== 0
              ? $r('app.color.text_on_brand')
              : $r('app.color.text_primary'))
            .backgroundColor((this.scheduleWeekdays & day.bit) !== 0
              ? $r('app.color.brand_primary')
              : $r('app.color.bg_muted'))
            .borderRadius(10)
            .onClick(() => {
              this.toggleWeekdayBit(day.bit);
            })
        }, (day: WeekdayItem) => `${day.bit}`)
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  private buildMonthlySection(label: string = '每月几号', maxDay: number = 31) {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(label)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
        Blank()
        Button('-')
          .type(ButtonType.Circle)
          .width(32)
          .height(32)
          .fontSize(16)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => {
            this.stepScheduleDay(-1, maxDay);
          })

        TextInput({ text: this.scheduleDayText, placeholder: `1-${maxDay}` })
          .type(InputType.Number)
          .width(64)
          .height(36)
          .fontSize(14)
          .textAlign(TextAlign.Center)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_input'))
          .borderRadius(10)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .onChange((val: string) => {
            this.scheduleDayText = val;
          })

        Button('+')
          .type(ButtonType.Circle)
          .width(32)
          .height(32)
          .fontSize(16)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => {
            this.stepScheduleDay(1, maxDay);
          })

        Text('日')
          .fontSize(13)
          .fontColor($r('app.color.text_muted'))
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(MONTH_DAY_PRESETS, (day: number) => {
          Text(`${day} 号`)
            .fontSize(12)
            .fontWeight(this.scheduleDayText.trim() === `${day}` ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.scheduleDayText.trim() === `${day}`
              ? $r('app.color.text_on_brand')
              : $r('app.color.text_primary'))
            .backgroundColor(this.scheduleDayText.trim() === `${day}`
              ? $r('app.color.brand_primary')
              : $r('app.color.bg_muted'))
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(999)
            .margin({ right: 8, bottom: 6 })
            .onClick(() => {
              this.scheduleDayText = `${day}`;
            })
        }, (day: number) => `${day}`)
      }
      .width('100%')

      if (this.repeatMode === RepeatMode.YEARLY) {
        Text('2 月 29 日在平年自动按 2 月 28 日提醒')
          .fontSize(12)
          .fontColor($r('app.color.text_faint'))
          .width('100%')
      } else {
        Text('若某月天数不足所选日期（如 2 月），自动落在当月最后一天')
          .fontSize(12)
          .fontColor($r('app.color.text_faint'))
          .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  private buildSinceYearRow() {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text('起始年份（可选）')
          .fontSize(14)
          .fontColor($r('app.color.text_title'))
        Text(this.repeatMode === RepeatMode.LUNAR_YEARLY
          ? '填写后按农历年展示“第 N 周年”'
          : '填写后在列表与提醒中展示“第 N 周年”')
          .fontSize(11)
          .fontColor($r('app.color.text_faint'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.sinceYearText.trim().length > 0) {
        Text('清除')
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
          .backgroundColor($r('app.color.bg_muted'))
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .borderRadius(999)
          .onClick(() => {
            this.sinceYearText = '';
          })
      }

      TextInput({ text: this.sinceYearText, placeholder: '如 2020' })
        .type(InputType.Number)
        .width(86)
        .height(36)
        .fontSize(14)
        .textAlign(TextAlign.Center)
        .fontColor($r('app.color.text_primary'))
        .backgroundColor($r('app.color.bg_input'))
        .borderRadius(10)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .onChange((val: string) => {
          this.sinceYearText = val;
        })
    }
    .width('100%')
  }

  @Builder
  private buildYearlySection() {
    Column({ space: 12 }) {
      Text('每年月份')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_title'))
        .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(SOLAR_MONTHS, (month: number) => {
          Text(`${month}月`)
            .fontSize(12)
            .fontWeight(this.scheduleMonth === month ? FontWeight.Bold : FontWeight.Regular)
            .fontColor(this.scheduleMonth === month
              ? $r('app.color.text_on_brand')
              : $r('app.color.text_primary'))
            .backgroundColor(this.scheduleMonth === month
              ? $r('app.color.brand_primary')
              : $r('app.color.bg_muted'))
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(999)
            .margin({ right: 8, bottom: 8 })
            .onClick(() => {
              this.scheduleMonth = month;
              const maxDay = this.getSolarMaxDayForMonth(month);
              if (this.parseScheduleDay() > maxDay) {
                this.scheduleDayText = `${maxDay}`;
              }
            })
        }, (month: number) => `m-${month}`)
      }
      .width('100%')

      Divider().color($r('app.color.border_subtle'))

      this.buildMonthlySection('日期（几号）', this.getSolarMaxDayForMonth(this.scheduleMonth));

      Divider().color($r('app.color.border_subtle'))

      this.buildSinceYearRow();
    }
    .width('100%')
  }

  @Builder
  private buildLunarYearlySection() {
    Column({ space: 12 }) {
      Text('农历月份')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_title'))
        .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(LUNAR_MONTH_OPTIONS, (opt: LunarSelectOption) => {
          Text(this.lunarLeap && this.scheduleMonth === opt.value
            ? lunarMonthName(opt.value, true)
            : opt.label)
            .fontSize(12)
            .fontWeight(this.scheduleMonth === opt.value ? FontWeight.Bold : FontWeight.Regular)
            .fontColor(this.scheduleMonth === opt.value
              ? $r('app.color.text_on_brand')
              : $r('app.color.text_primary'))
            .backgroundColor(this.scheduleMonth === opt.value
              ? $r('app.color.brand_primary')
              : $r('app.color.bg_muted'))
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(999)
            .margin({ right: 8, bottom: 8 })
            .onClick(() => {
              this.scheduleMonth = opt.value;
            })
        }, (opt: LunarSelectOption) => `lm-${opt.value}`)
      }
      .width('100%')

      Divider().color($r('app.color.border_subtle'))

      // 农历日期选择
      Row({ space: 8 }) {
        Text('农历日期')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
        Blank()
        Button('-')
          .type(ButtonType.Circle)
          .width(32)
          .height(32)
          .fontSize(16)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => {
            this.stepScheduleDay(-1, 30);
          })

        Row({ space: 4 }) {
          Text(lunarDayName(this.parseScheduleDay()) || '请选择')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_text'))
          Text('›')
            .fontSize(15)
            .fontColor($r('app.color.text_faint'))
        }
        .padding({ left: 12, right: 10, top: 6, bottom: 6 })
        .backgroundColor($r('app.color.brand_soft'))
        .borderRadius(10)
        .onClick(() => {
          this.openLunarDayPicker();
        })

        Button('+')
          .type(ButtonType.Circle)
          .width(32)
          .height(32)
          .fontSize(16)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => {
            this.stepScheduleDay(1, 30);
          })
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(LUNAR_DAY_PRESETS, (day: number) => {
          Text(lunarDayName(day))
            .fontSize(12)
            .fontWeight(this.parseScheduleDay() === day ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.parseScheduleDay() === day
              ? $r('app.color.text_on_brand')
              : $r('app.color.text_primary'))
            .backgroundColor(this.parseScheduleDay() === day
              ? $r('app.color.brand_primary')
              : $r('app.color.bg_muted'))
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(999)
            .margin({ right: 8, bottom: 6 })
            .onClick(() => {
              this.scheduleDayText = `${day}`;
            })
        }, (day: number) => `ld-${day}`)
      }
      .width('100%')

      Row() {
        Column({ space: 2 }) {
          Text('目标为闰月')
            .fontSize(14)
            .fontColor($r('app.color.text_title'))
          Text('当年没有该闰月时，按同名常规月提醒')
            .fontSize(11)
            .fontColor($r('app.color.text_faint'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Toggle({ type: ToggleType.Switch, isOn: this.lunarLeap })
          .selectedColor($r('app.color.brand_primary'))
          .onChange((isOn: boolean) => {
            this.lunarLeap = isOn;
            if (isOn) {
              this.lunarIncludeLeap = false;
            }
          })
      }
      .width('100%')

      if (!this.lunarLeap) {
        Row() {
          Column({ space: 2 }) {
            Text('闰月也提醒')
              .fontSize(14)
              .fontColor($r('app.color.text_title'))
            Text('遇到同名闰月时，常规月与闰月各提醒一次')
              .fontSize(11)
              .fontColor($r('app.color.text_faint'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.lunarIncludeLeap })
            .selectedColor($r('app.color.brand_primary'))
            .onChange((isOn: boolean) => {
              this.lunarIncludeLeap = isOn;
            })
        }
        .width('100%')
      }

      Divider().color($r('app.color.border_subtle'))

      this.buildSinceYearRow();

      Text('农历小月没有三十时自动按廿九提醒，内置 1900–2100 年香港天文台农历数据')
        .fontSize(12)
        .lineHeight(18)
        .fontColor($r('app.color.text_faint'))
        .width('100%')
    }
    .width('100%')
  }

  @Builder
  private buildEveryNWeeksSection() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text('每隔几周')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
        Blank()
        Button('-')
          .type(ButtonType.Circle)
          .width(32)
          .height(32)
          .fontSize(16)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => {
            this.stepRepeatInterval(-1, 52);
          })

        TextInput({ text: this.repeatIntervalText, placeholder: '2-52' })
          .type(InputType.Number)
          .width(64)
          .height(36)
          .fontSize(14)
          .textAlign(TextAlign.Center)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_input'))
          .borderRadius(10)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .onChange((val: string) => {
            this.repeatIntervalText = val;
            this.clampAdvanceDays();
          })

        Button('+')
          .type(ButtonType.Circle)
          .width(32)
          .height(32)
          .fontSize(16)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => {
            this.stepRepeatInterval(1, 52);
          })

        Text('周')
          .fontSize(13)
          .fontColor($r('app.color.text_muted'))
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(WEEK_INTERVAL_PRESETS, (weeks: number) => {
          Text(`每 ${weeks} 周`)
            .fontSize(12)
            .fontWeight(this.repeatIntervalText.trim() === `${weeks}` ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.repeatIntervalText.trim() === `${weeks}`
              ? $r('app.color.text_on_brand')
              : $r('app.color.text_primary'))
            .backgroundColor(this.repeatIntervalText.trim() === `${weeks}`
              ? $r('app.color.brand_primary')
              : $r('app.color.bg_muted'))
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(999)
            .margin({ right: 8, bottom: 6 })
            .onClick(() => {
              this.repeatIntervalText = `${weeks}`;
              this.clampAdvanceDays();
            })
        }, (weeks: number) => `wk-${weeks}`)
      }
      .width('100%')

      Divider().color($r('app.color.border_subtle'))

      this.buildWeeklySection();

      Divider().color($r('app.color.border_subtle'))

      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('起始周（周一）')
            .fontSize(14)
            .fontColor($r('app.color.text_title'))
          Text('用于决定从本周还是下周开始间隔循环')
            .fontSize(11)
            .fontColor($r('app.color.text_faint'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row({ space: 4 }) {
          Text(this.anchorDate.length > 0 ? this.anchorDate : weekMondayOf(now()))
            .fontSize(13)
            .fontColor($r('app.color.brand_text'))
          Text('›')
            .fontSize(15)
            .fontColor($r('app.color.text_faint'))
        }
        .padding({ left: 10, right: 8, top: 6, bottom: 6 })
        .backgroundColor($r('app.color.brand_soft'))
        .borderRadius(10)
        .onClick(() => {
          this.openAnchorWeekPicker();
        })
      }
      .width('100%')

      Row({ space: 8 }) {
        Text('本周起')
          .fontSize(12)
          .fontColor(this.anchorDate === weekMondayOf(now())
            ? $r('app.color.text_on_brand')
            : $r('app.color.text_primary'))
          .backgroundColor(this.anchorDate === weekMondayOf(now())
            ? $r('app.color.brand_primary')
            : $r('app.color.bg_muted'))
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(999)
          .onClick(() => {
            this.anchorDate = weekMondayOf(now());
          })

        Text('下周起')
          .fontSize(12)
          .fontColor(this.anchorDate === weekMondayOf(addDays(now(), 7))
            ? $r('app.color.text_on_brand')
            : $r('app.color.text_primary'))
          .backgroundColor(this.anchorDate === weekMondayOf(addDays(now(), 7))
            ? $r('app.color.brand_primary')
            : $r('app.color.bg_muted'))
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(999)
          .onClick(() => {
            this.anchorDate = weekMondayOf(addDays(now(), 7));
          })
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  private buildEveryNMonthsSection() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text('每隔几个月')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
        Blank()
        Button('-')
          .type(ButtonType.Circle)
          .width(32)
          .height(32)
          .fontSize(16)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => {
            this.stepRepeatInterval(-1, 12);
          })

        TextInput({ text: this.repeatIntervalText, placeholder: '2-12' })
          .type(InputType.Number)
          .width(64)
          .height(36)
          .fontSize(14)
          .textAlign(TextAlign.Center)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_input'))
          .borderRadius(10)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .onChange((val: string) => {
            this.repeatIntervalText = val;
            this.clampAdvanceDays();
          })

        Button('+')
          .type(ButtonType.Circle)
          .width(32)
          .height(32)
          .fontSize(16)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => {
            this.stepRepeatInterval(1, 12);
          })

        Text('个月')
          .fontSize(13)
          .fontColor($r('app.color.text_muted'))
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(MONTH_INTERVAL_PRESETS, (preset: MonthIntervalPreset) => {
          Text(preset.label)
            .fontSize(12)
            .fontWeight(this.repeatIntervalText.trim() === `${preset.value}` ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.repeatIntervalText.trim() === `${preset.value}`
              ? $r('app.color.text_on_brand')
              : $r('app.color.text_primary'))
            .backgroundColor(this.repeatIntervalText.trim() === `${preset.value}`
              ? $r('app.color.brand_primary')
              : $r('app.color.bg_muted'))
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(999)
            .margin({ right: 8, bottom: 6 })
            .onClick(() => {
              this.repeatIntervalText = `${preset.value}`;
              this.clampAdvanceDays();
            })
        }, (preset: MonthIntervalPreset) => `mo-${preset.value}`)
      }
      .width('100%')

      Divider().color($r('app.color.border_subtle'))

      this.buildMonthlySection('当月几号', 31);

      Divider().color($r('app.color.border_subtle'))

      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('起始月份')
            .fontSize(14)
            .fontColor($r('app.color.text_title'))
          Text('决定从哪个月份开始按间隔推进')
            .fontSize(11)
            .fontColor($r('app.color.text_faint'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row({ space: 4 }) {
          Text(this.anchorMonth.length > 0 ? this.anchorMonth : monthKeyOf(now()))
            .fontSize(13)
            .fontColor($r('app.color.brand_text'))
          Text('›')
            .fontSize(15)
            .fontColor($r('app.color.text_faint'))
        }
        .padding({ left: 10, right: 8, top: 6, bottom: 6 })
        .backgroundColor($r('app.color.brand_soft'))
        .borderRadius(10)
        .onClick(() => {
          this.openAnchorMonthPicker();
        })
      }
      .width('100%')

      Row({ space: 8 }) {
        Text('本月起')
          .fontSize(12)
          .fontColor(this.anchorMonth === this.getNextMonthKey(0)
            ? $r('app.color.text_on_brand')
            : $r('app.color.text_primary'))
          .backgroundColor(this.anchorMonth === this.getNextMonthKey(0)
            ? $r('app.color.brand_primary')
            : $r('app.color.bg_muted'))
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(999)
          .onClick(() => {
            this.anchorMonth = this.getNextMonthKey(0);
          })

        Text('下月起')
          .fontSize(12)
          .fontColor(this.anchorMonth === this.getNextMonthKey(1)
            ? $r('app.color.text_on_brand')
            : $r('app.color.text_primary'))
          .backgroundColor(this.anchorMonth === this.getNextMonthKey(1)
            ? $r('app.color.brand_primary')
            : $r('app.color.bg_muted'))
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(999)
          .onClick(() => {
            this.anchorMonth = this.getNextMonthKey(1);
          })
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  private buildAdvanceDaysSection() {
    Column({ space: 10 }) {
      Row() {
        Text('提前提醒')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
        Blank()
        Text(this.advanceDays > 0
          ? `提前 ${this.advanceDays} 天${this.advanceWorkday ? '（避开非工作日）' : '再提醒一次'}`
          : '不提前')
          .fontSize(12)
          .fontColor(this.advanceDays > 0 ? $r('app.color.semantic_warning_text') : $r('app.color.text_faint'))
      }
      .width('100%')

      if (this.supportsRepeatOptions()) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.getAvailableAdvanceOptions(), (days: number) => {
            Text(days === 0 ? '不提前' : `提前 ${days} 天`)
              .fontSize(12)
              .fontWeight(this.advanceDays === days ? FontWeight.Medium : FontWeight.Regular)
              .fontColor(this.advanceDays === days
                ? $r('app.color.text_on_brand')
                : $r('app.color.text_primary'))
              .backgroundColor(this.advanceDays === days
                ? $r('app.color.semantic_warning')
                : $r('app.color.bg_muted'))
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .borderRadius(999)
              .margin({ right: 8, bottom: 6 })
              .onClick(() => {
                this.advanceDays = days;
              })
          }, (days: number) => `adv-${days}`)
        }
        .width('100%')

        if (this.advanceDays > 0) {
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text('避开非工作日')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title'))
              Text(ADVANCE_WORKDAY_HINT)
                .fontSize(11)
                .lineHeight(16)
                .fontColor($r('app.color.text_faint'))
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            Toggle({ type: ToggleType.Switch, isOn: this.advanceWorkday })
              .selectedColor($r('app.color.semantic_warning'))
              .onChange((isOn: boolean) => {
                this.advanceWorkday = isOn;
              })
          }
          .width('100%')
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .backgroundColor($r('app.color.bg_muted'))
          .borderRadius(10)
          .alignItems(VerticalAlign.Center)
        }

        Text('到提前天数当天同一时刻先提醒一次，原定时间仍会正常提醒')
          .fontSize(12)
          .fontColor($r('app.color.text_faint'))
          .width('100%')
      } else {
        Text('当前服务端未升级至 v3.2.0，暂不支持设置提前提醒')
          .fontSize(12)
          .fontColor($r('app.color.text_faint'))
          .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  private buildCronSection() {
    Column({ space: 10 }) {
      Text('Cron 表达式')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_title'))
        .width('100%')

      TextInput({
        text: this.cronExpression,
        placeholder: '分 时 日 月 周，如 0 9 * * 1-5'
      })
        .height(42)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
        .backgroundColor($r('app.color.bg_input'))
        .borderRadius(10)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .onChange((val: string) => {
          this.cronExpression = val;
        })

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(CRON_PRESETS, (preset: CronPreset) => {
          Text(preset.label)
            .fontSize(12)
            .fontColor(this.cronExpression.trim() === preset.expr
              ? $r('app.color.text_on_brand')
              : $r('app.color.text_primary'))
            .backgroundColor(this.cronExpression.trim() === preset.expr
              ? $r('app.color.brand_primary')
              : $r('app.color.bg_muted'))
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(999)
            .margin({ right: 8, bottom: 6 })
            .onClick(() => {
              this.cronExpression = preset.expr;
            })
        }, (preset: CronPreset) => preset.expr)
      }
      .width('100%')

      Text('支持 5 段（分 时 日 月 周）或 6/7 段（含秒）标准表达式')
        .fontSize(12)
        .fontColor($r('app.color.text_faint'))
        .width('100%')
    }
    .width('100%')
  }

  @Builder
  private buildPreviewBanner(preview: PreparedRecurringResult) {
    Column({ space: 6 }) {
      if (preview.error !== null) {
        Text(preview.error)
          .fontSize(12)
          .fontColor($r('app.color.semantic_danger_text'))
          .width('100%')
      } else if (preview.row !== null) {
        Text(`规则：${formatRecurringRule(preview.row)}`)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.brand_text'))
          .width('100%')

        if (formatRecurringEnd(preview.row).length > 0) {
          Text(`结束条件：${formatRecurringEnd(preview.row)}`)
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .width('100%')
        }

        if (isRecurringEnded(preview.row)) {
          Text('当前规则已满足结束条件，保存后将保持暂停状态')
            .fontSize(12)
            .fontColor($r('app.color.semantic_warning_text'))
            .width('100%')
        } else {
          if (this.getAdvancePreviewTrigger(preview.row) !== null) {
            Text(`下一次提前提醒：${this.formatTriggerWithWeekday(this.getAdvancePreviewTrigger(preview.row) as string)}`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.semantic_warning_text'))
              .width('100%')
          }

          Text('接下来 3 次提醒：')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .width('100%')

          ForEach(this.getUpcomingPreviewList(preview.row), (triggerAt: string, index: number) => {
            Row({ space: 6 }) {
              Text(`${index + 1}. ${this.formatTriggerWithWeekday(triggerAt)}`)
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))

              if (formatRecurringAnniversary(preview.row as SyncRecurringTaskRow, triggerAt).length > 0) {
                Text(formatRecurringAnniversary(preview.row as SyncRecurringTaskRow, triggerAt))
                  .fontSize(11)
                  .fontColor($r('app.color.semantic_violet_text'))
                  .backgroundColor($r('app.color.semantic_violet_soft'))
                  .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                  .borderRadius(999)
              }
            }
            .width('100%')
          }, (triggerAt: string, index: number) => `${index}-${triggerAt}`)
        }
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor(preview.error !== null
      ? $r('app.color.semantic_danger_soft')
      : $r('app.color.brand_soft'))
    .borderRadius(12)
  }

  private nextTriggerLabel(existing: SyncRecurringTaskRow): string {
    const display = this.store.recurringSchedule.find((row: SyncRecurringTaskRow): boolean => row.id === existing.id);
    const next = effectiveRecurringTrigger(display ?? existing);
    return next === null ? '暂无后续触发' : `当前下次触发：${formatRelativeBusinessTime(next)}`;
  }

  @Builder
  private buildEditStatusBanner(existing: SyncRecurringTaskRow) {
    Row({ space: 10 }) {
      Column({ space: 4 }) {
        Row({ space: 8 }) {
          Text(this.getStatusLabel(existing))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.getStatusTextColor(existing))
            .backgroundColor(this.getStatusBgColor(existing))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(999)

          Text(describeRepeatMode(existing.repeatMode))
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))

          if (formatRecurringAnniversary(existing).length > 0) {
            Text(formatRecurringAnniversary(existing))
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.semantic_violet_text'))
              .backgroundColor($r('app.color.semantic_violet_soft'))
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .borderRadius(999)
          }
        }

        Text(existing.isPaused
          ? (isRecurringEnded(existing) ? '已到结束条件，调整结束条件后可自动恢复' : '当前已暂停触发')
          : this.nextTriggerLabel(existing))
          .fontSize(12)
          .fontColor($r('app.color.text_faint'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (!this.readOnlyUnknownMode) {
        Button(existing.isPaused ? '恢复' : '暂停')
          .type(ButtonType.Capsule)
          .height(30)
          .fontSize(12)
          .fontColor(existing.isPaused
            ? $r('app.color.brand_text')
            : $r('app.color.text_muted'))
          .backgroundColor(existing.isPaused
            ? $r('app.color.brand_soft')
            : $r('app.color.bg_muted'))
          .onClick(() => {
            this.store.toggleRecurringPause(existing).catch(() => {});
          })
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor($r('app.color.bg_surface'))
    .borderRadius(16)
    .border({ width: 1, color: $r('app.color.border_subtle') })
  }

  @Builder
  private buildRestPeriodsSection() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text('以下时段不提醒')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_title'))
            if (!this.supportsRepeatOptions()) {
              Text('需服务端 v3.2.0')
                .fontSize(10)
                .fontColor($r('app.color.semantic_warning_text'))
                .backgroundColor($r('app.color.semantic_warning_soft'))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(999)
            }
          }
          Text(REST_PERIODS_HINT)
            .fontSize(12)
            .lineHeight(17)
            .fontColor($r('app.color.text_faint'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.restPeriods.length < MAX_REST_PERIODS) {
          Text('+ 添加')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.supportsRepeatOptions()
              ? $r('app.color.brand_text')
              : $r('app.color.text_faint'))
            .backgroundColor(this.supportsRepeatOptions()
              ? $r('app.color.brand_soft')
              : $r('app.color.bg_muted'))
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(999)
            .onClick(() => {
              this.addRestPeriod();
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      if (this.restPeriods.length > 0) {
        Column({ space: 8 }) {
          ForEach(this.restPeriods, (period: RestPeriod, index: number) => {
            Row({ space: 8 }) {
              Text(period.start || '12:00')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(8)
                .onClick(() => {
                  this.openTimePicker(period.start, 12, 0, (picked: string) => {
                    this.updateRestPeriod(index, picked, period.end);
                  });
                })

              Text('至')
                .fontSize(12)
                .fontColor($r('app.color.text_faint'))

              Text(period.end || '14:00')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(8)
                .onClick(() => {
                  this.openTimePicker(period.end, 14, 0, (picked: string) => {
                    this.updateRestPeriod(index, period.start, picked);
                  });
                })

              if (period.start > period.end) {
                Text('跨午夜')
                  .fontSize(10)
                  .fontColor($r('app.color.semantic_violet_text'))
                  .backgroundColor($r('app.color.semantic_violet_soft'))
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .borderRadius(999)
              }

              Blank()

              Text('移除')
                .fontSize(12)
                .fontColor($r('app.color.semantic_danger_text'))
                .padding({ left: 8, right: 4, top: 4, bottom: 4 })
                .onClick(() => {
                  this.removeRestPeriod(index);
                })
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.bg_muted'))
            .borderRadius(10)
            .alignItems(VerticalAlign.Center)
          }, (period: RestPeriod, index: number) => `rest-${index}-${period.start}-${period.end}`)
        }
        .width('100%')

        if (formatRestPeriods(this.restPeriods).length > 0) {
          Text(`当前：${formatRestPeriods(this.restPeriods)}（最多 ${MAX_REST_PERIODS} 段）`)
            .fontSize(11)
            .fontColor($r('app.color.text_faint'))
            .width('100%')
        }
      }
    }
    .width('100%')
  }

  @Builder
  private buildWorkdayOnlySection() {
    Column({ space: 6 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text('仅法定工作日生效')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_title'))
            if (!this.supportsRepeatOptions()) {
              Text('需服务端 v3.2.0')
                .fontSize(10)
                .fontColor($r('app.color.semantic_warning_text'))
                .backgroundColor($r('app.color.semantic_warning_soft'))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(999)
            }
          }
          Text(`${WORKDAY_ONLY_HINT}（内置 ${this.getHolidayYearRangeText()} 节假日）`)
            .fontSize(12)
            .lineHeight(17)
            .fontColor($r('app.color.text_faint'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Toggle({ type: ToggleType.Switch, isOn: this.workdayOnly })
          .selectedColor($r('app.color.brand_primary'))
          .enabled(this.supportsRepeatOptions() || this.workdayOnly)
          .onChange((isOn: boolean) => {
            if (isOn && !this.supportsRepeatOptions()) {
              this.workdayOnly = false;
              this.store.showToast('请先把服务端升级到 v3.2.0');
              return;
            }
            this.workdayOnly = isOn;
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
  }

  @Builder
  private buildTodoOnTriggerSection() {
    Column({ space: 6 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text('到点生成便签待办')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(supportsTodoOnTrigger(this.repeatMode)
                ? $r('app.color.text_title')
                : $r('app.color.text_faint'))
            if (!this.supportsRepeatOptions()) {
              Text('需服务端 v3.2.0')
                .fontSize(10)
                .fontColor($r('app.color.semantic_warning_text'))
                .backgroundColor($r('app.color.semantic_warning_soft'))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(999)
            }
          }
          Text(!supportsTodoOnTrigger(this.repeatMode)
            ? '区间间隔模式一天提醒多次，不支持生成待办'
            : (!this.supportsRepeatOptions() ? '当前云端服务版本过低，不支持生成待办' : TODO_ON_TRIGGER_HINT))
            .fontSize(12)
            .lineHeight(17)
            .fontColor($r('app.color.text_faint'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Toggle({
          type: ToggleType.Switch,
          isOn: supportsTodoOnTrigger(this.repeatMode) && this.todoOnTrigger
        })
          .selectedColor($r('app.color.brand_primary'))
          .enabled(supportsTodoOnTrigger(this.repeatMode) && (this.supportsRepeatOptions() || this.todoOnTrigger))
          .onChange((isOn: boolean) => {
            if (!supportsTodoOnTrigger(this.repeatMode)) {
              return;
            }
            if (isOn && !this.supportsRepeatOptions()) {
              this.todoOnTrigger = false;
              this.store.showToast('请先把服务端升级到 v3.2.0');
              return;
            }
            this.todoOnTrigger = isOn;
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
  }

  build() {
    NavDestination() {
      Column() {
        // 顶部栏
        Row() {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .padding({ right: 12, top: 6, bottom: 6 })
            .onClick(() => {
              this.navPathStack.pop();
            })

          Text(this.isEditMode() ? '编辑循环提醒' : '新建循环提醒')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)

          if (!this.readOnlyUnknownMode) {
            Text(this.saving ? '保存中' : '保存')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_primary'))
              .padding({ left: 12, top: 6, bottom: 6 })
              .onClick(() => {
                this.handleSave().catch(() => {});
              })
          } else {
            Text('    ')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        Scroll() {
          Column({ space: 14 }) {
            // 编辑态状态条
            if (this.getExistingRow() !== null) {
              this.buildEditStatusBanner(this.getExistingRow() as SyncRecurringTaskRow);
            }

            if (this.readOnlyUnknownMode) {
              Column({ space: 6 }) {
                Text(`暂不支持编辑循环模式：${this.unknownModeRaw}`)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.semantic_warning_text'))
                Text('该规则由更高版本客户端创建，为避免同步覆盖数据，当前版本仅提供只读展示，请升级应用后再编辑。')
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor($r('app.color.text_muted'))
              }
              .width('100%')
              .padding(14)
              .backgroundColor($r('app.color.semantic_warning_soft'))
              .borderRadius(16)
              .alignItems(HorizontalAlign.Start)
            }

            // 提醒内容
            Column({ space: 10 }) {
              Text('提醒内容')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
              TextArea({
                text: this.description,
                placeholder: '输入循环提醒内容，如：喝水拉伸、妈妈生日、季度报税'
              })
                .height(76)
                .fontSize(15)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .enabled(!this.readOnlyUnknownMode)
                .onChange((val: string) => {
                  this.description = val;
                })
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .alignItems(HorizontalAlign.Start)

            if (!this.readOnlyUnknownMode) {
              // 重复模式选择
              Column({ space: 10 }) {
                Row() {
                  Text('重复模式')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                  Blank()
                  if (!this.supportsRepeatOptions()) {
                    Text('部分模式需服务端 v3.2.0')
                      .fontSize(11)
                      .fontColor($r('app.color.semantic_warning_text'))
                  }
                }
                .width('100%')

                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(REPEAT_MODE_OPTIONS, (opt: RepeatModeOption) => {
                    Text(this.isModeDisabled(opt.value) ? `${opt.label}（需升级）` : opt.label)
                      .fontSize(12)
                      .fontWeight(this.repeatMode === opt.value ? FontWeight.Bold : FontWeight.Medium)
                      .fontColor(this.repeatMode === opt.value
                        ? $r('app.color.text_on_brand')
                        : (this.isModeDisabled(opt.value) ? $r('app.color.text_faint') : $r('app.color.text_primary')))
                      .backgroundColor(this.repeatMode === opt.value
                        ? $r('app.color.brand_primary')
                        : $r('app.color.bg_muted'))
                      .opacity(this.isModeDisabled(opt.value) ? 0.55 : 1)
                      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                      .borderRadius(999)
                      .margin({ right: 8, bottom: 8 })
                      .onClick(() => {
                        this.selectRepeatMode(opt.value);
                      })
                  }, (opt: RepeatModeOption) => opt.value)
                }
                .width('100%')
              }
              .width('100%')
              .padding(16)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(16)
              .border({ width: 1, color: $r('app.color.border_subtle') })

              // 规则配置
              Column({ space: 14 }) {
                Text('规则配置')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')

                if (this.repeatMode === RepeatMode.INTERVAL_RANGE) {
                  this.buildIntervalSection();
                } else if (this.repeatMode === RepeatMode.CRON) {
                  this.buildCronSection();
                } else {
                  if (this.repeatMode === RepeatMode.WEEKLY) {
                    this.buildWeeklySection();
                    Divider().color($r('app.color.border_subtle'))
                  } else if (this.repeatMode === RepeatMode.MONTHLY) {
                    this.buildMonthlySection('每月几号', 31);
                    Divider().color($r('app.color.border_subtle'))
                  } else if (this.repeatMode === RepeatMode.YEARLY) {
                    this.buildYearlySection();
                    Divider().color($r('app.color.border_subtle'))
                  } else if (this.repeatMode === RepeatMode.LUNAR_YEARLY) {
                    this.buildLunarYearlySection();
                    Divider().color($r('app.color.border_subtle'))
                  } else if (this.repeatMode === RepeatMode.EVERY_N_WEEKS) {
                    this.buildEveryNWeeksSection();
                    Divider().color($r('app.color.border_subtle'))
                  } else if (this.repeatMode === RepeatMode.EVERY_N_MONTHS) {
                    this.buildEveryNMonthsSection();
                    Divider().color($r('app.color.border_subtle'))
                  }

                  if (this.needsScheduleTime()) {
                    this.buildScheduleTimeSection();
                  }

                  if (this.getCurrentMaxAdvanceDays() > 0) {
                    Divider().color($r('app.color.border_subtle'))
                    this.buildAdvanceDaysSection();
                  }

                  if (this.repeatMode === RepeatMode.WORKDAY) {
                    Text(`跳过中国法定节假日，调休上班日照常提醒（内置 ${this.getHolidayYearRangeText()} 节假日，其他年份按周一至周五）`)
                      .fontSize(12)
                      .lineHeight(18)
                      .fontColor($r('app.color.text_faint'))
                      .width('100%')
                  } else if (this.repeatMode === RepeatMode.MONTHLY_LAST_WORKDAY) {
                    Text('月末遇周末或法定节假日时，自动提前至最近一个工作日')
                      .fontSize(12)
                      .lineHeight(18)
                      .fontColor($r('app.color.text_faint'))
                      .width('100%')
                  }
                }

                Divider().color($r('app.color.border_subtle'))

                Row({ space: 8 }) {
                  Text('更多选项')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_title'))
                  Blank()
                  if (!this.moreOptionsExpanded) {
                    Text(this.getMoreOptionsSummary())
                      .fontSize(12)
                      .fontColor($r('app.color.text_faint'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  Text(this.moreOptionsExpanded ? '收起 ▴' : '展开 ▾')
                    .fontSize(12)
                    .fontColor($r('app.color.brand_primary'))
                }
                .width('100%')
                .padding({ top: 2, bottom: 2 })
                .onClick(() => {
                  this.moreOptionsExpanded = !this.moreOptionsExpanded;
                })

                if (this.moreOptionsExpanded) {
                  Column({ space: 14 }) {
                    if (this.repeatMode === RepeatMode.INTERVAL_RANGE) {
                      this.buildRestPeriodsSection();
                    }

                    if (supportsWorkdayOnly(this.repeatMode)) {
                      if (this.repeatMode === RepeatMode.INTERVAL_RANGE) {
                        Divider().color($r('app.color.border_subtle'))
                      }
                      this.buildWorkdayOnlySection();
                    }

                    if (supportsTodoOnTrigger(this.repeatMode)) {
                      Divider().color($r('app.color.border_subtle'))
                      this.buildTodoOnTriggerSection();
                    }
                  }
                  .width('100%')
                }

                this.buildPreviewBanner(this.getPreviewResult());
              }
              .width('100%')
              .padding(16)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(16)
              .border({ width: 1, color: $r('app.color.border_subtle') })

              // 标签与结束条件
              Column({ space: 12 }) {
                Text('标签与结束条件')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')

                TextInput({
                  text: this.tagsText,
                  placeholder: '标签（可选，多个用逗号分隔，如 健康,周会）'
                })
                  .height(42)
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onChange((val: string) => {
                    this.tagsText = val;
                  })

                Divider().color($r('app.color.border_subtle'))

                // 结束日期
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text('结束日期')
                      .fontSize(14)
                      .fontColor($r('app.color.text_title'))
                    Text('含当天，留空则不限日期')
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                  }
                  .alignItems(HorizontalAlign.Start)

                  Blank()

                  if (this.endsOn.trim().length > 0) {
                    Text('不限')
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                      .backgroundColor($r('app.color.bg_muted'))
                      .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                      .borderRadius(999)
                      .onClick(() => {
                        this.endsOn = '';
                      })
                  }

                  Row({ space: 4 }) {
                    Text(this.endsOn.trim().length > 0 ? this.endsOn.trim() : '不限日期')
                      .fontSize(13)
                      .fontColor(this.endsOn.trim().length > 0
                        ? $r('app.color.brand_text')
                        : $r('app.color.text_faint'))
                    Text('›')
                      .fontSize(15)
                      .fontColor($r('app.color.text_faint'))
                  }
                  .padding({ left: 10, right: 8, top: 6, bottom: 6 })
                  .backgroundColor(this.endsOn.trim().length > 0 ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                  .borderRadius(10)
                  .onClick(() => {
                    this.openEndDatePicker();
                  })
                }
                .width('100%')

                // 提醒次数
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(this.isEditMode() ? '剩余次数' : '提醒次数')
                      .fontSize(14)
                      .fontColor($r('app.color.text_title'))
                    Text(`留空不限，上限 ${MAX_REPEAT_COUNT} 次`)
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                  }
                  .alignItems(HorizontalAlign.Start)

                  Blank()

                  if (this.remainingCountText.trim().length > 0) {
                    Text('不限')
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                      .backgroundColor($r('app.color.bg_muted'))
                      .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                      .borderRadius(999)
                      .onClick(() => {
                        this.remainingCountText = '';
                      })
                  }

                  TextInput({ text: this.remainingCountText, placeholder: '不限' })
                    .type(InputType.Number)
                    .width(86)
                    .height(36)
                    .fontSize(14)
                    .textAlign(TextAlign.Center)
                    .fontColor($r('app.color.text_primary'))
                    .backgroundColor($r('app.color.bg_input'))
                    .borderRadius(10)
                    .border({ width: 1, color: $r('app.color.border_subtle') })
                    .onChange((val: string) => {
                      this.remainingCountText = val;
                    })

                  Text('次')
                    .fontSize(13)
                    .fontColor($r('app.color.text_muted'))
                }
                .width('100%')

                if (this.getEndHint().length > 0) {
                  Text(this.getEndHint())
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_warning_text'))
                    .width('100%')
                }
              }
              .width('100%')
              .padding(16)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(16)
              .border({ width: 1, color: $r('app.color.border_subtle') })
            }

            // 底部操作按钮
            if (!this.isEditMode()) {
              Button(this.saving ? '创建中…' : '创建并同步循环提醒')
                .type(ButtonType.Capsule)
                .width('100%')
                .height(46)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.brand_primary'))
                .enabled(!this.saving)
                .onClick(() => {
                  this.handleSave().catch(() => {});
                })
            } else {
              Row({ space: 12 }) {
                if (!this.readOnlyUnknownMode) {
                  Button(this.saving ? '保存中…' : '保存修改')
                    .type(ButtonType.Capsule)
                    .layoutWeight(1)
                    .height(44)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_on_brand'))
                    .backgroundColor($r('app.color.brand_primary'))
                    .enabled(!this.saving)
                    .onClick(() => {
                      this.handleSave().catch(() => {});
                    })
                }

                Button('移入回收站')
                  .type(ButtonType.Capsule)
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(14)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .backgroundColor($r('app.color.semantic_danger_soft'))
                  .onClick(() => {
                    this.store.deleteRecurring(this.recurringId).then(() => {
                      this.navPathStack.pop();
                    }).catch(() => {});
                  })
              }
              .width('100%')
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14, bottom: this.store.bottomAvoidVp + 28 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
      .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
    .hideTitleBar(true)
  }
}
