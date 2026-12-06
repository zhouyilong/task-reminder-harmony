import { formatLead } from '../common/due';
import { ParsedQuickTask, parseQuickTaskInput } from '../common/nlp';
import { RecurringDraft, recurringDraftNeedsRepeatOptions } from '../common/recurrence';
import {
  addDays,
  addMinutes,
  formatDateTime,
  formatRelativeBusinessTime,
  now,
  parseBusinessDateTime
} from '../common/time';

export interface QuickAddPayload {
  title: string;
  reminderTime: string | null;
  dueAt: string | null;
  priority: number;
  urgent: boolean;
  tags: string[];
  project: string;
  reminderOffsets?: number[] | null;
  recurringDraft?: RecurringDraft | null;
}

@ComponentV2
export struct QuickAddSheet {
  @Param initialText: string = '';
  @Param supportsReminderOffsets: boolean = true;
  @Param supportsRepeatOptions: boolean = true;
  @Event onSubmit: (payload: QuickAddPayload) => void = () => {};

  @Local inputText: string = '';
  @Local overrideTime: string | null = null;
  @Local isCustomTime: boolean = false;
  @Local urgentToggle: boolean = false;
  @Local priorityOverride: number = -1;

  aboutToAppear(): void {
    this.inputText = this.initialText;
  }

  private getParsed(): ParsedQuickTask {
    return parseQuickTaskInput(this.inputText);
  }

  private getEffectiveTime(): string | null {
    return this.overrideTime !== null ? this.overrideTime : this.getParsed().reminderTime;
  }

  private getEffectiveDueAt(parsed: ParsedQuickTask): string | null {
    if (this.overrideTime !== null) {
      return this.overrideTime;
    }
    return parsed.dueAt ?? parsed.reminderTime;
  }

  private getEffectiveOffsets(parsed: ParsedQuickTask): number[] | null {
    if (this.overrideTime !== null) {
      return null;
    }
    return parsed.reminderOffsets !== null && parsed.reminderOffsets.length >= 2 ? parsed.reminderOffsets : null;
  }

  private getEffectivePriority(): number {
    return this.priorityOverride >= 0 ? this.priorityOverride : this.getParsed().priority;
  }

  private getEffectiveUrgent(): boolean {
    return this.urgentToggle || this.getParsed().urgent;
  }

  private isRecurringBlocked(parsed: ParsedQuickTask): boolean {
    return parsed.recurringDraft !== null &&
      recurringDraftNeedsRepeatOptions(parsed.recurringDraft) &&
      !this.supportsRepeatOptions;
  }

  private formatOffsetsPreview(offsets: number[]): string {
    return offsets.map((minutes: number): string => formatLead(minutes)).join('、');
  }

  private setPresetMinutes(minutes: number): void {
    const target = addMinutes(now(), minutes);
    target.setSeconds(0, 0);
    this.overrideTime = formatDateTime(target);
    this.isCustomTime = false;
  }

  private setPresetDayHour(dayOffset: number, hour: number): void {
    const target = addDays(now(), dayOffset);
    target.setHours(hour, 0, 0, 0);
    this.overrideTime = formatDateTime(target);
    this.isCustomTime = false;
  }

  private openCustomTimePicker(): void {
    const effective = this.getEffectiveTime();
    const parsedEffective = effective !== null ? parseBusinessDateTime(effective) : null;
    const initialDate = parsedEffective !== null ? parsedEffective : now();
    const options: DatePickerDialogOptions = {
      start: new Date(2020, 0, 1),
      end: new Date(2099, 11, 31),
      selected: initialDate,
      showTime: true,
      useMilitaryTime: true,
      onDateAccept: (value: Date) => {
        const picked = new Date(value.getTime());
        picked.setSeconds(0, 0);
        this.overrideTime = formatDateTime(picked);
        this.isCustomTime = true;
      }
    };
    this.getUIContext().showDatePickerDialog(options);
  }

