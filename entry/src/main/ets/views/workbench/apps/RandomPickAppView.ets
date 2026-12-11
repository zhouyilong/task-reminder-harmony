import { pasteboard } from '@kit.BasicServicesKit';
import { groupNames, parseNames, pickNames, secureRandomInt } from '../../../common/workbenchApps/randomPick';
import { AppStore } from '../../../stores/AppStore';

const APP_KEY = 'random-pick';

@ComponentV2
export struct RandomPickAppView {
  @Local store: AppStore = AppStore.obtain();
  @Local namesText: string = '';
  @Local mode: string = 'pick';
  @Local countText: string = '1';
  @Local picked: string[] = [];
  @Local groups: string[][] = [];

  aboutToAppear(): void {
    this.namesText = this.store.getWorkbenchAppState(APP_KEY, 'names', '');
    const savedMode = this.store.getWorkbenchAppState(APP_KEY, 'mode', 'pick');
    this.mode = savedMode === 'group' ? 'group' : 'pick';
    const savedCount = this.store.getWorkbenchAppState(APP_KEY, 'count', '1');
    this.countText = /^\d+$/.test(savedCount) && Number(savedCount) >= 1 ? savedCount : '1';
  }

  private getNames(): string[] {
    return parseNames(this.namesText);
  }

  private getParsedCount(): number {
    const num = /^\d+$/.test(this.countText.trim()) ? Number(this.countText.trim()) : 1;
    return Math.max(1, num);
  }

  private stepCount(delta: number): void {
    const maxLimit = Math.max(1, this.getNames().length);
    const next = Math.max(1, Math.min(maxLimit, this.getParsedCount() + delta));
    this.countText = `${next}`;
    this.store.setWorkbenchAppState(APP_KEY, 'count', this.countText);
  }

  private setMode(next: string): void {
    this.mode = next;
    this.store.setWorkbenchAppState(APP_KEY, 'mode', next);
  }

  private draw(): void {
    const names = this.getNames();
    if (names.length === 0) {
      this.store.showToast('请先填写名单');
      return;
    }
    const n = this.getParsedCount();
    if (this.mode === 'pick') {
      this.picked = pickNames(names, n, secureRandomInt);
    } else {
      this.groups = groupNames(names, n, secureRandomInt);
    }
  }

  private getResultText(): string {
    if (this.mode === 'pick') {
      return this.picked.join('、');
    }
    const lines: string[] = [];
    for (let i = 0; i < this.groups.length; i++) {
      lines.push(`第 ${i + 1} 组：${this.groups[i].join('、')}`);
    }
    return lines.join('\n');
  }

