import { coveredHolidayYears, isChinaWorkday } from '../../common/holidays';
import { nextOffworkTrigger, ReviewPrefs } from '../../common/review';
import { formatDateTime, formatRelativeBusinessTime, now } from '../../common/time';
import { AppStore } from '../../stores/AppStore';

const OFFWORK_PRESETS: string[] = ['17:30', '18:00', '18:30', '19:00', '21:00'];

@ComponentV2
export struct ReviewSettingsView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();

  private getCurrentPrefs(): ReviewPrefs {
    return this.store.reviewPrefs;
  }

  private async updatePrefs(next: ReviewPrefs): Promise<void> {
    try {
      await this.store.saveReviewPrefs(next);
    } catch (error) {
      this.store.showToast((error as Error).message.length > 0 ? (error as Error).message : '保存失败');
    }
  }

  private setOnFirstOpen(enabled: boolean): void {
    const p = this.getCurrentPrefs();
    this.updatePrefs({
      onFirstOpen: enabled,
      weekly: p.weekly,
      offworkTime: p.offworkTime,
      workdaysOnly: p.workdaysOnly
    }).catch(() => {});
  }

  private setWeekly(enabled: boolean): void {
    const p = this.getCurrentPrefs();
    this.updatePrefs({
      onFirstOpen: p.onFirstOpen,
      weekly: enabled,
      offworkTime: p.offworkTime,
      workdaysOnly: p.workdaysOnly
    }).catch(() => {});
  }

  private setOffworkEnabled(enabled: boolean): void {
    const p = this.getCurrentPrefs();
    this.updatePrefs({
      onFirstOpen: p.onFirstOpen,
      weekly: p.weekly,
      offworkTime: enabled ? (p.offworkTime.length > 0 ? p.offworkTime : '18:00') : '',
      workdaysOnly: p.workdaysOnly
    }).catch(() => {});
  }

  private setOffworkClock(clock: string): void {
    const p = this.getCurrentPrefs();
    this.updatePrefs({
      onFirstOpen: p.onFirstOpen,
      weekly: p.weekly,
      offworkTime: clock,
      workdaysOnly: p.workdaysOnly
    }).catch(() => {});
  }

  private setWorkdaysOnly(enabled: boolean): void {
    const p = this.getCurrentPrefs();
    this.updatePrefs({
      onFirstOpen: p.onFirstOpen,
      weekly: p.weekly,
      offworkTime: p.offworkTime,
      workdaysOnly: enabled
    }).catch(() => {});
  }

  private pickCustomOffworkTime(): void {
    const p = this.getCurrentPrefs();
    const initial = new Date();
    if (p.offworkTime.length === 5) {
      const hour = Number(p.offworkTime.slice(0, 2));
      const minute = Number(p.offworkTime.slice(3, 5));
      if (!Number.isNaN(hour) && !Number.isNaN(minute)) {
        initial.setHours(hour, minute, 0, 0);
      }
    } else {
      initial.setHours(18, 0, 0, 0);
    }
    this.getUIContext().showTimePickerDialog({
      selected: initial,
      useMilitaryTime: true,
      onAccept: (result: TimePickerResult) => {
        const hh = `${result.hour}`.padStart(2, '0');
        const mm = `${result.minute}`.padStart(2, '0');
        this.setOffworkClock(`${hh}:${mm}`);
      }
    });
  }

  private getHolidayCoverageText(): string {
    const years = coveredHolidayYears();
    if (years.length === 0) {
      return '按周一至周五计算工作日';
    }
    const rangeText = years.length === 1
      ? `${years[0]} 年`
      : `${years[0]}–${years[years.length - 1]} 年`;
    const todayText = isChinaWorkday(now()) ? '今天是法定工作日' : '今天是休息日 / 法定节假日';
    return `已内置 ${rangeText}中国法定节假日与调休安排 · ${todayText}`;
  }

  private getNextOffworkPreview(): string {
    const p = this.getCurrentPrefs();
    if (p.offworkTime.length === 0) {
      return '未开启下班回顾提醒';
    }
    const next = nextOffworkTrigger(p, now(), isChinaWorkday);
    if (next === null) {
      return '近期暂无待触发的下班提醒';
    }
    return `下次预计提醒：${formatRelativeBusinessTime(formatDateTime(next))}`;
  }

  build() {
    NavDestination() {
      Column() {
        Row() {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .padding({ right: 12, top: 6, bottom: 6 })
            .onClick(() => {
              this.navPathStack.pop();
            })

          Text('回顾提醒设置')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)

          Text('    ')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        Scroll() {
          Column({ space: 14 }) {
            // 自动弹出回顾开关
            Column() {
              Text('打开应用时自动回顾')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
                .padding({ left: 16, right: 16, top: 14, bottom: 4 })

              Row() {
                Column({ space: 2 }) {
                  Text('每天首次打开弹出昨日回顾')
                    .fontSize(15)
                    .fontColor($r('app.color.text_title'))
                  Text('前一天看过下班回顾时，次日早上不再重复弹出')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Toggle({ type: ToggleType.Switch, isOn: this.store.reviewPrefs.onFirstOpen })
                  .selectedColor($r('app.color.brand_primary'))
                  .onChange((isOn: boolean) => {
                    this.setOnFirstOpen(isOn);
                  })
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 12, bottom: 12 })

              Divider().color($r('app.color.border_subtle')).margin({ left: 16, right: 16 })

              Row() {
                Column({ space: 2 }) {
                  Text('每周首次打开弹出上周回顾')
                    .fontSize(15)
                    .fontColor($r('app.color.text_title'))
                  Text('汇总按天完成柱状图、高频标签与本周计划')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Toggle({ type: ToggleType.Switch, isOn: this.store.reviewPrefs.weekly })
                  .selectedColor($r('app.color.brand_primary'))
                  .onChange((isOn: boolean) => {
                    this.setWeekly(isOn);
                  })
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 12, bottom: 14 })
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })

            // 下班时间今日回顾
            Column() {
              Text('下班时间提醒（今日回顾）')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
                .padding({ left: 16, right: 16, top: 14, bottom: 4 })

              Row() {
                Column({ space: 2 }) {
                  Text('定时提醒查看今日回顾')
                    .fontSize(15)
                    .fontColor($r('app.color.text_title'))
                  Text('前台到点自动弹出；后台将通过系统通知提醒（遵守勿扰时段）')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Toggle({ type: ToggleType.Switch, isOn: this.store.reviewPrefs.offworkTime.length > 0 })
                  .selectedColor($r('app.color.brand_primary'))
                  .onChange((isOn: boolean) => {
                    this.setOffworkEnabled(isOn);
                  })
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 12, bottom: 12 })

              if (this.store.reviewPrefs.offworkTime.length > 0) {
                Divider().color($r('app.color.border_subtle')).margin({ left: 16, right: 16 })

                Column({ space: 10 }) {
                  Row() {
                    Text('下班提醒时间')
                      .fontSize(15)
                      .fontColor($r('app.color.text_title'))
                    Blank()
                    Row({ space: 4 }) {
                      Text(this.store.reviewPrefs.offworkTime)
                        .fontSize(15)
                        .fontWeight(FontWeight.Bold)
                        .fontColor($r('app.color.brand_text'))
                      Text('›')
                        .fontSize(16)
                        .fontColor($r('app.color.text_faint'))
                    }
                  }
                  .width('100%')
                  .onClick(() => {
                    this.pickCustomOffworkTime();
                  })

                  Flex({ wrap: FlexWrap.Wrap }) {
                    ForEach(OFFWORK_PRESETS, (clock: string) => {
                      Text(clock)
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.store.reviewPrefs.offworkTime === clock
                          ? $r('app.color.text_on_brand')
                          : $r('app.color.text_primary'))
                        .backgroundColor(this.store.reviewPrefs.offworkTime === clock
                          ? $r('app.color.brand_primary')
                          : $r('app.color.bg_muted'))
                        .padding({ left: 12, right: 12, top: 5, bottom: 5 })
                        .borderRadius(999)
                        .margin({ right: 8, bottom: 6 })
                        .onClick(() => {
                          this.setOffworkClock(clock);
                        })
                    }, (clock: string) => clock)
                  }
                  .width('100%')
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 12, bottom: 12 })

                Divider().color($r('app.color.border_subtle')).margin({ left: 16, right: 16 })

                Row() {
                  Column({ space: 2 }) {
                    Text('仅在法定工作日提醒')
                      .fontSize(15)
                      .fontColor($r('app.color.text_title'))
                    Text('按中国法定节假日与调休上班日判断，节假日免打扰')
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Toggle({ type: ToggleType.Switch, isOn: this.store.reviewPrefs.workdaysOnly })
                    .selectedColor($r('app.color.brand_primary'))
                    .onChange((isOn: boolean) => {
                      this.setWorkdaysOnly(isOn);
                    })
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 12, bottom: 12 })

                Column({ space: 4 }) {
                  Text(this.getNextOffworkPreview())
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.brand_text'))
                  Text(this.getHolidayCoverageText())
                    .fontSize(11)
                    .fontColor($r('app.color.text_muted'))
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .margin({ left: 16, right: 16, bottom: 14 })
                .backgroundColor($r('app.color.bg_muted'))
                .borderRadius(12)
              }
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })

            // 手动立即查看回顾
            Row({ space: 10 }) {
              Button('查看今日回顾')
                .type(ButtonType.Capsule)
                .height(42)
                .layoutWeight(1)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .onClick(() => {
                  this.store.openManualReview('day');
                })

              Button('查看上周回顾')
                .type(ButtonType.Capsule)
                .height(42)
                .layoutWeight(1)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_surface'))
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onClick(() => {
                  this.store.openManualReview('week');
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14, bottom: this.store.bottomAvoidVp + 24 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
    }
    .hideTitleBar(true)
  }
}