  private handleSave(): void {
    const parsed = this.getParsed();
    if (this.isRecurringBlocked(parsed)) {
      return;
    }
    if (parsed.recurringDraft !== null) {
      const draft: RecurringDraft = parsed.recurringDraft;
      if (draft.description.trim().length === 0) {
        draft.description = this.inputText.trim();
      }
      const payload: QuickAddPayload = {
        title: draft.description,
        reminderTime: null,
        dueAt: null,
        priority: 0,
        urgent: false,
        tags: parsed.tags,
        project: parsed.project,
        recurringDraft: draft
      };
      this.onSubmit(payload);
      this.resetForm();
      return;
    }
    const title = parsed.title.length > 0 ? parsed.title : this.inputText.trim();
    if (title.length === 0) {
      return;
    }
    const reminderTime = this.getEffectiveTime();
    const dueAt = this.getEffectiveDueAt(parsed);
    const offsets = this.getEffectiveOffsets(parsed);
    const payload: QuickAddPayload = {
      title: title,
      reminderTime: reminderTime,
      dueAt: dueAt,
      priority: this.getEffectivePriority(),
      urgent: this.getEffectiveUrgent(),
      tags: parsed.tags,
      project: parsed.project,
      reminderOffsets: offsets
    };
    this.onSubmit(payload);
    this.resetForm();
  }

  private resetForm(): void {
    this.inputText = '';
    this.overrideTime = null;
    this.isCustomTime = false;
    this.urgentToggle = false;
    this.priorityOverride = -1;
  }

