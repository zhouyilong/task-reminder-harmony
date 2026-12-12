import {
  MAX_REMINDER_OFFSET_MINUTES,
  MAX_REMINDER_POINTS,
  SYNC_FEATURE_TASK_REMINDER_OFFSETS
} from '../../common/constants';
import { Countdown, dueCountdown } from '../../common/countdown';
import { formatFocusDuration } from '../../common/focusStats';
import {
  computeReminderPoints,
  computeSingleReminderTime,
  formatLead,
  inferSingleLeadMinutes,
  LeadOption,
  MULTI_LEAD_OPTIONS,
  nextReminderCursor,
  normalizeReminderOffsets,
  reminderOffsetsFromDb,
  reminderOffsetsToDb
} from '../../common/due';
import {
  addDays,
  addMinutes,
  formatDateTime,
  formatRelativeBusinessTime,
  now,
  parseBusinessDateTime
} from '../../common/time';
import { TaskUpdatePatch } from '../../data/rdb/TaskDao';
import { TaskStatus, TimeSessionKind } from '../../models/kinds';
import { SyncTaskRow } from '../../models/syncModels';
import { AppStore, RouteParamId } from '../../stores/AppStore';

interface CustomUnitOption {
  key: string;
  label: string;
  multiplier: number;
}

const CUSTOM_UNIT_OPTIONS: CustomUnitOption[] = [
  { key: 'min', label: '分钟', multiplier: 1 },
  { key: 'hour', label: '小时', multiplier: 60 },
  { key: 'day', label: '天', multiplier: 1440 }
];

