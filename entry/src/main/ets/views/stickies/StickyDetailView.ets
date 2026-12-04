import { pasteboard } from '@kit.BasicServicesKit';
import { markdownToPlainText, resolveDisplayStickyColor } from '../../common/normalize';
import { getStickyColorTheme, STICKY_COLOR_THEMES, StickyColorTheme } from '../../components/StickyColorPalette';
import { SyncTaskRow } from '../../models/syncModels';
import { AppStore } from '../../stores/AppStore';

@ComponentV2
export struct StickyDetailView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Require @Param taskId: string;
  @Local store: AppStore = AppStore.obtain();

  @Local titleInput: string = '';
  @Local contentInput: string = '';
  @Local colorValue: string = '';
  @Local dirty: boolean = false;
  private isNewSticky: boolean = false;
  private currentTaskId: string = '';

  aboutToAppear(): void {
    this.currentTaskId = this.taskId;
    if (this.taskId.length === 0) {
      this.isNewSticky = true;
      this.titleInput = '';
      this.contentInput = '';
      this.colorValue = 'green';
    } else {
      const row: SyncTaskRow | null = this.store.getTaskById(this.taskId);
      if (row !== null) {
        this.titleInput = row.description;
        this.contentInput = row.stickyContent;
        this.colorValue = row.stickyColor;
      }
    }
  }

  aboutToDisappear(): void {
    if (this.dirty) {
      this.saveNow().catch(() => {});
    }
  }

  private getTheme(): StickyColorTheme {
    return getStickyColorTheme(this.colorValue);
  }

  private async saveNow(): Promise<void> {
    if (this.isNewSticky) {
      if (this.titleInput.trim().length === 0 && this.contentInput.trim().length === 0) {
        return;
      }
      const created = await this.store.createSticky(this.titleInput, this.contentInput, this.colorValue);
      this.currentTaskId = created.id;
      this.isNewSticky = false;
      this.dirty = false;
      this.store.showToast('已保存新建便签');
      return;
    }
    if (this.currentTaskId.length > 0) {
      await this.store.saveSticky(this.currentTaskId, this.titleInput, this.contentInput, this.colorValue);
      this.dirty = false;
      this.store.showToast('便签已保存并同步');
    }
  }

  private copyPlainText(): void {
    const plain = `${this.titleInput.trim()}\n${markdownToPlainText(this.contentInput)}`.trim();
    if (plain.length === 0) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, plain);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.store.showToast('已复制纯文本内容');
      }).catch(() => {});
    } catch (error) {
      this.store.showToast('复制失败');
    }
  }

  build() {
    NavDestination() {
      Column() {
        // 顶部强调条
        Row()
          .width('100%')
          .height(3)
          .backgroundColor(this.getTheme().accent)

        // 顶部导航栏
        Row({ space: 10 }) {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .padding({ right: 8, top: 6, bottom: 6 })
            .onClick(() => {
              this.saveNow().finally(() => {
                this.navPathStack.pop();
              });
            })

          Blank()

          Text('复制')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
            .padding({ left: 8, right: 8, top: 6, bottom: 6 })
            .onClick(() => {
              this.copyPlainText();
            })

          Text('保存')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_primary'))
            .padding({ left: 8, top: 6, bottom: 6 })
            .onClick(() => {
              this.saveNow().catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })

        // 6 色切换条
        Row({ space: 12 }) {
          ForEach(STICKY_COLOR_THEMES, (theme: StickyColorTheme) => {
            Stack({ alignContent: Alignment.Center }) {
              Circle()
                .width(24)
                .height(24)
                .fill(theme.accent)
              if (resolveDisplayStickyColor(this.colorValue) === theme.key) {
                Text('✓')
                  .fontSize(12)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_on_brand'))
              }
            }
            .onClick(() => {
              this.colorValue = theme.key;
              this.dirty = true;
            })
          }, (theme: StickyColorTheme) => theme.key)
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 12 })

        // 标题与正文编辑
        TextInput({ placeholder: '便签标题', text: this.titleInput })
          .width('100%')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .placeholderColor($r('app.color.text_faint'))
          .backgroundColor(Color.Transparent)
          .padding({ left: 16, right: 16, top: 4, bottom: 8 })
          .onChange((val: string) => {
            this.titleInput = val;
            this.dirty = true;
          })

        Divider()
          .color(this.getTheme().border)
          .margin({ left: 16, right: 16, bottom: 8 })

        TextArea({
          placeholder: '记录想法或 Markdown 清单（支持 - [ ] 待办项）…',
          text: this.contentInput
        })
          .layoutWeight(1)
          .width('100%')
          .fontSize(15)
          .lineHeight(23)
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_faint'))
          .backgroundColor(Color.Transparent)
          .padding({ left: 16, right: 16, bottom: this.store.bottomAvoidVp + 16 })
          .onChange((val: string) => {
            this.contentInput = val;
            this.dirty = true;
          })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.getTheme().bg)
      .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
    .hideTitleBar(true)
  }
}
