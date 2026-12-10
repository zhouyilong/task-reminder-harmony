import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import {
  computeQrRemainingSeconds,
  formatQrClientKindLabel,
  parseQrLoginContent
} from '../../common/qrLogin';
import { formatDate, formatTimeHM, parseUtcIso } from '../../common/time';
import { QrLoginScanInfo } from '../../models/syncModels';
import { AppStore } from '../../stores/AppStore';

export interface QrLoginConfirmRouteParam {
  code: string;
  info: QrLoginScanInfo;
}

let scanInFlight: boolean = false;

function formatUtcLocalDateTime(utcIso: string): string {
  const date = parseUtcIso(utcIso);
  if (date === null) {
    return '刚刚';
  }
  const seconds = date.getSeconds().toString().padStart(2, '0');
  return `${formatDate(date)} ${formatTimeHM(date)}:${seconds}`;
}

export async function startQrLoginScan(uiContext: UIContext, navPathStack: NavPathStack,
  store: AppStore): Promise<void> {
  if (scanInFlight) {
    return;
  }
  if (!store.loggedIn) {
    store.showToast('请先登录账号');
    return;
  }
  scanInFlight = true;
  try {
    const supported = await store.ensureQrLoginSupported();
    if (!supported) {
      store.showToast('服务器版本过旧，暂不支持扫码登录');
      return;
    }
    if (!canIUse('SystemCapability.Multimedia.Scan.ScanBarcode')) {
      store.showToast('当前设备不支持扫码能力');
      return;
    }
    const hostContext = uiContext.getHostContext();
    if (hostContext === undefined) {
      store.showToast('无法启动扫码，请稍后重试');
      return;
    }
    const abilityContext = hostContext as common.UIAbilityContext;
    const options: scanBarcode.ScanOptions = {
      scanTypes: [scanCore.ScanType.QR_CODE],
      enableMultiMode: false,
      enableAlbum: true
    };
    let scanResult: scanBarcode.ScanResult;
    try {
      scanResult = await scanBarcode.startScanForResult(abilityContext, options);
    } catch (error) {
      const err = error as BusinessError;
      if (err.code === scanCore.ScanErrorCode.SCAN_SERVICE_CANCELED || err.code === 1000500002) {
        return;
      }
      store.showToast('扫码未完成，请重试');
      return;
    }
    const rawValue = scanResult.originalValue ?? '';
    const parsed = parseQrLoginContent(rawValue);
    if (!parsed.ok) {
      store.showToast(parsed.errorMessage);
      return;
    }
    const info = await store.scanQrLogin(parsed.code);
    const param: QrLoginConfirmRouteParam = {
      code: parsed.code,
      info: info
    };
    navPathStack.pushPathByName('QrLoginConfirmPage', param);
  } catch (error) {
    const message = (error as Error).message;
    store.showToast(message && message.length > 0 ? message : '扫码登录请求失败，请稍后重试');
  } finally {
    scanInFlight = false;
  }
}

