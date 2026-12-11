import { SyncStatusCode, SyncStatusCodeValue } from '../models/kinds';

@ComponentV2
export struct SyncStatusBadge {
  @Param status: SyncStatusCodeValue = SyncStatusCode.OFFLINE;
  @Param sseConnected: boolean = false;
  @Param offlineReason: string = '';
  @Param retryInSeconds: number = 0;
  @Event onTapSync: () => void = () => {};

  private getStatusLabel(): string {
    if (this.status === SyncStatusCode.SYNCING) {
      return '同步中…';
    }
    if (this.status === SyncStatusCode.CONNECTED) {
      return this.sseConnected ? '云端 · 已同步' : '云端 · 在线';
    }
    if (this.status === SyncStatusCode.AUTH_REQUIRED) {
      return '登录已失效';
    }
    if (this.status === SyncStatusCode.LOCAL) {
      return '本地模式';
    }
    if (this.retryInSeconds > 0) {
      return `已离线 · ${this.retryInSeconds}s 后重连`;
    }
    return '云端 · 已离线（点击重连）';
  }

  private getDotColor(): Resource {
    if (this.status === SyncStatusCode.SYNCING) {
      return $r('app.color.brand_primary');
    }
    if (this.status === SyncStatusCode.CONNECTED) {
      return $r('app.color.semantic_success');
    }
    if (this.status === SyncStatusCode.AUTH_REQUIRED) {
      return $r('app.color.semantic_danger');
    }
    return $r('app.color.text_faint');
  }

  build() {
    Row({ space: 6 }) {
      if (this.status === SyncStatusCode.SYNCING) {
        LoadingProgress()
          .width(12)
          .height(12)
          .color($r('app.color.brand_primary'))
      } else {
        Circle()
          .width(7)
          .height(7)
          .fill(this.getDotColor())
      }

      Text(this.getStatusLabel())
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.status === SyncStatusCode.AUTH_REQUIRED
          ? $r('app.color.semantic_danger_text')
          : $r('app.color.text_muted'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 116 })
    }
    .height(30)
    .padding({ left: 10, right: 12 })
    .backgroundColor($r('app.color.bg_surface'))
    .borderRadius(999)
    .border({
      width: 1,
      color: this.status === SyncStatusCode.AUTH_REQUIRED
        ? $r('app.color.semantic_danger_border')
        : $r('app.color.border_subtle')
    })
    .onClick(() => {
      this.onTapSync();
    })
  }
}
