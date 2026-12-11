import { pasteboard } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import {
  checkQrText,
  QR_MAX_BYTES,
  QR_SIZES,
  QrCheckResult
} from '../../../common/workbenchApps/qrGenerate';
import { AppStore } from '../../../stores/AppStore';

const APP_KEY = 'qr-generate';
const QR_SNAPSHOT_ID = 'wb-qr-snapshot-box';

@ComponentV2
export struct QrGenerateAppView {
  @Local store: AppStore = AppStore.obtain();
  @Local text: string = '';
  @Local pixels: number = 512;
  @Local copyingImage: boolean = false;

  aboutToAppear(): void {
    this.text = this.store.getWorkbenchAppState(APP_KEY, 'text', '');
    const savedSize = Number(this.store.getWorkbenchAppState(APP_KEY, 'pixels', '512'));
    this.pixels = QR_SIZES.includes(savedSize) ? savedSize : 512;
  }

  private getCheck(): QrCheckResult {
    return checkQrText(this.text);
  }

  private copyTextContent(): void {
    if (!this.getCheck().ok) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.text);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.store.showToast('已复制文本');
      }).catch(() => {
        this.store.showToast('复制失败');
      });
    } catch {
      this.store.showToast('复制失败');
    }
  }

  private async copyQrImage(): Promise<void> {
    if (!this.getCheck().ok || this.copyingImage) {
      return;
    }
    this.copyingImage = true;
    let pixelMap: image.PixelMap | null = null;
    try {
      const scale = this.pixels === 1024 ? 2 : (this.pixels === 512 ? 1.5 : 1);
      pixelMap = await this.getUIContext().getComponentSnapshot().get(QR_SNAPSHOT_ID, {
        scale: scale,
        waitUntilRenderFinished: true
      });
      const data = pasteboard.createData(pasteboard.MIMETYPE_PIXELMAP, pixelMap);
      await pasteboard.getSystemPasteboard().setData(data);
      this.store.showToast('已复制二维码图片，可直接粘贴到聊天或文档');
    } catch {
      this.store.showToast('复制图片失败，请重试或直接截屏保存');
    } finally {
      if (pixelMap !== null) {
        pixelMap.release().catch(() => {});
      }
      this.copyingImage = false;
    }
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        // 文本输入卡片
        Column({ space: 10 }) {
          Row() {
            Text('文本或链接')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_title'))
            Blank()
            Text(`${this.getCheck().bytes} / ${QR_MAX_BYTES} 字节`)
              .fontSize(11)
              .fontColor(this.getCheck().bytes > QR_MAX_BYTES
                ? $r('app.color.semantic_danger_text')
                : $r('app.color.text_faint'))
          }
          .width('100%')

          TextArea({ text: this.text, placeholder: '输入要生成二维码的文本或链接' })
            .width('100%')
            .height(96)
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.bg_input'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .padding(10)
            .onChange((val: string) => {
              this.text = val;
              this.store.setWorkbenchAppState(APP_KEY, 'text', val.slice(0, 4000));
            })

          Row({ space: 8 }) {
            Text('图片清晰度')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))

            ForEach(QR_SIZES, (size: number) => {
              Text(`${size}px`)
                .fontSize(12)
                .fontWeight(this.pixels === size ? FontWeight.Medium : FontWeight.Regular)
                .fontColor(this.pixels === size ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                .backgroundColor(this.pixels === size ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(999)
                .onClick(() => {
                  this.pixels = size;
                  this.store.setWorkbenchAppState(APP_KEY, 'pixels', `${size}`);
                })
            }, (size: number) => `${size}`)
          }
          .width('100%')

          Row({ space: 10 }) {
            Button(this.copyingImage ? '生成中…' : '复制二维码图片')
              .type(ButtonType.Capsule)
              .layoutWeight(1)
              .height(38)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .enabled(this.getCheck().ok && !this.copyingImage)
              .opacity(this.getCheck().ok && !this.copyingImage ? 1 : 0.45)
              .onClick(() => {
                this.copyQrImage().catch(() => {});
              })

            Button('复制文本')
              .type(ButtonType.Capsule)
              .height(38)
              .fontSize(13)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .padding({ left: 16, right: 16 })
              .enabled(this.getCheck().ok)
              .opacity(this.getCheck().ok ? 1 : 0.45)
              .onClick(() => {
                this.copyTextContent();
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(16)
        .border({ width: 1, color: $r('app.color.border_subtle') })

        // 二维码预览卡片
        Column({ space: 10 }) {
          if (this.getCheck().ok) {
            Column() {
              QRCode(this.text)
                .width(216)
                .height(216)
                .color($r('app.color.qr_fg'))
                .backgroundColor($r('app.color.qr_bg'))
            }
            .id(QR_SNAPSHOT_ID)
            .padding(16)
            .backgroundColor($r('app.color.qr_bg'))
            .borderRadius(14)
            .border({ width: 1, color: $r('app.color.border_subtle') })
          } else {
            Text(this.getCheck().error ?? '请输入文本或链接')
              .fontSize(13)
              .fontColor(this.text.trim().length > 0
                ? $r('app.color.semantic_danger_text')
                : $r('app.color.text_muted'))
              .padding({ top: 48, bottom: 48 })
          }
        }
        .width('100%')
        .padding(20)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(16)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .alignItems(HorizontalAlign.Center)

        Text('二维码始终为白底黑码，深浅主题下均便于扫描。')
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
