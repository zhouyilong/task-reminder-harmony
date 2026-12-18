import { DRIVE_PERSONAL_KEY } from '../../../../common/constants';
import { ChatConversationKind } from '../../../../models/kinds';
import { DriveSource, DriveSpace } from '../../../../models/driveModels';
import { AppStore, ChatThreadRouteParam } from '../../../../stores/AppStore';
import { DriveStore } from '../../../../stores/DriveStore';
import { DriveBrowserView } from '../../../../components/DriveBrowserView';
import { driveSpaceKindLabel } from '../../../../components/DriveSheets';

@ComponentV2
export struct DriveAppView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();
  @Local drive: DriveStore = DriveStore.obtain();

  aboutToAppear(): void {
    this.drive.init().catch(() => {});
  }

  private getActiveSpaceKey(): string {
    if (this.drive.currentSpaceKey.length > 0) {
      return this.drive.currentSpaceKey;
    }
    return this.drive.spaces[0]?.key ?? DRIVE_PERSONAL_KEY;
  }

  private locateChatMessage(source: DriveSource): void {
    if (!this.store.chatEnabled) {
      this.store.showToast('聊天功能当前不可用');
      return;
    }
    if (this.store.getConversationById(source.conversationId) === null) {
      this.store.showToast('你已不在原来的会话中');
      return;
    }
    const param: ChatThreadRouteParam = {
      id: source.conversationId,
      messageId: source.messageId
    };
    this.navPathStack.pushPathByName('ChatThreadPage', param);
  }

  build() {
    Column() {
      if (!this.store.loggedIn) {
        Column({ space: 10 }) {
          Text('微盘仅在云端登录模式下可用')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_title'))
          Text('请先登录云端账号后再使用我的微盘和会话共享微盘')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .padding(24)
      } else if (this.drive.phase === 'unsupported' || !this.store.canUseDrive) {
        Column({ space: 10 }) {
          Text('当前服务端未开启微盘功能')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_title'))
          Text('需要服务端升级至 v3.2.18 并开启微盘与聊天功能')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .textAlign(TextAlign.Center)
          Button('重新检测')
            .type(ButtonType.Capsule)
            .height(34)
            .fontSize(12)
            .fontColor($r('app.color.brand_text'))
            .backgroundColor($r('app.color.brand_soft'))
            .onClick(() => {
              this.drive.init(true).catch(() => {});
            })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .padding(24)
      } else if (this.drive.phase === 'loading' && this.drive.spaces.length === 0) {
        Column({ space: 10 }) {
          LoadingProgress().width(30).height(30).color($r('app.color.brand_primary'))
          Text('正在加载微盘…')
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      } else if (this.drive.phase === 'error' && this.drive.spaces.length === 0) {
        Column({ space: 10 }) {
          Text(this.drive.error || '加载微盘失败')
            .fontSize(13)
            .fontColor($r('app.color.semantic_danger_text'))
            .textAlign(TextAlign.Center)
          Button('重试')
            .type(ButtonType.Capsule)
            .height(36)
            .fontSize(13)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .onClick(() => {
              this.drive.init(true).catch(() => {});
            })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .padding(24)
      } else {
        // 顶部空间切换条（我的微盘 + 各会话共享微盘）
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.drive.spaces, (space: DriveSpace) => {
              Column({ space: 2 }) {
                Row({ space: 5 }) {
                  if (space.conversationKind === ChatConversationKind.TRANSFER) {
                    Image($r('app.media.ic_chat_transfer'))
                      .width(14)
                      .height(14)
                      .fillColor(this.getActiveSpaceKey() === space.key ? $r('app.color.brand_text') : $r('app.color.brand_primary'))
                      .objectFit(ImageFit.Contain)
                  }
                  Text(space.name)
                    .fontSize(13)
                    .fontWeight(this.getActiveSpaceKey() === space.key ? FontWeight.Bold : FontWeight.Medium)
                    .fontColor(this.getActiveSpaceKey() === space.key ? $r('app.color.brand_text') : $r('app.color.text_title'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .constraintSize({ maxWidth: 140 })
                }
                Text(`${driveSpaceKindLabel(space)} · ${space.fileCount} 项`)
                  .fontSize(10)
                  .fontColor(this.getActiveSpaceKey() === space.key ? $r('app.color.brand_text') : $r('app.color.text_faint'))
              }
              .alignItems(HorizontalAlign.Start)
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .borderRadius(12)
              .backgroundColor(this.getActiveSpaceKey() === space.key ? $r('app.color.brand_soft') : $r('app.color.bg_surface'))
              .border({
                width: 1,
                color: this.getActiveSpaceKey() === space.key ? $r('app.color.brand_border') : $r('app.color.border_subtle')
              })
              .onClick(() => {
                this.drive.openSpace(space.key).catch(() => {});
              })
            }, (space: DriveSpace): string => `${space.key}_${space.fileCount}_${space.version}_${this.getActiveSpaceKey() === space.key}`)
          }
          .padding({ left: 16, right: 16, top: 10, bottom: 8 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        // 主微盘浏览区
        DriveBrowserView({
          spaceKey: this.getActiveSpaceKey(),
          mode: 'workbench',
          onLocateMessage: (source: DriveSource) => {
            this.locateChatMessage(source);
          }
        })
          .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
  }
}