  build() {
    Column({ space: 14 }) {
      Row() {
        Text(this.getParsed().recurringDraft !== null ? '快速添加循环提醒' : '快速添加待办')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
      }
      .width('100%')
      .padding({ right: 44 })

      TextArea({
        placeholder: '支持「明天15点开会 提前1小时和10分钟提醒」「农历八月十五 妈妈生日 提前3天」「隔周三 交周报」',
        text: this.inputText
      })
        .fontSize(15)
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_faint'))
        .backgroundColor($r('app.color.bg_input'))
        .borderRadius(12)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .height(88)
        .padding(12)
        .onChange((val: string) => {
          this.inputText = val;
        })

      // 实时解析预览芯片
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
        if (this.getParsed().recurringDraft !== null) {
          Text(`循环：${this.getParsed().recurringRuleSummary}`)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.semantic_success_text'))
            .backgroundColor($r('app.color.semantic_success_soft'))
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .borderRadius(999)
            .margin({ right: 6, bottom: 6 })
        } else {
          if (this.getEffectiveDueAt(this.getParsed()) !== null &&
            this.getEffectiveDueAt(this.getParsed()) !== this.getEffectiveTime()) {
            Text(`截止：${formatRelativeBusinessTime(this.getEffectiveDueAt(this.getParsed()))}`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_text'))
              .backgroundColor($r('app.color.brand_soft'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(999)
              .margin({ right: 6, bottom: 6 })
          }

          if (this.getEffectiveTime() !== null) {
            Text(`提醒：${formatRelativeBusinessTime(this.getEffectiveTime())}`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_text'))
              .backgroundColor($r('app.color.brand_soft'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(999)
              .margin({ right: 6, bottom: 6 })
              .onClick(() => {
                this.openCustomTimePicker();
              })
          }

          if (this.getEffectiveOffsets(this.getParsed()) !== null) {
            Text(`多次：${this.formatOffsetsPreview(this.getEffectiveOffsets(this.getParsed()) as number[])}`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.semantic_violet_text'))
              .backgroundColor($r('app.color.semantic_violet_soft'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(999)
              .margin({ right: 6, bottom: 6 })
          }

          if (this.getEffectiveUrgent()) {
            Text('加急')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.semantic_danger_text'))
              .backgroundColor($r('app.color.semantic_danger_soft'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(999)
              .margin({ right: 6, bottom: 6 })
          }

          if (this.getEffectivePriority() > 0) {
            Text(this.getEffectivePriority() === 3 ? '高优先' : (this.getEffectivePriority() === 2 ? '中优先' : '低优先'))
              .fontSize(12)
              .fontColor($r('app.color.semantic_warning_text'))
              .backgroundColor($r('app.color.semantic_warning_soft'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(999)
              .margin({ right: 6, bottom: 6 })
          }

          if (this.getParsed().project.length > 0) {
            Text(`@${this.getParsed().project}`)
              .fontSize(12)
              .fontColor($r('app.color.brand_text'))
              .backgroundColor($r('app.color.brand_soft'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(999)
              .margin({ right: 6, bottom: 6 })
          }
        }

        ForEach(this.getParsed().tags, (tag: string) => {
          Text(`#${tag}`)
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .backgroundColor($r('app.color.bg_muted'))
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .borderRadius(999)
            .margin({ right: 6, bottom: 6 })
        }, (tag: string) => tag)
      }
      .width('100%')

      if (this.isRecurringBlocked(this.getParsed())) {
        Text('当前服务端版本不支持扩展循环规则或提前提醒，请先将服务端升级到 v3.2.0')
          .fontSize(12)
          .fontColor($r('app.color.semantic_warning_text'))
          .backgroundColor($r('app.color.semantic_warning_soft'))
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(10)
          .width('100%')
      } else if (this.getEffectiveOffsets(this.getParsed()) !== null && !this.supportsReminderOffsets) {
        Text('当前服务端未升级到 v3.2.0，多提醒点将自动降级为单次提醒')
          .fontSize(12)
          .fontColor($r('app.color.semantic_warning_text'))
          .backgroundColor($r('app.color.semantic_warning_soft'))
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(10)
          .width('100%')
      }

      // 快捷时间与属性选择（仅待办模式展示）
      if (this.getParsed().recurringDraft === null) {
        Scroll() {
          Row({ space: 8 }) {
            Button(this.isCustomTime ? '自定义时间 ✓' : '自定义时间')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(12)
              .fontColor(this.isCustomTime
                ? $r('app.color.brand_text')
                : $r('app.color.text_primary'))
              .backgroundColor(this.isCustomTime
                ? $r('app.color.brand_soft')
                : $r('app.color.bg_muted'))
              .onClick(() => {
                this.openCustomTimePicker();
              })

            Button('30分钟后')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(12)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .onClick(() => {
                this.setPresetMinutes(30);
              })

            Button('今天 18:00')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(12)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .onClick(() => {
                this.setPresetDayHour(0, 18);
              })

            Button('明天 09:00')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(12)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .onClick(() => {
                this.setPresetDayHour(1, 9);
              })

            Button(this.getEffectiveUrgent() ? '已加急' : '标为加急')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(12)
              .fontColor(this.getEffectiveUrgent()
                ? $r('app.color.semantic_danger_text')
                : $r('app.color.text_primary'))
              .backgroundColor(this.getEffectiveUrgent()
                ? $r('app.color.semantic_danger_soft')
                : $r('app.color.bg_muted'))
              .onClick(() => {
                this.urgentToggle = !this.urgentToggle;
              })

            Button(this.getEffectivePriority() === 3 ? '高优先 ✓' : '高优先')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(12)
              .fontColor(this.getEffectivePriority() === 3
                ? $r('app.color.semantic_warning_text')
                : $r('app.color.text_primary'))
              .backgroundColor(this.getEffectivePriority() === 3
                ? $r('app.color.semantic_warning_soft')
                : $r('app.color.bg_muted'))
              .onClick(() => {
                this.priorityOverride = this.getEffectivePriority() === 3 ? 0 : 3;
              })

            if (this.overrideTime !== null) {
              Button('清除时间')
                .type(ButtonType.Capsule)
                .height(30)
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .backgroundColor($r('app.color.bg_muted'))
                .onClick(() => {
                  this.overrideTime = null;
                  this.isCustomTime = false;
                })
            }
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
      }

      Button(this.getParsed().recurringDraft !== null ? '创建并同步循环提醒' : '创建并同步待办')
        .type(ButtonType.Capsule)
        .width('100%')
        .height(46)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_on_brand'))
        .backgroundColor($r('app.color.brand_primary'))
        .enabled(this.inputText.trim().length > 0 && !this.isRecurringBlocked(this.getParsed()))
        .opacity(this.inputText.trim().length > 0 && !this.isRecurringBlocked(this.getParsed()) ? 1 : 0.5)
        .onClick(() => {
          this.handleSave();
        })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 24 })
    .backgroundColor($r('app.color.bg_surface'))
  }
}
