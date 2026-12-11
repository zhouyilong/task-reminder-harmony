import { coveredHolidayYears } from '../../../common/holidays';
import { formatDate, now, parseBusinessDateTime } from '../../../common/time';
import {
  addDayOffset,
  addWorkdays,
  diffDays,
  flagWindowFor,
  parseDay,
  RangeSummary,
  summarizeRange,
  weekdayName,
  workdayFlagsForRange
} from '../../../common/workbenchApps/workdayCalc';
import { AppStore } from '../../../stores/AppStore';

const APP_KEY = 'workday-calc';

@ComponentV2
export struct WorkdayCalcAppView {
  @Local store: AppStore = AppStore.obtain();
  @Local mode: string = 'range';
  @Local fromDay: string = '';
  @Local toDay: string = '';
  @Local includeStart: boolean = true;
  @Local baseDay: string = '';
  @Local offsetText: string = '10';
  @Local summary: RangeSummary | null = null;
  @Local targetDay: string = '';
  @Local errorText: string = '';

  aboutToAppear(): void {
    const today = formatDate(now());
    const savedMode = this.store.getWorkbenchAppState(APP_KEY, 'mode', 'range');
    this.mode = savedMode === 'add' ? 'add' : 'range';
    this.fromDay = today;
    this.toDay = addDayOffset(today, 29);
    this.baseDay = today;
    this.recompute();
  }

  private getYearsHint(): string {
    const years = coveredHolidayYears();
    if (years.length === 0) {
      return '';
    }
    if (years.length === 1) {
      return `，已有 ${years[0]} 年`;
    }
    return `，已有 ${years[0]}–${years[years.length - 1]} 年`;
  }

  private recompute(): void {
    this.errorText = '';
    try {
      if (this.mode === 'range') {
        if (parseDay(this.fromDay) === null || parseDay(this.toDay) === null) {
          this.summary = null;
          return;
        }
        const start = this.fromDay < this.toDay ? this.fromDay : this.toDay;
        const span = Math.abs(diffDays(this.fromDay, this.toDay)) + 1;
        if (span > 3650) {
          this.summary = null;
          this.errorText = '区间最多 10 年';
          return;
        }
        const flags = workdayFlagsForRange(start, span);
        this.summary = summarizeRange(this.fromDay, this.toDay, flags, start, this.includeStart);
      } else {
        const trimmed = this.offsetText.trim();
        if (trimmed === '' || trimmed === '-') {
          this.targetDay = '';
          return;
        }
        if (!/^-?\d+$/.test(trimmed)) {
          this.targetDay = '';
          this.errorText = '请输入整数工作日数量';
          return;
        }
        const n = Number(trimmed);
        if (parseDay(this.baseDay) === null) {
          this.targetDay = '';
          return;
        }
        if (Math.abs(n) > 1000) {
          this.targetDay = '';
          this.errorText = '最多加减 1000 个工作日';
          return;
        }
        const window = flagWindowFor(this.baseDay, n);
        const flags = workdayFlagsForRange(window.start, window.days);
        this.targetDay = addWorkdays(this.baseDay, n, flags, window.start) ?? '';
      }
    } catch (error) {
      this.summary = null;
      this.targetDay = '';
      this.errorText = (error as Error).message || '计算失败';
    }
  }

  private openDatePicker(currentYmd: string, onPicked: (ymd: string) => void): void {
    const parsed = parseBusinessDateTime(`${currentYmd}T00:00:00`);
    const options: DatePickerDialogOptions = {
      start: new Date(2000, 0, 1),
      end: new Date(2099, 11, 31),
      selected: parsed !== null ? parsed : now(),
      showTime: false,
      onDateAccept: (value: Date) => {
        onPicked(formatDate(value));
      }
    };
    this.getUIContext().showDatePickerDialog(options);
  }

  private setMode(next: string): void {
    this.mode = next;
    this.store.setWorkbenchAppState(APP_KEY, 'mode', next);
    this.recompute();
  }

