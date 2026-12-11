import { pasteboard } from '@kit.BasicServicesKit';
import {
  clampPasswordLength,
  DEFAULT_PASSWORD_OPTIONS,
  generatePassword,
  MAX_PASSWORD_LENGTH,
  MIN_PASSWORD_LENGTH,
  passwordCharsets,
  PasswordOptions,
  PasswordStrength,
  passwordStrength
} from '../../../common/workbenchApps/passwordGen';
import { secureRandomInt } from '../../../common/workbenchApps/randomPick';
import { AppStore } from '../../../stores/AppStore';

const APP_KEY = 'password-gen';

@ComponentV2
export struct PasswordGenAppView {
  @Local store: AppStore = AppStore.obtain();
  @Local pwLength: number = DEFAULT_PASSWORD_OPTIONS.length;
  @Local lower: boolean = DEFAULT_PASSWORD_OPTIONS.lower;
  @Local upper: boolean = DEFAULT_PASSWORD_OPTIONS.upper;
  @Local digits: boolean = DEFAULT_PASSWORD_OPTIONS.digits;
  @Local symbols: boolean = DEFAULT_PASSWORD_OPTIONS.symbols;
  @Local excludeAmbiguous: boolean = DEFAULT_PASSWORD_OPTIONS.excludeAmbiguous;
  @Local passwords: string[] = [];

  aboutToAppear(): void {
    const raw = this.store.getWorkbenchAppState(APP_KEY, 'options', '');
    if (raw.length > 0) {
      try {
        const parsed = JSON.parse(raw) as Partial<PasswordOptions> | null;
        if (parsed !== null && typeof parsed === 'object') {
          if (typeof parsed.length === 'number') {
            this.pwLength = clampPasswordLength(parsed.length);
          }
          if (typeof parsed.lower === 'boolean') {
            this.lower = parsed.lower;
          }
          if (typeof parsed.upper === 'boolean') {
            this.upper = parsed.upper;
          }
          if (typeof parsed.digits === 'boolean') {
            this.digits = parsed.digits;
          }
          if (typeof parsed.symbols === 'boolean') {
            this.symbols = parsed.symbols;
          }
          if (typeof parsed.excludeAmbiguous === 'boolean') {
            this.excludeAmbiguous = parsed.excludeAmbiguous;
          }
        }
      } catch {
        // 使用默认选项
      }
    }
    this.regenerate();
  }

  private currentOptions(): PasswordOptions {
    return {
      length: this.pwLength,
      lower: this.lower,
      upper: this.upper,
      digits: this.digits,
      symbols: this.symbols,
      excludeAmbiguous: this.excludeAmbiguous
    };
  }

  private saveOptionsAndRegenerate(): void {
    const opts = this.currentOptions();
    this.store.setWorkbenchAppState(APP_KEY, 'options', JSON.stringify(opts));
    this.regenerate();
  }

  private regenerate(): void {
    const opts = this.currentOptions();
    if (passwordCharsets(opts).length === 0) {
      this.passwords = [];
      return;
    }
    const list: string[] = [];
    for (let i = 0; i < 5; i++) {
      const generated = generatePassword(opts, secureRandomInt);
      if (generated !== null) {
        list.push(generated);
      }
    }
    this.passwords = list;
  }

  private isValid(): boolean {
    return passwordCharsets(this.currentOptions()).length > 0;
  }

  private getStrength(): PasswordStrength {
    return passwordStrength(this.currentOptions());
  }

  private getStrengthColor(level: number): Resource {
    if (level <= 1) {
      return $r('app.color.semantic_danger_text');
    }
    if (level === 2) {
      return $r('app.color.semantic_warning_text');
    }
    return $r('app.color.semantic_success_text');
  }

