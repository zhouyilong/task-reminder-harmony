import { window } from '@kit.ArkUI';
import { callResultText, formatCallDuration } from '../common/chatCall';
import { callPhaseText, CallPhase } from '../common/callSession';
import { ChatCallResult } from '../models/kinds';
import { CALL_PEER_HOST_METHODS, CALL_PEER_HOST_NAME, CallWebBridge } from '../services/call/CallWebBridge';
import { restoreStatusBar, useCallStatusBar } from '../services/call/statusBar';
import { AppStore } from '../stores/AppStore';
import { CallStore } from '../stores/CallStore';
import { ChatAvatar } from './ChatAvatar';

interface CallButtonOptions {
  label: string;
  icon: Resource;
  iconRotate: number;
  background: ResourceColor;
  iconColor: ResourceColor;
  action: () => void;
}

// 全屏通话界面，来电与去电共用；WebRTC 在界面里一个不可见的 Web 组件中运行。
@ComponentV2
export struct CallOverlay {
  @Local call: CallStore = CallStore.obtain();
  @Local store: AppStore = AppStore.obtain();
  private mainWindow: window.Window | null = null;

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    window.getLastWindow(context).then((win: window.Window) => {
      this.mainWindow = win;
      useCallStatusBar(win);
    }).catch(() => {});
  }

  aboutToDisappear(): void {
    if (this.mainWindow !== null) {
      restoreStatusBar(this.mainWindow);
      this.mainWindow = null;
    }
  }

  private statusText(): string {
    const _tick = this.call.tick;
    if (this.call.error.length > 0) {
      return this.call.error;
    }
    const result = this.call.result;
    if (this.call.phase === CallPhase.ENDED && result !== null) {
      const text = callResultText(result, !this.call.incoming, '');
      return result.result === ChatCallResult.COMPLETED ? `通话已结束 · ${text}` : text;
    }
    if (this.call.phase === CallPhase.ACTIVE && this.call.connectedAt !== null) {
      return formatCallDuration((Date.now() - this.call.connectedAt) / 1000);
    }
    return callPhaseText(this.call.phase);
  }

  @Builder
  private buildButton(options: CallButtonOptions) {
    Column({ space: 8 }) {
      Stack({ alignContent: Alignment.Center }) {
        Circle()
          .width(68)
          .height(68)
          .fill(options.background)
        Image(options.icon)
          .width(30)
          .height(30)
          .fillColor(options.iconColor)
          .rotate({ angle: options.iconRotate })
      }
      Text(options.label)
        .fontSize(13)
        .fontColor($r('app.color.call_text_muted'))
    }
    .onClick(() => {
      options.action();
    })
  }

  @Builder
  private buildPeerWeb(bridge: CallWebBridge) {
    Web({ src: $rawfile('call/call.html'), controller: bridge.controller })
      .width(1)
      .height(1)
      .opacity(0)
      .hitTestBehavior(HitTestMode.None)
      .javaScriptAccess(true)
      .domStorageAccess(false)
      .fileAccess(false)
      .mediaPlayGestureAccess(false)
      .javaScriptProxy({
        object: bridge.host,
        name: CALL_PEER_HOST_NAME,
        methodList: CALL_PEER_HOST_METHODS,
        controller: bridge.controller
      })
      .onPermissionRequest((event: OnPermissionRequestEvent) => {
        // 只放行麦克风；系统权限在发起或接听前已经申请过。
        const resources = event.request.getAccessibleResource();
        if (resources.length > 0 && resources.every((resource: string): boolean =>
          resource === ProtectedResourceType.AUDIO_CAPTURE)) {
          event.request.grant(resources);
        } else {
          event.request.deny();
        }
      })
      .onPageEnd(() => {
        bridge.markReady();
      })
  }

  build() {
    if (this.call.visible) {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.call.bridge !== null) {
          this.buildPeerWeb(this.call.bridge)
        }

        Column() {
          Blank().height('12%')
          ChatAvatar({
            avatarHash: this.call.peerAvatar,
            label: this.call.peerName,
            avatarSize: 104,
            tone: 'brand'
          })
          Text(this.call.peerName)
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.call_text'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 20 })
            .padding({ left: 24, right: 24 })
          Text(this.statusText())
            .fontSize(15)
            .fontColor(this.call.error.length > 0 ? $r('app.color.semantic_danger') : $r('app.color.call_text_muted'))
            .textAlign(TextAlign.Center)
            .margin({ top: 10 })
            .padding({ left: 32, right: 32 })
          if (this.call.muted && this.call.phase !== CallPhase.ENDED) {
            Text('麦克风已关闭')
              .fontSize(13)
              .fontColor($r('app.color.call_text_muted'))
              .margin({ top: 6 })
          }

          Blank()

          if (this.call.phase === CallPhase.RINGING) {
            Row() {
              this.buildButton({
                label: '拒绝', icon: $r('app.media.ic_chat_call'), iconRotate: 135,
                background: $r('app.color.semantic_danger'), iconColor: $r('app.color.call_text'),
                action: () => {
                  this.call.hangUp();
                }
              })
              this.buildButton({
                label: '接听', icon: $r('app.media.ic_chat_call'), iconRotate: 0,
                background: $r('app.color.semantic_success'), iconColor: $r('app.color.call_text'),
                action: () => {
                  this.call.accept().catch(() => {});
                }
              })
            }
            .width('100%')
            .justifyContent(FlexAlign.SpaceEvenly)
          } else if (this.call.phase === CallPhase.ENDED) {
            Text('关闭')
              .fontSize(15)
              .fontColor($r('app.color.call_text'))
              .padding({ left: 28, right: 28, top: 10, bottom: 10 })
              .borderRadius(999)
              .backgroundColor($r('app.color.call_button_bg'))
              .onClick(() => {
                this.call.dismiss();
              })
          } else {
            Row() {
              this.buildButton({
                label: this.call.muted ? '取消静音' : '静音', icon: $r('app.media.ic_call_mic_off'), iconRotate: 0,
                background: this.call.muted ? $r('app.color.call_button_active_bg') : $r('app.color.call_button_bg'),
                iconColor: this.call.muted ? $r('app.color.call_button_active_icon') : $r('app.color.call_text'),
                action: () => {
                  this.call.toggleMute();
                }
              })
              this.buildButton({
                label: this.call.phase === CallPhase.CALLING || this.call.phase === CallPhase.PREPARING ? '取消' : '挂断',
                icon: $r('app.media.ic_chat_call'), iconRotate: 135,
                background: $r('app.color.semantic_danger'), iconColor: $r('app.color.call_text'),
                action: () => {
                  this.call.hangUp();
                }
              })
              this.buildButton({
                label: '免提', icon: $r('app.media.ic_call_speaker'), iconRotate: 0,
                background: this.call.speaker ? $r('app.color.call_button_active_bg') : $r('app.color.call_button_bg'),
                iconColor: this.call.speaker ? $r('app.color.call_button_active_icon') : $r('app.color.call_text'),
                action: () => {
                  this.call.toggleSpeaker();
                }
              })
            }
            .width('100%')
            .justifyContent(FlexAlign.SpaceEvenly)
          }
        }
        .width('100%')
        .height('100%')
        .padding({ top: this.store.topAvoidVp, bottom: this.store.bottomAvoidVp + 48 })
        .alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.call_bg'))
      .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
  }
}
