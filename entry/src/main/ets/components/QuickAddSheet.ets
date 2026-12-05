import { ParsedQuickTask, parseQuickTaskInput } from '../common/nlp';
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
}

@ComponentV2
export struct QuickAddSheet {
  @Param initialText: string = '';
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

  private getEffectivePriority(): number {
    return this.priorityOverride >= 0 ? this.priorityOverride : this.getParsed().priority;
  }

  private getEffectiveUrgent(): boolean {
    return this.urgentToggle || this.getParsed().urgent;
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
    const title = parsed.title.length > 0 ? parsed.title : this.inputText.trim();
    if (title.length === 0) {
      return;
    }
    const time = this.getEffectiveTime();
    const payload: QuickAddPayload = {
      title: title,
      reminderTime: time,
      dueAt: time,
      priority: this.getEffectivePriority(),
      urgent: this.getEffectiveUrgent(),
      tags: parsed.tags,
      project: parsed.project
    };
    this.onSubmit(payload);
    this.inputText = '';
    this.overrideTime = null;
    this.isCustomTime = false;
    this.urgentToggle = false;
    this.priorityOverride = -1;
  }

  build() {
    Column({ space: 14 }) {
      Row() {
        Text('快速添加待办')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
      }
      .width('100%')
      .padding({ right: 44 })

      TextArea({
        placeholder: '输入待办，支持「明天 15:00 评审 !高 #后端 @鸿蒙版」',
        text: this.inputText
      })
        .fontSize(15)
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_faint'))
        .backgroundColor($r('app.color.bg_input'))
        .borderRadius(12)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .height(84)
        .padding(12)
        .onChange((val: string) => {
          this.inputText = val;
        })

      // 实时解析预览芯片
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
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

      // 快捷时间与属性选择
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

      Button('创建并同步待办')
        .type(ButtonType.Capsule)
        .width('100%')
        .height(46)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_on_brand'))
        .backgroundColor($r('app.color.brand_primary'))
        .enabled(this.inputText.trim().length > 0)
        .opacity(this.inputText.trim().length > 0 ? 1 : 0.5)
        .onClick(() => {
          this.handleSave();
        })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 24 })
    .backgroundColor($r('app.color.bg_surface'))
  }
}