@ComponentV2
export struct TaskDetailView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Require @Param taskId: string;
  @Local store: AppStore = AppStore.obtain();

  @Local description: string = '';
  @Local project: string = '';
  @Local tagsText: string = '';
  @Local priority: number = 0;
  @Local urgent: boolean = false;
  @Local reminderTime: string | null = null;
  @Local dueAt: string | null = null;
  @Local selectedOffsets: number[] = [];
  @Local customManualReminder: boolean = false;
  @Local showCustomLeadInput: boolean = false;
  @Local customLeadValue: string = '';
  @Local customLeadUnit: string = 'min';
  @Local scheduleDirty: boolean = false;
  private initialCompleted: boolean = false;
  @Local completed: boolean = false;
  @Local saving: boolean = false;

  aboutToAppear(): void {
    const row: SyncTaskRow | null = this.store.getTaskById(this.taskId);
    if (row !== null) {
      this.description = row.description;
      this.project = row.project;
      this.tagsText = row.tags;
      this.priority = row.priority;
      this.urgent = row.urgent;
      this.reminderTime = row.reminderTime;
      this.dueAt = row.dueAt;
      this.initialCompleted = row.status === TaskStatus.COMPLETED;
      this.completed = this.initialCompleted;
      this.initReminderSelection(row);
    }
  }

  private initReminderSelection(row: SyncTaskRow): void {
    if (row.dueAt === null) {
      this.selectedOffsets = [];
      this.customManualReminder = row.reminderTime !== null;
      return;
    }
    const existingOffsets = reminderOffsetsFromDb(row.reminderOffsets);
    if (existingOffsets.length >= 2) {
      this.selectedOffsets = existingOffsets;
      this.customManualReminder = false;
      return;
    }
    if (row.reminderTime === null) {
      this.selectedOffsets = [];
      this.customManualReminder = false;
      return;
    }
    const inferred = inferSingleLeadMinutes(row.dueAt, row.reminderTime);
    if (inferred !== null && inferred >= 0) {
      this.selectedOffsets = [inferred];
      this.customManualReminder = false;
    } else {
      this.selectedOffsets = [];
      this.customManualReminder = true;
    }
  }

  private getTaskFocusSeconds(): number {
    return this.store.getTaskFocusSeconds(this.taskId);
  }

  private getTaskFocusCount(): number {
    let count = 0;
    for (let i = 0; i < this.store.timeSessions.length; i++) {
      const s = this.store.timeSessions[i];
      if (s.taskId === this.taskId && s.deletedAt === null) {
        count++;
      }
    }
    return count;
  }

  private getTaskPomodoroCount(): number {
    let count = 0;
    for (let i = 0; i < this.store.timeSessions.length; i++) {
      const s = this.store.timeSessions[i];
      if (s.taskId === this.taskId && s.deletedAt === null &&
        s.kind === TimeSessionKind.POMODORO && s.completed) {
        count++;
      }
    }
    return count;
  }

  private supportsMultiReminder(): boolean {
    return this.store.supportsSyncFeature(SYNC_FEATURE_TASK_REMINDER_OFFSETS);
  }

  private getCustomExtraOffsets(): number[] {
    const presetValues: number[] = MULTI_LEAD_OPTIONS.map((item: LeadOption): number => item.value);
    return this.selectedOffsets.filter((offset: number): boolean => !presetValues.includes(offset));
  }

  private syncReminderFromOffsets(): void {
    if (this.dueAt === null) {
      this.selectedOffsets = [];
      this.reminderTime = null;
      this.customManualReminder = false;
      return;
    }
    const normalized = normalizeReminderOffsets(this.selectedOffsets);
    this.selectedOffsets = normalized;
    this.customManualReminder = false;
    if (normalized.length === 0) {
      this.reminderTime = null;
    } else if (normalized.length === 1) {
      this.reminderTime = computeSingleReminderTime(this.dueAt, normalized[0]);
    } else {
      this.reminderTime = nextReminderCursor(this.dueAt, normalized);
    }
  }

  private applyDueAt(ts: string): void {
    this.dueAt = ts;
    this.scheduleDirty = true;
    if (this.selectedOffsets.length === 0 && !this.customManualReminder) {
      this.selectedOffsets = [0];
    }
    if (!this.customManualReminder) {
      this.syncReminderFromOffsets();
    } else {
      this.reminderTime = ts;
      this.selectedOffsets = [0];
      this.customManualReminder = false;
    }
  }

  private toggleLeadOffset(minutes: number): void {
    if (this.dueAt === null) {
      return;
    }
    this.scheduleDirty = true;
    if (!this.supportsMultiReminder()) {
      this.selectedOffsets = [minutes];
      this.syncReminderFromOffsets();
      return;
    }
    if (this.selectedOffsets.includes(minutes)) {
      this.selectedOffsets = this.selectedOffsets.filter((item: number): boolean => item !== minutes);
    } else {
      if (this.selectedOffsets.length >= MAX_REMINDER_POINTS) {
        this.store.showToast(`最多设置 ${MAX_REMINDER_POINTS} 个提醒点`);
        return;
      }
      const next = this.selectedOffsets.slice();
      next.push(minutes);
      this.selectedOffsets = normalizeReminderOffsets(next);
    }
    this.syncReminderFromOffsets();
  }

  private selectNoReminder(): void {
    this.scheduleDirty = true;
    this.selectedOffsets = [];
    this.customManualReminder = false;
    this.reminderTime = null;
  }

  private addCustomLeadOffset(): void {
    const raw = this.customLeadValue.trim();
    if (raw.length === 0 || !/^\d+$/.test(raw)) {
      this.store.showToast('请输入有效的正整数');
      return;
    }
    const unit = CUSTOM_UNIT_OPTIONS.find((item: CustomUnitOption): boolean => item.key === this.customLeadUnit);
    const multiplier = unit !== undefined ? unit.multiplier : 1;
    const minutes = Number(raw) * multiplier;
    if (!Number.isInteger(minutes) || minutes < 0 || minutes > MAX_REMINDER_OFFSET_MINUTES) {
      this.store.showToast('提前量需在 0 分钟至 30 天之间');
      return;
    }
    this.scheduleDirty = true;
    if (!this.supportsMultiReminder()) {
      this.selectedOffsets = [minutes];
      this.syncReminderFromOffsets();
      this.customLeadValue = '';
      this.showCustomLeadInput = false;
      return;
    }
    if (!this.selectedOffsets.includes(minutes)) {
      if (this.selectedOffsets.length >= MAX_REMINDER_POINTS) {
        this.store.showToast(`最多设置 ${MAX_REMINDER_POINTS} 个提醒点`);
        return;
      }
      const next = this.selectedOffsets.slice();
      next.push(minutes);
      this.selectedOffsets = normalizeReminderOffsets(next);
    }
    this.syncReminderFromOffsets();
    this.customLeadValue = '';
    this.showCustomLeadInput = false;
  }

  private setDuePresetOffset(minutes: number): void {
    const dt = addMinutes(now(), minutes);
    dt.setSeconds(0, 0);
    this.applyDueAt(formatDateTime(dt));
  }

  private setDuePresetDay(dayOffset: number, hour: number): void {
    const dt = addDays(now(), dayOffset);
    dt.setHours(hour, 0, 0, 0);
    this.applyDueAt(formatDateTime(dt));
  }

  private openDuePicker(): void {
    const currentText = this.dueAt ?? this.reminderTime;
    const parsed = currentText !== null ? parseBusinessDateTime(currentText) : null;
    const initialDate = parsed !== null ? parsed : now();
    const options: DatePickerDialogOptions = {
      start: new Date(2020, 0, 1),
      end: new Date(2099, 11, 31),
      selected: initialDate,
      showTime: true,
      useMilitaryTime: true,
      onDateAccept: (value: Date) => {
        const picked = new Date(value.getTime());
        picked.setSeconds(0, 0);
        this.applyDueAt(formatDateTime(picked));
      }
    };
    this.getUIContext().showDatePickerDialog(options);
  }

  private openManualReminderPicker(): void {
    const currentText = this.reminderTime ?? this.dueAt;
    const parsed = currentText !== null ? parseBusinessDateTime(currentText) : null;
    const initialDate = parsed !== null ? parsed : now();
    const options: DatePickerDialogOptions = {
      start: new Date(2020, 0, 1),
      end: new Date(2099, 11, 31),
      selected: initialDate,
      showTime: true,
      useMilitaryTime: true,
      onDateAccept: (value: Date) => {
        const picked = new Date(value.getTime());
        picked.setSeconds(0, 0);
        this.scheduleDirty = true;
        this.reminderTime = formatDateTime(picked);
        this.selectedOffsets = [];
        this.customManualReminder = true;
      }
    };
    this.getUIContext().showDatePickerDialog(options);
  }

  private getComputedPoints(): string[] {
    if (this.dueAt === null || this.selectedOffsets.length < 2) {
      return [];
    }
    return computeReminderPoints(this.dueAt, this.selectedOffsets);
  }

  private getDueCountdown(): Countdown | null {
    if (this.completed || this.dueAt === null) {
      return null;
    }
    return dueCountdown(this.dueAt);
  }

  private getCountdownTextColor(countdown: Countdown): Resource {
    if (countdown.tone === 'overdue') {
      return $r('app.color.semantic_danger_text');
    }
    if (countdown.tone === 'today' || countdown.tone === 'soon') {
      return $r('app.color.semantic_warning_text');
    }
    return $r('app.color.text_muted');
  }

  private getCountdownBgColor(countdown: Countdown): Resource {
    if (countdown.tone === 'overdue') {
      return $r('app.color.semantic_danger_soft');
    }
    if (countdown.tone === 'today' || countdown.tone === 'soon') {
      return $r('app.color.semantic_warning_soft');
    }
    return $r('app.color.bg_muted');
  }

  private async handleSave(): Promise<void> {
    if (this.description.trim().length === 0) {
      this.store.showToast('待办标题不能为空');
      return;
    }
    this.saving = true;
    try {
      const patch: TaskUpdatePatch = {
        description: this.description.trim(),
        project: this.project,
        tags: this.tagsText,
        priority: this.priority,
        urgent: this.urgent
      };
      // 编辑期间桌面端可能已更新状态，只提交用户实际切换的完成状态。
      if (this.completed !== this.initialCompleted) {
        patch.status = this.completed ? TaskStatus.COMPLETED : TaskStatus.PENDING;
      }
      if (this.scheduleDirty) {
        patch.dueAt = this.dueAt;
        patch.reminderTime = this.reminderTime;
        if (this.dueAt === null || this.customManualReminder || this.selectedOffsets.length < 2) {
          patch.reminderOffsets = null;
        } else if (this.supportsMultiReminder()) {
          patch.reminderOffsets = reminderOffsetsToDb(this.selectedOffsets);
        } else {
          patch.reminderOffsets = null;
        }
      }
      await this.store.updateTask(this.taskId, patch);
      this.store.showToast('已保存修改');
      this.navPathStack.pop();
    } finally {
      this.saving = false;
    }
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

          Text('待办详情')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)

          Text(this.saving ? '保存中' : '保存')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_primary'))
            .padding({ left: 12, top: 6, bottom: 6 })
            .onClick(() => {
              this.handleSave().catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        Scroll() {
          Column({ space: 14 }) {
            // 标题与状态
            Column({ space: 10 }) {
              Text('待办标题')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
              TextArea({ text: this.description, placeholder: '输入待办内容' })
                .height(84)
                .fontSize(15)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.border_subtle') })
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

            // 累计专注统计（来自跨端同步的计时记录）
            if (this.getTaskFocusSeconds() > 0) {
              Row({ space: 10 }) {
                Column({ space: 3 }) {
                  Text('累计专注时长')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                  Text(formatFocusDuration(this.getTaskFocusSeconds()))
                    .fontSize(18)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.semantic_violet_text'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Column({ space: 2 }) {
                  Text(`共 ${this.getTaskFocusCount()} 段计时`)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                  if (this.getTaskPomodoroCount() > 0) {
                    Text(`含 ${this.getTaskPomodoroCount()} 个完整番茄`)
                      .fontSize(11)
                      .fontColor($r('app.color.text_muted'))
                  }
                }
                .alignItems(HorizontalAlign.End)
              }
              .width('100%')
              .padding(16)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(16)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .alignItems(VerticalAlign.Center)
            }

            // 截止时间与多次提醒
            Column({ space: 12 }) {
              Row({ space: 8 }) {
                Text('截止时间')
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_title'))

                if (this.getDueCountdown() !== null) {
                  Text((this.getDueCountdown() as Countdown).label)
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.getCountdownTextColor(this.getDueCountdown() as Countdown))
                    .backgroundColor(this.getCountdownBgColor(this.getDueCountdown() as Countdown))
                    .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                    .borderRadius(999)
                }

                Blank()

                Row({ space: 4 }) {
                  Text(this.dueAt !== null ? formatRelativeBusinessTime(this.dueAt) : '未设置')
                    .fontSize(13)
                    .fontColor(this.dueAt !== null
                      ? $r('app.color.brand_text')
                      : $r('app.color.text_faint'))
                  Text('›')
                    .fontSize(15)
                    .fontColor($r('app.color.text_faint'))
                }
                .padding({ left: 8, top: 2, bottom: 2 })
                .onClick(() => {
                  this.openDuePicker();
                })
              }
              .width('100%')

              Flex({ wrap: FlexWrap.Wrap }) {
                Button('选择截止时间')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.brand_text'))
                  .backgroundColor($r('app.color.brand_soft'))
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => this.openDuePicker())

                Button('15分钟后')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_muted'))
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => this.setDuePresetOffset(15))

                Button('1小时后')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_muted'))
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => this.setDuePresetOffset(60))

                Button('今天 18:00')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_muted'))
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => this.setDuePresetDay(0, 18))

                Button('明天 09:00')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_muted'))
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => this.setDuePresetDay(1, 9))

                if (this.dueAt !== null) {
                  Button('清除截止')
                    .type(ButtonType.Capsule)
                    .height(30)
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .backgroundColor($r('app.color.semantic_danger_soft'))
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      this.scheduleDirty = true;
                      this.dueAt = null;
                      this.reminderTime = null;
                      this.selectedOffsets = [];
                      this.customManualReminder = false;
                    })
                }
              }
              .width('100%')

              Divider().color($r('app.color.border_subtle'))

              if (this.dueAt !== null) {
                // 截止时间存在：支持单选或多选提前提醒点
                Column({ space: 10 }) {
                  Row({ space: 8 }) {
                    Text(this.supportsMultiReminder() ? '提醒时机（可多选，最多 5 次）' : '提醒时机')
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                    Blank()
                    if (this.selectedOffsets.length > 0) {
                      Text(`已选 ${this.selectedOffsets.length} 项`)
                        .fontSize(12)
                        .fontColor($r('app.color.brand_text'))
                    }
                  }
                  .width('100%')

                  Flex({ wrap: FlexWrap.Wrap }) {
                    ForEach(MULTI_LEAD_OPTIONS, (opt: LeadOption) => {
                      Text(opt.label)
                        .fontSize(12)
                        .fontWeight(this.selectedOffsets.includes(opt.value) ? FontWeight.Medium : FontWeight.Regular)
                        .fontColor(this.selectedOffsets.includes(opt.value)
                          ? $r('app.color.text_on_brand')
                          : $r('app.color.text_primary'))
                        .backgroundColor(this.selectedOffsets.includes(opt.value)
                          ? $r('app.color.brand_primary')
                          : $r('app.color.bg_muted'))
                        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                        .borderRadius(999)
                        .margin({ right: 8, bottom: 8 })
                        .onClick(() => {
                          this.toggleLeadOffset(opt.value);
                        })
                    }, (opt: LeadOption) => `${opt.value}`)

                    ForEach(this.getCustomExtraOffsets(), (extra: number) => {
                      Text(`${formatLead(extra)} ×`)
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_on_brand'))
                        .backgroundColor($r('app.color.semantic_violet'))
                        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                        .borderRadius(999)
                        .margin({ right: 8, bottom: 8 })
                        .onClick(() => {
                          this.toggleLeadOffset(extra);
                        })
                    }, (extra: number) => `extra-${extra}`)

                    Text('不提醒')
                      .fontSize(12)
                      .fontWeight(this.selectedOffsets.length === 0 && !this.customManualReminder
                        ? FontWeight.Medium
                        : FontWeight.Regular)
                      .fontColor(this.selectedOffsets.length === 0 && !this.customManualReminder
                        ? $r('app.color.text_on_brand')
                        : $r('app.color.text_muted'))
                      .backgroundColor(this.selectedOffsets.length === 0 && !this.customManualReminder
                        ? $r('app.color.text_muted')
                        : $r('app.color.bg_muted'))
                      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                      .borderRadius(999)
                      .margin({ right: 8, bottom: 8 })
                      .onClick(() => {
                        this.selectNoReminder();
                      })

                    Text(this.showCustomLeadInput ? '收起自定义' : '+ 自定义')
                      .fontSize(12)
                      .fontColor($r('app.color.brand_text'))
                      .backgroundColor($r('app.color.brand_soft'))
                      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                      .borderRadius(999)
                      .margin({ right: 8, bottom: 8 })
                      .onClick(() => {
                        this.showCustomLeadInput = !this.showCustomLeadInput;
                      })
                  }
                  .width('100%')

                  if (this.showCustomLeadInput) {
                    Row({ space: 8 }) {
                      TextInput({ text: this.customLeadValue, placeholder: '数值' })
                        .type(InputType.Number)
                        .width(72)
                        .height(36)
                        .fontSize(13)
                        .textAlign(TextAlign.Center)
                        .fontColor($r('app.color.text_primary'))
                        .backgroundColor($r('app.color.bg_input'))
                        .borderRadius(10)
                        .border({ width: 1, color: $r('app.color.border_subtle') })
                        .onChange((val: string) => {
                          this.customLeadValue = val;
                        })

                      ForEach(CUSTOM_UNIT_OPTIONS, (unit: CustomUnitOption) => {
                        Text(unit.label)
                          .fontSize(12)
                          .fontColor(this.customLeadUnit === unit.key
                            ? $r('app.color.text_on_brand')
                            : $r('app.color.text_primary'))
                          .backgroundColor(this.customLeadUnit === unit.key
                            ? $r('app.color.brand_primary')
                            : $r('app.color.bg_muted'))
                          .padding({ left: 10, right: 10, top: 7, bottom: 7 })
                          .borderRadius(10)
                          .onClick(() => {
                            this.customLeadUnit = unit.key;
                          })
                      }, (unit: CustomUnitOption) => unit.key)

                      Blank()

                      Button('添加')
                        .type(ButtonType.Capsule)
                        .height(34)
                        .fontSize(12)
                        .fontColor($r('app.color.text_on_brand'))
                        .backgroundColor($r('app.color.brand_primary'))
                        .onClick(() => {
                          this.addCustomLeadOffset();
                        })
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)
                  }

                  if (!this.supportsMultiReminder()) {
                    Text('当前服务端未升级至 v3.2.0，仅支持单次提前提醒')
                      .fontSize(12)
                      .fontColor($r('app.color.text_faint'))
                      .width('100%')
                  }

                  if (this.getComputedPoints().length >= 2) {
                    Column({ space: 4 }) {
                      Text(`共 ${this.getComputedPoints().length} 次提醒 · 下次：${formatRelativeBusinessTime(this.reminderTime)}`)
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.semantic_violet_text'))
                        .width('100%')

                      ForEach(this.getComputedPoints(), (point: string, index: number) => {
                        Text(`第 ${index + 1} 次：${formatRelativeBusinessTime(point)}（${formatLead(this.selectedOffsets[index])}）`)
                          .fontSize(12)
                          .fontColor($r('app.color.text_muted'))
                          .width('100%')
                      }, (point: string, index: number) => `${index}-${point}`)
                    }
                    .width('100%')
                    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                    .backgroundColor($r('app.color.semantic_violet_soft'))
                    .borderRadius(12)
                  }
                }
                .width('100%')
              }

              // 单独提醒时间（无截止时间，或手动指定绝对时间时展示）
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(this.dueAt === null ? '提醒时间' : '手动指定提醒时间')
                    .fontSize(14)
                    .fontColor($r('app.color.text_title'))
                  if (this.dueAt !== null && this.selectedOffsets.length >= 2) {
                    Text('手动指定时间将改回单次提醒')
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                  }
                }
                .alignItems(HorizontalAlign.Start)

                Blank()

                if (this.reminderTime !== null && (this.dueAt === null || this.customManualReminder)) {
                  Text('清除')
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .backgroundColor($r('app.color.semantic_danger_soft'))
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .borderRadius(999)
                    .onClick(() => {
                      this.selectNoReminder();
                    })
                }

                Row({ space: 4 }) {
                  Text(this.reminderTime !== null ? formatRelativeBusinessTime(this.reminderTime) : '未设置')
                    .fontSize(13)
                    .fontColor(this.reminderTime !== null
                      ? $r('app.color.brand_text')
                      : $r('app.color.text_faint'))
                  Text('›')
                    .fontSize(15)
                    .fontColor($r('app.color.text_faint'))
                }
                .padding({ left: 8, top: 2, bottom: 2 })
                .onClick(() => {
                  this.openManualReminderPicker();
                })
              }
              .width('100%')
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })

            // 优先级、加急、项目与标签
            Column({ space: 12 }) {
              Row() {
                Text('已完成')
                  .fontSize(14)
                  .fontColor($r('app.color.text_title'))
                Blank()
                Toggle({ type: ToggleType.Switch, isOn: this.completed })
                  .selectedColor($r('app.color.semantic_success'))
                  .onChange((isOn: boolean) => {
                    this.completed = isOn;
                  })
              }
              .width('100%')

              Row() {
                Text('加急标记')
                  .fontSize(14)
                  .fontColor($r('app.color.text_title'))
                Blank()
                Toggle({ type: ToggleType.Switch, isOn: this.urgent })
                  .selectedColor($r('app.color.semantic_danger'))
                  .onChange((isOn: boolean) => {
                    this.urgent = isOn;
                  })
              }
              .width('100%')

              Row({ space: 8 }) {
                Text('优先级')
                  .fontSize(14)
                  .fontColor($r('app.color.text_title'))
                Blank()
                ForEach([0, 1, 2, 3], (level: number) => {
                  Text(level === 0 ? '无' : (level === 1 ? '低' : (level === 2 ? '中' : '高')))
                    .fontSize(12)
                    .fontColor(this.priority === level
                      ? $r('app.color.text_on_brand')
                      : $r('app.color.text_primary'))
                    .backgroundColor(this.priority === level
                      ? $r('app.color.brand_primary')
                      : $r('app.color.bg_muted'))
                    .padding({ left: 12, right: 12, top: 5, bottom: 5 })
                    .borderRadius(999)
                    .onClick(() => {
                      this.priority = level;
                    })
                }, (level: number) => `${level}`)
              }
              .width('100%')

              TextInput({ placeholder: '项目名（可选，如 鸿蒙版）', text: this.project })
                .height(42)
                .fontSize(14)
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onChange((val: string) => {
                  this.project = val;
                })

              TextInput({ placeholder: '标签（多个用英文逗号分隔，如 评审,后端）', text: this.tagsText })
                .height(42)
                .fontSize(14)
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onChange((val: string) => {
                  this.tagsText = val;
                })
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })

            // 关联便签入口与删除
            Row({ space: 12 }) {
              Button('编辑关联便签')
                .type(ButtonType.Capsule)
                .layoutWeight(1)
                .height(42)
                .fontSize(14)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .onClick(() => {
                  const param: RouteParamId = { id: this.taskId };
                  this.navPathStack.pushPathByName('StickyDetailPage', param);
                })

              Button('移入回收站')
                .type(ButtonType.Capsule)
                .layoutWeight(1)
                .height(42)
                .fontSize(14)
                .fontColor($r('app.color.semantic_danger_text'))
                .backgroundColor($r('app.color.semantic_danger_soft'))
                .onClick(() => {
                  this.store.deleteTask(this.taskId).then(() => {
                    this.navPathStack.pop();
                  }).catch(() => {});
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14, bottom: this.store.bottomAvoidVp + 24 })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
    }
    .hideTitleBar(true)
  }
}