  private copyResult(): void {
    const text = this.getResultText();
    if (text.length === 0) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.store.showToast('已复制抽签结果');
      }).catch(() => {
        this.store.showToast('复制失败');
      });
    } catch {
      this.store.showToast('复制失败');
    }
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        // 名单卡片
        Column({ space: 8 }) {
          Row() {
            Text(`名单（${this.getNames().length} 人）`)
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Blank()
            Text('自动保存在本机')
              .fontSize(11)
              .fontColor($r('app.color.text_faint'))
          }
          .width('100%')

          TextArea({ text: this.namesText, placeholder: '每行一个名字，也可用逗号或顿号分隔' })
            .width('100%')
            .height(140)
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.bg_input'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .padding(10)
            .onChange((val: string) => {
              this.namesText = val;
              this.store.setWorkbenchAppState(APP_KEY, 'names', val.slice(0, 20000));
            })
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(16)
        .border({ width: 1, color: $r('app.color.border_subtle') })

        // 抽取/分组控制卡片
        Column({ space: 12 }) {
          Row({ space: 4 }) {
            Text('抽取')
              .fontSize(13)
              .fontWeight(this.mode === 'pick' ? FontWeight.Bold : FontWeight.Medium)
              .fontColor(this.mode === 'pick' ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
              .backgroundColor(this.mode === 'pick' ? $r('app.color.brand_primary') : Color.Transparent)
              .layoutWeight(1)
              .textAlign(TextAlign.Center)
              .padding({ top: 7, bottom: 7 })
              .borderRadius(999)
              .onClick(() => {
                this.setMode('pick');
              })

            Text('随机分组')
              .fontSize(13)
              .fontWeight(this.mode === 'group' ? FontWeight.Bold : FontWeight.Medium)
              .fontColor(this.mode === 'group' ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
              .backgroundColor(this.mode === 'group' ? $r('app.color.brand_primary') : Color.Transparent)
              .layoutWeight(1)
              .textAlign(TextAlign.Center)
              .padding({ top: 7, bottom: 7 })
              .borderRadius(999)
              .onClick(() => {
                this.setMode('group');
              })
          }
          .width('100%')
          .padding(3)
          .backgroundColor($r('app.color.bg_muted'))
          .borderRadius(999)

          Row({ space: 8 }) {
            Text(this.mode === 'pick' ? '抽取人数' : '分成几组')
              .fontSize(14)
              .fontColor($r('app.color.text_title'))
              .layoutWeight(1)

            Button('-')
              .type(ButtonType.Normal)
              .width(34)
              .height(34)
              .fontSize(16)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .borderRadius(10)
              .onClick(() => {
                this.stepCount(-1);
              })

            TextInput({ text: this.countText, placeholder: '1' })
              .type(InputType.Number)
              .width(68)
              .height(34)
              .fontSize(14)
              .textAlign(TextAlign.Center)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(10)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onChange((val: string) => {
                this.countText = val;
                if (/^\d+$/.test(val.trim()) && Number(val.trim()) >= 1) {
                  this.store.setWorkbenchAppState(APP_KEY, 'count', val.trim());
                }
              })

            Button('+')
              .type(ButtonType.Normal)
              .width(34)
              .height(34)
              .fontSize(16)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .borderRadius(10)
              .onClick(() => {
                this.stepCount(1);
              })
          }
          .width('100%')

          Row({ space: 10 }) {
            Button(this.mode === 'pick' ? '开始抽取' : '开始分组')
              .type(ButtonType.Capsule)
              .layoutWeight(1)
              .height(40)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .enabled(this.getNames().length > 0)
              .opacity(this.getNames().length > 0 ? 1 : 0.45)
              .onClick(() => {
                this.draw();
              })

            Button('复制结果')
              .type(ButtonType.Capsule)
              .height(40)
              .fontSize(13)
              .fontColor($r('app.color.brand_text'))
              .backgroundColor($r('app.color.brand_soft'))
              .padding({ left: 16, right: 16 })
              .enabled(this.getResultText().length > 0)
              .opacity(this.getResultText().length > 0 ? 1 : 0.45)
              .onClick(() => {
                this.copyResult();
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(16)
        .border({ width: 1, color: $r('app.color.border_subtle') })

        // 结果展示
        if (this.mode === 'pick' && this.picked.length > 0) {
          Column({ space: 10 }) {
            Text(`抽中结果（${this.picked.length} 人）`)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_muted'))
              .width('100%')

            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.picked, (name: string, index: number) => {
                Text(`${index + 1}. ${name}`)
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.brand_text'))
                  .backgroundColor($r('app.color.brand_soft'))
                  .border({ width: 1, color: $r('app.color.brand_border') })
                  .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                  .borderRadius(12)
                  .margin({ right: 8, bottom: 8 })
              }, (name: string, index: number) => `${index}-${name}`)
            }
            .width('100%')
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(16)
          .border({ width: 1, color: $r('app.color.border_subtle') })
        } else if (this.mode === 'group' && this.groups.length > 0) {
          Column({ space: 10 }) {
            Text(`分组结果（共 ${this.groups.length} 组）`)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_muted'))
              .width('100%')

            ForEach(this.groups, (group: string[], index: number) => {
              Column({ space: 4 }) {
                Text(`第 ${index + 1} 组（${group.length} 人）`)
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.brand_text'))
                Text(group.join('、'))
                  .fontSize(14)
                  .fontColor($r('app.color.text_title'))
                  .lineHeight(20)
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.bg_muted'))
              .borderRadius(12)
              .alignItems(HorizontalAlign.Start)
            }, (group: string[], index: number) => `${index}-${group.join(',')}`)
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(16)
          .border({ width: 1, color: $r('app.color.border_subtle') })
        }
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