  private copyPassword(value: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.store.showToast('已复制密码，请妥善保管');
      }).catch(() => {
        this.store.showToast('复制失败');
      });
    } catch {
      this.store.showToast('复制失败');
    }
  }

  @Builder
  private buildOptionChip(label: string, checked: boolean, onToggle: () => void) {
    Text(checked ? `${label} ✓` : label)
      .fontSize(12)
      .fontWeight(checked ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(checked ? $r('app.color.brand_text') : $r('app.color.text_muted'))
      .backgroundColor(checked ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
      .border({ width: 1, color: checked ? $r('app.color.brand_border') : Color.Transparent })
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .borderRadius(999)
      .margin({ right: 8, bottom: 8 })
      .onClick(() => {
        onToggle();
      })
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        // 选项设置卡片
        Column({ space: 12 }) {
          Row() {
            Text(`长度 ${this.pwLength}`)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_title'))
            Blank()
            Row({ space: 4 }) {
              Text('强度：')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
              Text(this.getStrength().label)
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.getStrengthColor(this.getStrength().level))
              Text(`（约 ${this.getStrength().bits} 位）`)
                .fontSize(12)
                .fontColor($r('app.color.text_faint'))
            }
          }
          .width('100%')

          Slider({
            value: this.pwLength,
            min: MIN_PASSWORD_LENGTH,
            max: MAX_PASSWORD_LENGTH,
            step: 1,
            style: SliderStyle.OutSet
          })
            .selectedColor($r('app.color.brand_primary'))
            .trackColor($r('app.color.bg_muted'))
            .onChange((value: number) => {
              const next = clampPasswordLength(value);
              if (next !== this.pwLength) {
                this.pwLength = next;
                this.saveOptionsAndRegenerate();
              }
            })

          Flex({ wrap: FlexWrap.Wrap }) {
            this.buildOptionChip('小写字母', this.lower, () => {
              this.lower = !this.lower;
              this.saveOptionsAndRegenerate();
            });
            this.buildOptionChip('大写字母', this.upper, () => {
              this.upper = !this.upper;
              this.saveOptionsAndRegenerate();
            });
            this.buildOptionChip('数字', this.digits, () => {
              this.digits = !this.digits;
              this.saveOptionsAndRegenerate();
            });
            this.buildOptionChip('符号', this.symbols, () => {
              this.symbols = !this.symbols;
              this.saveOptionsAndRegenerate();
            });
            this.buildOptionChip('排除易混（Il1O0o）', this.excludeAmbiguous, () => {
              this.excludeAmbiguous = !this.excludeAmbiguous;
              this.saveOptionsAndRegenerate();
            });
          }
          .width('100%')

          Button('重新生成')
            .type(ButtonType.Capsule)
            .width('100%')
            .height(40)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .enabled(this.isValid())
            .opacity(this.isValid() ? 1 : 0.45)
            .onClick(() => {
              this.regenerate();
            })
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(16)
        .border({ width: 1, color: $r('app.color.border_subtle') })

        // 结果卡片
        Column({ space: 10 }) {
          Text('生成结果（点击复制，不会保存）')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_muted'))
            .width('100%')

          if (!this.isValid()) {
            Text('至少选择一种字符集')
              .fontSize(13)
              .fontColor($r('app.color.semantic_danger_text'))
              .width('100%')
              .padding({ top: 12, bottom: 12 })
          } else {
            ForEach(this.passwords, (item: string, index: number) => {
              Row({ space: 10 }) {
                Text(item)
                  .fontSize(14)
                  .fontFamily('monospace')
                  .fontColor($r('app.color.text_title'))
                  .layoutWeight(1)
                Text('复制')
                  .fontSize(12)
                  .fontColor($r('app.color.brand_text'))
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 12, bottom: 12 })
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .alignItems(VerticalAlign.Center)
              .onClick(() => {
                this.copyPassword(item);
              })
            }, (item: string, index: number) => `${index}-${item}`)
          }
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(16)
        .border({ width: 1, color: $r('app.color.border_subtle') })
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
