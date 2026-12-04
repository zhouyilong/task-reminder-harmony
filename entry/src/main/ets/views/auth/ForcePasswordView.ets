import { AppStore } from '../../stores/AppStore';

@ComponentV2
export struct ForcePasswordView {
  @Local store: AppStore = AppStore.obtain();
  @Local currentPassword: string = '';
  @Local newPassword: string = '';
  @Local confirmPassword: string = '';
  @Local submitting: boolean = false;
  @Local errorText: string = '';

  private async handleSubmit(): Promise<void> {
    if (this.currentPassword.length === 0 || this.newPassword.length < 6) {
      this.errorText = '请输入当前密码，且新密码不少于 6 位';
      return;
    }
    if (this.newPassword !== this.confirmPassword) {
      this.errorText = '两次输入的新密码不一致';
      return;
    }
    this.submitting = true;
    this.errorText = '';
    try {
      await this.store.changePassword(this.currentPassword, this.newPassword);
      this.currentPassword = '';
      this.newPassword = '';
      this.confirmPassword = '';
    } catch (error) {
      this.errorText = (error as Error).message || '修改密码失败';
    } finally {
      this.submitting = false;
    }
  }

  build() {
    Column({ space: 18 }) {
      Column({ space: 6 }) {
        Text('请先修改初始密码')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
        Text('管理员要求该账号首次登录后更新密码以保障团队数据安全')
          .fontSize(13)
          .fontColor($r('app.color.text_muted'))
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .margin({ top: 24 })

      Column({ space: 12 }) {
        TextInput({ placeholder: '当前密码', text: this.currentPassword })
          .type(InputType.Password)
          .height(46)
          .backgroundColor($r('app.color.bg_input'))
          .borderRadius(12)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .onChange((val: string) => {
            this.currentPassword = val;
          })

        TextInput({ placeholder: '新密码（至少 6 位）', text: this.newPassword })
          .type(InputType.Password)
          .height(46)
          .backgroundColor($r('app.color.bg_input'))
          .borderRadius(12)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .onChange((val: string) => {
            this.newPassword = val;
          })

        TextInput({ placeholder: '确认新密码', text: this.confirmPassword })
          .type(InputType.Password)
          .height(46)
          .backgroundColor($r('app.color.bg_input'))
          .borderRadius(12)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .onChange((val: string) => {
            this.confirmPassword = val;
          })

        if (this.errorText.length > 0) {
          Text(this.errorText)
            .fontSize(12)
            .fontColor($r('app.color.semantic_danger_text'))
            .width('100%')
        }

        Button(this.submitting ? '正在保存…' : '确认修改并进入应用')
          .type(ButtonType.Capsule)
          .width('100%')
          .height(46)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .enabled(!this.submitting)
          .onClick(() => {
            this.handleSubmit().catch(() => {});
          })

        Text('退出当前账号')
          .fontSize(13)
          .fontColor($r('app.color.semantic_danger_text'))
          .padding(8)
          .onClick(() => {
            this.store.logout().catch(() => {});
          })
      }
      .width('100%')
      .padding(18)
      .backgroundColor($r('app.color.bg_surface'))
      .borderRadius(20)
      .border({ width: 1, color: $r('app.color.border_subtle') })
    }
    .width('100%')
    .height('100%')
    .padding({
      left: 20,
      right: 20,
      top: this.store.topAvoidVp + 16,
      bottom: this.store.bottomAvoidVp + 16
    })
    .backgroundColor($r('app.color.bg_canvas'))
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
