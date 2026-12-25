// 聊天、收藏、图片查看器与微盘统一文件下载进度条组件（v3.2.26）。

import { FileDownloadBanner } from '../common/chatDownloads';
import { DownloadStore } from '../stores/DownloadStore';

@ComponentV2
export struct DownloadProgressBar {
  @Local downloadStore: DownloadStore = DownloadStore.obtain();

  private currentBanner(): FileDownloadBanner | null {
    // 依赖 version 保证进度更新时立即重绘。
    return this.downloadStore.version >= 0 ? this.downloadStore.getBanner() : null;
  }

  build() {
    if (this.currentBanner() !== null) {
      this.buildBar(this.currentBanner()!)
    }
  }

  @Builder
  private buildBar(banner: FileDownloadBanner) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(banner.fileName)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        if (banner.extraCount > 0) {
          Text(`共 ${banner.extraCount + 1} 个`)
            .fontSize(11)
            .fontColor($r('app.color.brand_text'))
            .backgroundColor($r('app.color.brand_soft'))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(999)
        }

        Text(banner.detailText)
          .fontSize(11)
          .fontColor($r('app.color.text_muted'))

        if (banner.canCancel) {
          Text('取消')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.semantic_danger_text'))
            .padding({ left: 6, right: 2, top: 2, bottom: 2 })
            .onClick(() => {
              this.downloadStore.cancel(banner.activeId);
            })
        }
      }
      .width('100%')

      Progress({ value: banner.percent, total: 100, type: ProgressType.Linear })
        .width('100%')
        .height(4)
        .color($r('app.color.brand_primary'))
        .backgroundColor($r('app.color.bg_muted'))
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor($r('app.color.bg_surface'))
    .borderRadius(12)
    .border({ width: 1, color: $r('app.color.border_subtle') })
  }
}
