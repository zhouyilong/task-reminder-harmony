import { isInsecureHttpUrl, normalizeServerUrl } from '../../common/normalize';
import { AppStore } from '../../stores/AppStore';

@ComponentV2
export struct LoginView {
  @Local store: AppStore = AppStore.obtain();
  @Local serverUrlInput: string = '';
  @Local usernameInput: string = '';
  @Local passwordInput: string = '';
  @Local checking: boolean = false;
  @Local submitting: boolean = false;
  @Local healthOk: boolean = false;
  @Local healthBadgeText: string = '';
  @Local errorText: string = '';

  aboutToAppear(): void {
    this.serverUrlInput = this.store.serverUrl;
    if (this.store.username.length > 0) {
      this.usernameInput = this.store.username;
    }
    this.runHealthCheck().catch(() => {});
  }

  private async runHealthCheck(): Promise<void> {
    const normalized = normalizeServerUrl(this.serverUrlInput);
    if (normalized === null) {
      this.healthOk = false;
      this.healthBadgeText = '地址格式无效';
      return;
    }
    this.checking = true;
    this.errorText = '';
    try {
      const health = await this.store.checkHealth(normalized);
      this.healthOk = true;
      const chatNote = health.chatEnabled === true ? ' · 聊天已开启' : '';
      this.healthBadgeText = `服务正常 · v${health.version}${chatNote}`;
    } catch (error) {
      this.healthOk = false;
      this.healthBadgeText = '无法连接服务';
    } finally {
      this.checking = false;
    }
  }

  private async handleLogin(): Promise<void> {
    const normalized = normalizeServerUrl(this.serverUrlInput);
    if (normalized === null) {
      this.errorText = '请输入以 http:// 或 https:// 开头的服务器地址';
      return;
    }
    if (this.usernameInput.trim().length === 0 || this.passwordInput.length === 0) {
      this.errorText = '请输入用户名和密码';
      return;
    }
    this.submitting = true;
    this.errorText = '';
    try {
      await this.store.login(normalized, this.usernameInput.trim(), this.passwordInput);
      this.passwordInput = '';
    } catch (error) {
      this.errorText = (error as Error).message || '登录失败，请检查账号密码与服务器地址';
    } finally {
      this.submitting = false;
    }
  }

  build() {
    Scroll() {
      Column({ space: 20 }) {
        // 品牌头图区
        Column({ space: 10 }) {
          Stack({ alignContent: Alignment.Center }) {
            Column()
              .width(64)
              .height(64)
              .borderRadius(18)
              .backgroundColor($r('app.color.brand_primary'))
              .shadow({
                radius: 16,
                color: $r('app.color.shadow_float'),
                offsetX: 0,
                offsetY: 6
              })

            Text('轻')
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_on_brand'))
          }

          Text('轻醒 · 任务提醒')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .margin({ top: 4 })

          Text('登录自托管云端服务，与桌面端实时同步')
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .margin({ top: 36, bottom: 4 })

        // 登录主表单卡片
        Column({ space: 14 }) {
          Row() {
            Text('云端服务器地址')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Blank()
            if (this.checking) {
              Text('检测中…')
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
            } else if (this.healthBadgeText.length > 0) {
              Row({ space: 5 }) {
                Circle()
                  .width(6)
                  .height(6)
                  .fill(this.healthOk ? $r('app.color.semantic_success') : $r('app.color.semantic_danger'))
                Text(this.healthBadgeText)
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.healthOk
                    ? $r('app.color.semantic_success_text')
                    : $r('app.color.semantic_danger_text'))
              }
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(999)
              .backgroundColor(this.healthOk
                ? $r('app.color.semantic_success_soft')
                : $r('app.color.semantic_danger_soft'))
            }
          }
          .width('100%')

          Row({ space: 8 }) {
            TextInput({ placeholder: 'http:// 或 https:// 服务器地址', text: this.serverUrlInput })
              .layoutWeight(1)
              .height(44)
              .fontSize(14)
              .fontColor($r('app.color.text_primary'))
              .placeholderColor($r('app.color.text_faint'))
              .backgroundColor(Color.Transparent)
              .onChange((val: string) => {
                this.serverUrlInput = val;
              })

            Text('检测')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_primary'))
              .padding({ left: 10, right: 12, top: 8, bottom: 8 })
              .onClick(() => {
                this.runHealthCheck().catch(() => {});
              })
          }
          .width('100%')
          .padding({ left: 8, right: 4 })
          .backgroundColor($r('app.color.bg_input'))
          .borderRadius(12)
          .border({ width: 1, color: $r('app.color.border_subtle') })

          if (isInsecureHttpUrl(this.serverUrlInput)) {
            Row({ space: 8 }) {
              Text('!')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.semantic_warning_text'))
                .width(18)
                .height(18)
                .textAlign(TextAlign.Center)
                .borderRadius(9)
                .border({ width: 1, color: $r('app.color.semantic_warning') })
              Text('当前使用 HTTP 明文连接，建议内网或测试环境使用')
                .fontSize(12)
                .fontColor($r('app.color.semantic_warning_text'))
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.semantic_warning_soft'))
            .borderRadius(10)
          }

          TextInput({ placeholder: '用户名', text: this.usernameInput })
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_faint'))
            .backgroundColor($r('app.color.bg_input'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .padding({ left: 14, right: 14 })
            .onChange((val: string) => {
              this.usernameInput = val;
            })

          TextInput({ placeholder: '密码', text: this.passwordInput })
            .type(InputType.Password)
            .width('100%')
            .height(46)
            .fontSize(15)
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_faint'))
            .backgroundColor($r('app.color.bg_input'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .padding({ left: 14, right: 14 })
            .onChange((val: string) => {
              this.passwordInput = val;
            })

          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(12)
              .fontColor($r('app.color.semantic_danger_text'))
              .width('100%')
          }

          Button(this.submitting ? '正在登录…' : '登录并同步数据')
            .type(ButtonType.Capsule)
            .width('100%')
            .height(48)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .enabled(!this.submitting)
            .margin({ top: 4 })
            .onClick(() => {
              this.handleLogin().catch(() => {});
            })
        }
        .width('100%')
        .padding(18)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(20)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .shadow({
          radius: 14,
          color: $r('app.color.shadow_card'),
          offsetX: 0,
          offsetY: 4
        })

        // 安全提示与设备标识
        Column({ space: 6 }) {
          Text('登录凭据将加密存储于 HarmonyOS 系统关键资产库（Asset Store）')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .textAlign(TextAlign.Center)
          if (this.store.deviceId.length > 0) {
            Text(`本机设备标识：${this.store.deviceId.slice(0, 18)}`)
              .fontSize(11)
              .fontColor($r('app.color.text_faint'))
              .textAlign(TextAlign.Center)
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
      }
      .width('100%')
      .padding({
        left: 20,
        right: 20,
        top: this.store.topAvoidVp + 12,
        bottom: this.store.bottomAvoidVp + 24
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
