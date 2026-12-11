import { pasteboard } from '@kit.BasicServicesKit';
import {
  formatLocal,
  formatUtc,
  formatZone,
  parseDateTime,
  ParsedDate,
  ParsedTimestamp,
  parseTimestamp,
  relativeLabel
} from '../../../common/workbenchApps/timestamp';
import { AppStore } from '../../../stores/AppStore';

@ComponentV2
export struct TimestampAppView {
  @Local store: AppStore = AppStore.obtain();
  @Local nowMs: number = Date.now();
  @Local paused: boolean = false;
  @Local stampText: string = `${Math.floor(Date.now() / 1000)}`;
  @Local dateText: string = formatLocal(Date.now(), false);
  private timerId: number = -1;

  aboutToAppear(): void {
    this.startTimer();
  }

  aboutToDisappear(): void {
    this.stopTimer();
  }

  private startTimer(): void {
    this.stopTimer();
    this.timerId = setInterval(() => {
      if (!this.paused) {
        this.nowMs = Date.now();
      }
    }, 1000);
  }

  private stopTimer(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private copyValue(value: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.store.showToast(`已复制：${value}`);
      }).catch(() => {
        this.store.showToast('复制失败');
      });
    } catch {
      this.store.showToast('复制失败');
    }
  }

  private getStampResult(): ParsedTimestamp {
    return parseTimestamp(this.stampText);
  }

  private getDateResult(): ParsedDate {
    return parseDateTime(this.dateText);
  }

  @Builder
  private buildKvRow(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(12)
        .fontColor($r('app.color.text_muted'))
        .width(64)
      Text(value)
        .fontSize(13)
        .fontColor($r('app.color.text_title'))
        .layoutWeight(1)
        .copyOption(CopyOptions.LocalDevice)
    }
    .width('100%')
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        // 当前时间戳卡片
        Column({ space: 10 }) {
          Row({ space: 12 }) {
            Column({ space: 2 }) {
              Text('当前时间戳（秒）')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
              Text(`${Math.floor(this.nowMs / 1000)}`)
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.brand_primary'))
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            Column({ space: 2 }) {
              Text('毫秒')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
              Text(`${this.nowMs}`)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
            }
            .alignItems(HorizontalAlign.End)
          }
          .width('100%')

          Row({ space: 8 }) {
            Button(this.paused ? '继续刷新' : '暂停刷新')
              .type(ButtonType.Capsule)
              .height(32)
              .fontSize(12)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .onClick(() => {
                this.paused = !this.paused;
              })

            Button('复制秒')
              .type(ButtonType.Capsule)
              .height(32)
              .fontSize(12)
              .fontColor($r('app.color.brand_text'))
              .backgroundColor($r('app.color.brand_soft'))
              .onClick(() => {
                this.copyValue(`${Math.floor(this.nowMs / 1000)}`);
              })

            Button('复制毫秒')
              .type(ButtonType.Capsule)
              .height(32)
              .fontSize(12)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .onClick(() => {
                this.copyValue(`${this.nowMs}`);
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(16)
        .border({ width: 1, color: $r('app.color.border_subtle') })

        // 时间戳 -> 时间
        Column({ space: 10 }) {
          Text('时间戳 → 时间')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .width('100%')

          TextInput({ text: this.stampText, placeholder: '如 1796864400 或 1796864400000' })
            .height(42)
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.bg_input'))
            .borderRadius(10)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .onChange((val: string) => {
              this.stampText = val;
            })

          if (this.getStampResult().ok && this.getStampResult().ms !== undefined) {
            this.buildKvRow('识别为', this.getStampResult().unit === 's' ? '秒' : '毫秒');
            this.buildKvRow('本地时间', formatLocal(this.getStampResult().ms as number));
            this.buildKvRow('UTC', formatUtc(this.getStampResult().ms as number));
            this.buildKvRow('距今', relativeLabel(this.getStampResult().ms as number, this.nowMs));

            Row({ space: 8 }) {
              Button('复制本地时间')
                .type(ButtonType.Capsule)
                .height(32)
                .fontSize(12)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .onClick(() => {
                  const res = this.getStampResult();
                  if (res.ok && res.ms !== undefined) {
                    this.copyValue(formatLocal(res.ms, false));
                  }
                })

              Button('复制 UTC')
                .type(ButtonType.Capsule)
                .height(32)
                .fontSize(12)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_muted'))
                .onClick(() => {
                  const res = this.getStampResult();
                  if (res.ok && res.ms !== undefined) {
                    this.copyValue(formatUtc(res.ms));
                  }
                })
            }
            .width('100%')
          } else if (this.stampText.trim().length > 0) {
            Text(this.getStampResult().error ?? '时间戳格式错误')
              .fontSize(12)
              .fontColor($r('app.color.semantic_danger_text'))
              .width('100%')
          }
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(16)
        .border({ width: 1, color: $r('app.color.border_subtle') })

        // 时间 -> 时间戳
        Column({ space: 10 }) {
          Text('时间 → 时间戳')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .width('100%')

          TextInput({ text: this.dateText, placeholder: '如 2026-12-11 17:30:00' })
            .height(42)
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.bg_input'))
            .borderRadius(10)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .onChange((val: string) => {
              this.dateText = val;
            })

          if (this.getDateResult().ok && this.getDateResult().ms !== undefined) {
            this.buildKvRow('秒', `${Math.floor((this.getDateResult().ms as number) / 1000)}`);
            this.buildKvRow('毫秒', `${this.getDateResult().ms as number}`);
            this.buildKvRow('时区', `本机（${formatZone(this.getDateResult().ms as number)}）`);

            Row({ space: 8 }) {
              Button('复制秒')
                .type(ButtonType.Capsule)
                .height(32)
                .fontSize(12)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .onClick(() => {
                  const res = this.getDateResult();
                  if (res.ok && res.ms !== undefined) {
                    this.copyValue(`${Math.floor(res.ms / 1000)}`);
                  }
                })

              Button('复制毫秒')
                .type(ButtonType.Capsule)
                .height(32)
                .fontSize(12)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_muted'))
                .onClick(() => {
                  const res = this.getDateResult();
                  if (res.ok && res.ms !== undefined) {
                    this.copyValue(`${res.ms}`);
                  }
                })
            }
            .width('100%')
          } else if (this.dateText.trim().length > 0) {
            Text(this.getDateResult().error ?? '时间格式错误')
              .fontSize(12)
              .fontColor($r('app.color.semantic_danger_text'))
              .width('100%')
          }
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(16)
        .border({ width: 1, color: $r('app.color.border_subtle') })

        Text('带 Z 或 +08:00 的 ISO 时间按其时区解析，其余按本机时区解析。')
          .fontSize(12)
          .fontColor($r('app.color.text_faint'))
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
