import {
  createDefaultRecurringDraft,
  describeRepeatMode,
  effectiveRecurringTrigger,
  formatRecurringEnd,
  formatRecurringRule,
  isRecurringEnded,
  MAX_REPEAT_COUNT,
  PreparedRecurringResult,
  prepareCreateRecurring,
  prepareUpdateRecurring,
  RecurringDraft,
  recurringDraftFromRow,
  REPEAT_MODE_OPTIONS,
  RepeatModeOption,
  WEEKDAY_MASK_ALL,
  WEEKDAY_MASK_WORKDAYS
} from '../../common/recurrence';
import { formatDate, formatRelativeBusinessTime, now, parseBusinessDateTime } from '../../common/time';
import { isKnownRepeatMode, parseRepeatMode, RepeatMode, RepeatModeValue } from '../../models/kinds';
import { SyncRecurringTaskRow } from '../../models/syncModels';
import { AppStore } from '../../stores/AppStore';

interface WeekdayItem {
  label: string;
  bit: number;
}

interface CronPreset {
  label: string;
  expr: string;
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

const INTERVAL_PRESETS: number[] = [15, 30, 60, 90, 120];
const SCHEDULE_TIME_PRESETS: string[] = ['09:00', '12:00', '14:00', '18:00', '21:00'];
const MONTH_DAY_PRESETS: number[] = [1, 5, 10, 15, 20, 28];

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

  private buildDraft(): RecurringDraft {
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
      remainingCount: this.parseRemainingCount()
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
      remainingCount: draft.remainingCount
    };
    const existing = this.getExistingRow();
    if (existing !== null) {
      return prepareUpdateRecurring(existing, previewDraft);
    }
    return prepareCreateRecurring(previewDraft);
  }

  private needsScheduleTime(): boolean {
    return this.repeatMode === RepeatMode.DAILY ||
      this.repeatMode === RepeatMode.WORKDAY ||
      this.repeatMode === RepeatMode.WEEKLY ||
      this.repeatMode === RepeatMode.MONTHLY ||
      this.repeatMode === RepeatMode.MONTHLY_LAST_DAY ||
      this.repeatMode === RepeatMode.MONTHLY_LAST_WORKDAY;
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

  private toggleWeekdayBit(bit: number): void {
    if ((this.scheduleWeekdays & bit) !== 0) {
      this.scheduleWeekdays = this.scheduleWeekdays & (~bit & WEEKDAY_MASK_ALL);
    } else {
      this.scheduleWeekdays = (this.scheduleWeekdays | bit) & WEEKDAY_MASK_ALL;
    }
  }

  private stepScheduleDay(delta: number): void {
    const current = this.parseScheduleDay();
    const base = current >= 1 && current <= 31 ? current : 1;
    const next = Math.min(31, Math.max(1, base + delta));
    this.scheduleDayText = `${next}`;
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
  private buildMonthlySection() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('每月几号')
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
            this.stepScheduleDay(-1);
          })

        TextInput({ text: this.scheduleDayText, placeholder: '1-31' })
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
            this.stepScheduleDay(1);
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

      Text('若某月天数不足所选日期（如 2 月），自动落在当月最后一天')
        .fontSize(12)
        .fontColor($r('app.color.text_faint'))
        .width('100%')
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
    Column({ space: 4 }) {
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
          Text(`预计下次触发：${formatRelativeBusinessTime(preview.row.nextTrigger)}`)
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .width('100%')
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
        }

        Text(existing.isPaused
          ? (isRecurringEnded(existing) ? '已到结束条件，调整结束条件后可自动恢复' : '当前已暂停触发')
          : `当前下次触发：${formatRelativeBusinessTime(effectiveRecurringTrigger(existing))}`)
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
                placeholder: '输入循环提醒内容，如：喝水拉伸、周会准备'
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
                Text('重复模式')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')

                Flex({ wrap: FlexWrap.Wrap }) {
                  ForEach(REPEAT_MODE_OPTIONS, (opt: RepeatModeOption) => {
                    Text(opt.label)
                      .fontSize(12)
                      .fontWeight(this.repeatMode === opt.value ? FontWeight.Bold : FontWeight.Medium)
                      .fontColor(this.repeatMode === opt.value
                        ? $r('app.color.text_on_brand')
                        : $r('app.color.text_primary'))
                      .backgroundColor(this.repeatMode === opt.value
                        ? $r('app.color.brand_primary')
                        : $r('app.color.bg_muted'))
                      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                      .borderRadius(999)
                      .margin({ right: 8, bottom: 8 })
                      .onClick(() => {
                        this.repeatMode = opt.value;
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
                    this.buildMonthlySection();
                    Divider().color($r('app.color.border_subtle'))
                  }

                  if (this.needsScheduleTime()) {
                    this.buildScheduleTimeSection();
                  }

                  if (this.repeatMode === RepeatMode.WORKDAY) {
                    Text('跳过中国法定节假日，调休上班日照常提醒（内置 2025–2026 年节假日，其他年份按周一至周五）')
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