  private stepOffset(delta: number): void {
    const current = /^-?\d+$/.test(this.offsetText.trim()) ? Number(this.offsetText.trim()) : 0;
    const next = Math.max(-1000, Math.min(1000, current + delta));
    this.offsetText = `${next}`;
    this.recompute();
  }

  private getParsedOffset(): number {
    return /^-?\d+$/.test(this.offsetText.trim()) ? Number(this.offsetText.trim()) : 0;
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        // 模式分段切换
        Row({ space: 4 }) {
          Text('两个日期之间')
            .fontSize(13)
            .fontWeight(this.mode === 'range' ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(this.mode === 'range' ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
            .backgroundColor(this.mode === 'range' ? $r('app.color.brand_primary') : Color.Transparent)
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
            .padding({ top: 8, bottom: 8 })
            .borderRadius(999)
            .onClick(() => {
              this.setMode('range');
            })

          Text('加减工作日')
            .fontSize(13)
            .fontWeight(this.mode === 'add' ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(this.mode === 'add' ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
            .backgroundColor(this.mode === 'add' ? $r('app.color.brand_primary') : Color.Transparent)
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
            .padding({ top: 8, bottom: 8 })
            .borderRadius(999)
            .onClick(() => {
              this.setMode('add');
            })
        }
        .width('100%')
        .padding(3)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(999)
        .border({ width: 1, color: $r('app.color.border_subtle') })

        if (this.mode === 'range') {
          Column({ space: 12 }) {
            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text('开始日期')
                  .fontSize(13)
                  .fontColor($r('app.color.text_muted'))
                Text(weekdayName(this.fromDay))
                  .fontSize(11)
                  .fontColor($r('app.color.text_faint'))
              }
              .alignItems(HorizontalAlign.Start)

              Blank()

              Row({ space: 6 }) {
                Text(this.fromDay)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.brand_text'))
                Text('›')
                  .fontSize(16)
                  .fontColor($r('app.color.text_faint'))
              }
              .padding({ left: 12, right: 10, top: 7, bottom: 7 })
              .backgroundColor($r('app.color.brand_soft'))
              .borderRadius(10)
              .onClick(() => {
                this.openDatePicker(this.fromDay, (picked: string) => {
                  this.fromDay = picked;
                  this.recompute();
                });
              })
            }
            .width('100%')

            Divider().color($r('app.color.border_subtle'))

            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text('结束日期')
                  .fontSize(13)
                  .fontColor($r('app.color.text_muted'))
                Text(weekdayName(this.toDay))
                  .fontSize(11)
                  .fontColor($r('app.color.text_faint'))
              }
              .alignItems(HorizontalAlign.Start)

              Blank()

              Row({ space: 6 }) {
                Text(this.toDay)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.brand_text'))
                Text('›')
                  .fontSize(16)
                  .fontColor($r('app.color.text_faint'))
              }
              .padding({ left: 12, right: 10, top: 7, bottom: 7 })
              .backgroundColor($r('app.color.brand_soft'))
              .borderRadius(10)
              .onClick(() => {
                this.openDatePicker(this.toDay, (picked: string) => {
                  this.toDay = picked;
                  this.recompute();
                });
              })
            }
            .width('100%')

            Divider().color($r('app.color.border_subtle'))

            Row() {
              Text('包含开始那天')
                .fontSize(14)
                .fontColor($r('app.color.text_title'))
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.includeStart })
                .selectedColor($r('app.color.brand_primary'))
                .onChange((isOn: boolean) => {
                  this.includeStart = isOn;
                  this.recompute();
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(16)
          .border({ width: 1, color: $r('app.color.border_subtle') })

          if (this.summary !== null) {
            Row({ space: 10 }) {
              Column({ space: 4 }) {
                Text('自然日')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                Text(`${this.summary.natural} 天`)
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_title'))
              }
              .layoutWeight(1)
              .padding(14)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(14)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .alignItems(HorizontalAlign.Start)

              Column({ space: 4 }) {
                Text('工作日')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                Text(`${this.summary.workdays} 天`)
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.brand_primary'))
                if (this.summary.makeupWork > 0) {
                  Text(`含调休 ${this.summary.makeupWork} 天`)
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                }
              }
              .layoutWeight(1)
              .padding(14)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(14)
              .border({ width: 1, color: $r('app.color.brand_border') })
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')

            Column({ space: 4 }) {
              Row() {
                Text('休息日')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                Blank()
                Text(`周末 ${this.summary.weekendRest} 天 · 法定节假日 ${this.summary.holidayRest} 天`)
                  .fontSize(12)
                  .fontColor($r('app.color.text_faint'))
              }
              .width('100%')

              Text(`${this.summary.rest} 天`)
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(14)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .alignItems(HorizontalAlign.Start)
          }
        } else {
          Column({ space: 12 }) {
            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text('起始日期')
                  .fontSize(13)
                  .fontColor($r('app.color.text_muted'))
                Text(weekdayName(this.baseDay))
                  .fontSize(11)
                  .fontColor($r('app.color.text_faint'))
              }
              .alignItems(HorizontalAlign.Start)

              Blank()

              Row({ space: 6 }) {
                Text(this.baseDay)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.brand_text'))
                Text('›')
                  .fontSize(16)
                  .fontColor($r('app.color.text_faint'))
              }
              .padding({ left: 12, right: 10, top: 7, bottom: 7 })
              .backgroundColor($r('app.color.brand_soft'))
              .borderRadius(10)
              .onClick(() => {
                this.openDatePicker(this.baseDay, (picked: string) => {
                  this.baseDay = picked;
                  this.recompute();
                });
              })
            }
            .width('100%')

            Divider().color($r('app.color.border_subtle'))

            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text('加减工作日')
                  .fontSize(14)
                  .fontColor($r('app.color.text_title'))
                Text('负数为往前推算')
                  .fontSize(11)
                  .fontColor($r('app.color.text_faint'))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Button('-1')
                .type(ButtonType.Normal)
                .height(34)
                .fontSize(13)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_muted'))
                .borderRadius(10)
                .padding({ left: 10, right: 10 })
                .onClick(() => {
                  this.stepOffset(-1);
                })

              TextInput({ text: this.offsetText, placeholder: '10' })
                .width(78)
                .height(36)
                .fontSize(14)
                .textAlign(TextAlign.Center)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onChange((val: string) => {
                  this.offsetText = val;
                  this.recompute();
                })

              Button('+1')
                .type(ButtonType.Normal)
                .height(34)
                .fontSize(13)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_muted'))
                .borderRadius(10)
                .padding({ left: 10, right: 10 })
                .onClick(() => {
                  this.stepOffset(1);
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(16)
          .border({ width: 1, color: $r('app.color.border_subtle') })

          if (this.targetDay.length > 0) {
            Column({ space: 6 }) {
              Text(this.getParsedOffset() >= 0
                ? `${this.getParsedOffset()} 个工作日后（不算当天）`
                : `${-this.getParsedOffset()} 个工作日前（不算当天）`)
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
              Text(`${this.targetDay} ${weekdayName(this.targetDay)}`)
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.brand_primary'))
              Text(`相隔 ${Math.abs(diffDays(this.baseDay, this.targetDay))} 个自然日`)
                .fontSize(12)
                .fontColor($r('app.color.text_faint'))
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.brand_border') })
            .alignItems(HorizontalAlign.Start)
          }
        }

        Text(this.errorText.length > 0
          ? this.errorText
          : `使用内置的法定节假日与调休数据（与“仅法定工作日”循环提醒同一份）${this.getYearsHint()}；没有数据的年份按周一至周五计算。`)
          .fontSize(12)
          .lineHeight(18)
          .fontColor(this.errorText.length > 0 ? $r('app.color.semantic_danger_text') : $r('app.color.text_faint'))
          .width('100%')
          .padding({ left: 4, right: 4 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 28 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.TopStart)
    .scrollBar(BarState.Off)
  }
}
