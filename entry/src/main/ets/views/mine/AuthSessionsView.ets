import { promptAction } from '@kit.ArkUI';
import { formatSessionDeviceKind } from '../../common/qrLogin';
import { formatDate, formatTimeHM, parseUtcIso } from '../../common/time';
import { SessionInfo } from '../../models/syncModels';
import { AppStore } from '../../stores/AppStore';

function formatSessionTime(utcIso: string): string {
  const date = parseUtcIso(utcIso);
  if (date === null) {
    return '未知';
  }
  return `${formatDate(date)} ${formatTimeHM(date)}`;
}

function formatSessionDate(utcIso: string): string {
  const date = parseUtcIso(utcIso);
  if (date === null) {
    return '未知';
  }
  return formatDate(date);
}

@ComponentV2
export struct AuthSessionsView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();
  @Local revokingId: string = '';
  @Local loadError: string = '';

  aboutToAppear(): void {
    this.loadSessions();
  }

  private loadSessions(): void {
    this.loadError = '';
    this.store.refreshAuthSessions().catch((error: Error) => {
      this.loadError = error.message && error.message.length > 0 ? error.message : '加载登录设备失败';
    });
  }

  private confirmRevoke(session: SessionInfo): void {
    if (session.isCurrent || this.revokingId.length > 0) {
      return;
    }
    const name = session.deviceName.trim().length > 0 ? session.deviceName : formatSessionDeviceKind(session.deviceId);
    this.getUIContext().getPromptAction().showDialog({
      title: '下线该设备',
      message: `确定要将「${name}」下线吗？下线后该设备需要重新登录。`,
      buttons: [
        { text: '取消', color: $r('app.color.text_muted') },
        { text: '下线', color: $r('app.color.semantic_danger_text') }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 1) {
        this.revokingId = session.id;
        this.store.revokeAuthSession(session.id).then(() => {
          this.store.showToast('已下线该设备');
        }).catch((error: Error) => {
          this.store.showToast(error.message && error.message.length > 0 ? error.message : '下线设备失败');
        }).finally(() => {
          this.revokingId = '';
        });
      }
    }).catch(() => {});
  }

  private getKindBgColor(deviceId: string): Resource {
    if (deviceId.startsWith('web-console-')) {
      return $r('app.color.semantic_warning_soft');
    }
    if (deviceId.startsWith('harmony-')) {
      return $r('app.color.semantic_success_soft');
    }
    return $r('app.color.brand_soft');
  }

  private getKindTextColor(deviceId: string): Resource {
    if (deviceId.startsWith('web-console-')) {
      return $r('app.color.semantic_warning_text');
    }
    if (deviceId.startsWith('harmony-')) {
      return $r('app.color.semantic_success_text');
    }
    return $r('app.color.brand_text');
  }

  @Builder
  private buildSessionCard(session: SessionInfo) {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            Text(session.deviceName.trim().length > 0 ? session.deviceName : '未命名设备')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            if (session.isCurrent) {
              Text('当前设备')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.semantic_success_text'))
                .backgroundColor($r('app.color.semantic_success_soft'))
                .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                .borderRadius(999)
            }
          }
          .width('100%')

          Row({ space: 8 }) {
            Text(formatSessionDeviceKind(session.deviceId))
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.getKindTextColor(session.deviceId))
              .backgroundColor(this.getKindBgColor(session.deviceId))
              .padding({ left: 8, right: 8, top: 2, bottom: 2 })
              .borderRadius(999)

            Text(session.deviceId)
              .fontSize(11)
              .fontColor($r('app.color.text_faint'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (!session.isCurrent) {
          Button(this.revokingId === session.id ? '下线中' : '下线')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.semantic_danger_text'))
            .backgroundColor($r('app.color.semantic_danger_soft'))
            .border({ width: 1, color: $r('app.color.semantic_danger_border') })
            .padding({ left: 12, right: 12 })
            .enabled(this.revokingId.length === 0)
            .onClick(() => {
              this.confirmRevoke(session);
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      Divider()
        .color($r('app.color.border_subtle'))

      Row() {
        Text(`最近活跃 ${formatSessionTime(session.lastUsedAt)}`)
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))

        Blank()

        Text(`到期 ${formatSessionDate(session.expiresAt)}`)
          .fontSize(12)
          .fontColor($r('app.color.text_faint'))
      }
      .width('100%')

      Text(`首次登录 ${formatSessionTime(session.createdAt)}`)
        .fontSize(11)
        .fontColor($r('app.color.text_faint'))
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor($r('app.color.bg_surface'))
    .borderRadius(16)
    .border({
      width: 1,
      color: session.isCurrent ? $r('app.color.brand_border') : $r('app.color.border_subtle')
    })
    .shadow({ radius: 6, color: $r('app.color.shadow_card'), offsetX: 0, offsetY: 2 })
  }

  build() {
    NavDestination() {
      Column() {
        // 顶部导航栏
        Row() {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .padding({ right: 12, top: 6, bottom: 6 })
            .onClick(() => {
              this.navPathStack.pop();
            })

          Blank()

          Text('登录设备')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))

          Blank()

          Text(this.store.loadingAuthSessions ? '刷新中' : '刷新')
            .fontSize(14)
            .fontColor(this.store.loadingAuthSessions
              ? $r('app.color.text_faint')
              : $r('app.color.brand_primary'))
            .padding({ left: 12, top: 6, bottom: 6 })
            .onClick(() => {
              if (!this.store.loadingAuthSessions) {
                this.loadSessions();
              }
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        if (this.store.loadingAuthSessions && this.store.authSessions.length === 0) {
          Column({ space: 10 }) {
            LoadingProgress()
              .width(30)
              .height(30)
              .color($r('app.color.brand_primary'))
            Text('正在获取登录设备列表…')
              .fontSize(13)
              .fontColor($r('app.color.text_muted'))
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (this.loadError.length > 0 && this.store.authSessions.length === 0) {
          Column({ space: 12 }) {
            Text(this.loadError)
              .fontSize(14)
              .fontColor($r('app.color.semantic_danger_text'))
            Button('重试')
              .type(ButtonType.Capsule)
              .height(36)
              .fontSize(13)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .padding({ left: 20, right: 20 })
              .onClick(() => {
                this.loadSessions();
              })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          Scroll() {
            Column({ space: 12 }) {
              Row({ space: 8 }) {
                Text(`当前账号共有 ${this.store.authSessions.length} 台活跃设备（含扫码登录设备），可随时下线其他设备`)
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor($r('app.color.text_muted'))
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_subtle') })

              if (this.loadError.length > 0) {
                Text(this.loadError)
                  .fontSize(12)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .width('100%')
                  .padding({ left: 4, right: 4 })
              }

              if (this.store.authSessions.length === 0) {
                Text('暂无活跃登录设备')
                  .fontSize(14)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .padding({ top: 48 })
              } else {
                ForEach(this.store.authSessions, (session: SessionInfo) => {
                  this.buildSessionCard(session)
                }, (session: SessionInfo) => `${session.id}:${session.lastUsedAt}:${session.isCurrent}`)
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: this.store.bottomAvoidVp + 24 })
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
      .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
    .hideTitleBar(true)
  }
}