@ComponentV2
export struct QrLoginConfirmView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Require @Param code: string;
  @Require @Param info: QrLoginScanInfo;
  @Local store: AppStore = AppStore.obtain();

  @Local remainingSeconds: number = 0;
  @Local submitting: boolean = false;
  @Local errorMessage: string = '';

  private timerId: number = -1;
  private settled: boolean = false;

  aboutToAppear(): void {
    this.updateCountdown();
    this.timerId = setInterval(() => {
      this.updateCountdown();
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
    if (!this.settled && !this.isExpired()) {
      this.settled = true;
      this.store.rejectQrLogin(this.code).catch(() => {});
    }
  }

  private updateCountdown(): void {
    this.remainingSeconds = computeQrRemainingSeconds(this.info.expiresAt);
    if (this.remainingSeconds <= 0 && this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private isExpired(): boolean {
    return this.remainingSeconds <= 0;
  }

  private isConsoleLogin(): boolean {
    return this.info.clientKind === 'console';
  }

  private getClientLabel(): string {
    return formatQrClientKindLabel(this.info.clientKind);
  }

  private getDisplayAccount(): string {
    const nick = this.store.nickname.trim();
    const user = this.store.username.trim();
    if (nick.length > 0 && user.length > 0 && nick !== user) {
      return `${nick} (@${user})`;
    }
    if (user.length > 0) {
      return `@${user}`;
    }
    return nick.length > 0 ? nick : '当前账号';
  }

  private async handleConfirm(): Promise<void> {
    if (this.submitting || this.settled || this.isExpired()) {
      return;
    }
    this.submitting = true;
    this.errorMessage = '';
    try {
      await this.store.confirmQrLogin(this.code);
      this.settled = true;
      this.store.showToast('已登录');
      this.navPathStack.pop();
    } catch (error) {
      const msg = (error as Error).message;
      this.errorMessage = msg && msg.length > 0 ? msg : '确认登录失败，请重试';
    } finally {
      this.submitting = false;
    }
  }

  private handleCancel(): void {
    if (this.submitting) {
      return;
    }
    if (!this.settled && !this.isExpired()) {
      this.settled = true;
      this.store.rejectQrLogin(this.code).catch(() => {});
    } else {
      this.settled = true;
    }
    this.navPathStack.pop();
  }

  private handleRescan(): void {
    if (this.submitting) {
      return;
    }
    this.settled = true;
    this.navPathStack.pop();
    startQrLoginScan(this.getUIContext(), this.navPathStack, this.store).catch(() => {});
  }

  @Builder
  private buildMetaRow(label: string, value: string, valueColor: Resource, showDivider: boolean) {
    Column() {
      Row({ space: 12 }) {
        Text(label)
          .fontSize(13)
          .fontColor($r('app.color.text_muted'))
          .width(76)

        Text(value)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(valueColor)
          .layoutWeight(1)
          .textAlign(TextAlign.End)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 13, bottom: 13 })
      .alignItems(VerticalAlign.Center)

      if (showDivider) {
        Divider()
          .color($r('app.color.border_subtle'))
          .margin({ left: 16, right: 16 })
      }
    }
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
              this.handleCancel();
            })

          Blank()

          Text('扫码登录确认')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))

          Blank()

          Text('返回')
            .fontSize(15)
            .fontColor(Color.Transparent)
            .padding({ left: 12, top: 6, bottom: 6 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        Scroll() {
          Column({ space: 16 }) {
            // 目标端摘要卡
            Column({ space: 12 }) {
              Stack({ alignContent: Alignment.Center }) {
                Circle()
                  .width(64)
                  .height(64)
                  .fill(this.isConsoleLogin()
                    ? $r('app.color.semantic_warning_soft')
                    : $r('app.color.brand_soft'))

                Text(this.isConsoleLogin() ? '管' : '端')
                  .fontSize(26)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.isConsoleLogin()
                    ? $r('app.color.semantic_warning_text')
                    : $r('app.color.brand_text'))
              }

              Text(`登录到 ${this.getClientLabel()}`)
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))

              Text('请确认是你本人在电脑上发起的登录。如果不是，请点取消。')
                .fontSize(13)
                .lineHeight(20)
                .fontColor($r('app.color.text_muted'))
                .textAlign(TextAlign.Center)
                .padding({ left: 8, right: 8 })

              if (this.isConsoleLogin()) {
                Row({ space: 8 }) {
                  Text('管理后台')
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.semantic_warning_text'))
                    .backgroundColor($r('app.color.bg_surface'))
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .borderRadius(999)

                  Text('将登录任务提醒管理后台，请仔细核对设备与 IP')
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.semantic_warning_text'))
                    .layoutWeight(1)
                }
                .width('100%')
                .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                .backgroundColor($r('app.color.semantic_warning_soft'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.semantic_warning_border') })
              }
            }
            .width('100%')
            .padding({ left: 20, right: 20, top: 24, bottom: 20 })
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .alignItems(HorizontalAlign.Center)

            // 请求详情卡
            Column() {
              this.buildMetaRow('登录账号', this.getDisplayAccount(), $r('app.color.text_title'), true)
              this.buildMetaRow('目标端', this.getClientLabel(),
                this.isConsoleLogin() ? $r('app.color.semantic_warning_text') : $r('app.color.brand_text'), true)
              this.buildMetaRow('设备名称',
                this.info.deviceName.trim().length > 0 ? this.info.deviceName : '未知设备',
                $r('app.color.text_title'), true)
              this.buildMetaRow('来源 IP',
                this.info.ip.trim().length > 0 ? this.info.ip : '未知',
                $r('app.color.text_primary'), true)
              this.buildMetaRow('请求时间', formatUtcLocalDateTime(this.info.createdAt),
                $r('app.color.text_primary'), true)
              this.buildMetaRow('有效时间',
                this.isExpired() ? '已过期' : `剩余 ${this.remainingSeconds} 秒`,
                this.isExpired() ? $r('app.color.semantic_danger_text') : $r('app.color.semantic_success_text'),
                false)
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })

            if (this.isExpired()) {
              Text('二维码已过期，请在电脑上刷新后重新扫描')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.semantic_danger_text'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .backgroundColor($r('app.color.semantic_danger_soft'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.semantic_danger_border') })
            } else if (this.errorMessage.length > 0) {
              Text(this.errorMessage)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.semantic_danger_text'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .backgroundColor($r('app.color.semantic_danger_soft'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.semantic_danger_border') })
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 16, bottom: 20 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)

        // 底部安全操作区
        Column({ space: 10 }) {
          if (this.isExpired()) {
            Button('重新扫码')
              .type(ButtonType.Capsule)
              .width('100%')
              .height(48)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .onClick(() => {
                this.handleRescan();
              })
          }

          Button(this.submitting ? '正在确认登录…' : '确认登录')
            .type(ButtonType.Capsule)
            .width('100%')
            .height(48)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor(this.isExpired()
              ? $r('app.color.border_strong')
              : $r('app.color.brand_primary'))
            .enabled(!this.submitting && !this.isExpired())
            .onClick(() => {
              this.handleConfirm().catch(() => {});
            })

          Button('取消')
            .type(ButtonType.Capsule)
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.bg_surface'))
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .enabled(!this.submitting)
            .onClick(() => {
              this.handleCancel();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: this.store.bottomAvoidVp + 16 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { top: 0.5 }, color: $r('app.color.border_subtle') })
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
      .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
    .hideTitleBar(true)
  }
}
