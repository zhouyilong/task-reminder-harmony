import { common, Want } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import {
  applyMarkdownFormat,
  applySmartNewline,
  MarkdownEditResult,
  MarkdownFormatAction,
  markdownToCopyText
} from '../../common/markdown';
import {
  ChecklistProgress,
  extractChecklistProgress,
  resolveDisplayStickyColor,
  toggleChecklistItemAt
} from '../../common/normalize';
import { MarkdownRenderer } from '../../components/MarkdownRenderer';
import { MarkdownToolbar } from '../../components/MarkdownToolbar';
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
  @Local isEditing: boolean = false;
  @Local selectionStart: number = 0;
  @Local selectionEnd: number = 0;

  private isNewSticky: boolean = false;
  private currentTaskId: string = '';
  private contentController: TextAreaController = new TextAreaController();

  aboutToAppear(): void {
    this.currentTaskId = this.taskId;
    if (this.taskId.length === 0) {
      this.isNewSticky = true;
      this.titleInput = '';
      this.contentInput = '';
      this.colorValue = 'green';
      this.isEditing = true;
    } else {
      const row: SyncTaskRow | null = this.store.getTaskById(this.taskId);
      if (row !== null) {
        this.titleInput = row.description;
        this.contentInput = row.stickyContent;
        this.colorValue = row.stickyColor;
        this.isEditing = row.stickyContent.trim().length === 0;
      } else {
        this.isEditing = true;
      }
    }
    this.selectionStart = this.contentInput.length;
    this.selectionEnd = this.contentInput.length;
  }

  aboutToDisappear(): void {
    if (this.dirty) {
      this.saveNow(true).catch(() => {});
    }
  }

  private getTheme(): StickyColorTheme {
    return getStickyColorTheme(this.colorValue);
  }

  private getChecklist(): ChecklistProgress | null {
    return extractChecklistProgress(this.contentInput);
  }

  private getChecklistPercent(): string {
    const progress = this.getChecklist();
    if (progress === null || progress.total <= 0) {
      return '0%';
    }
    return `${Math.round((progress.completed / progress.total) * 100)}%`;
  }

  private async saveNow(silent: boolean = false): Promise<void> {
    if (this.isNewSticky) {
      if (this.titleInput.trim().length === 0 && this.contentInput.trim().length === 0) {
        return;
      }
      const created = await this.store.createSticky(this.titleInput, this.contentInput, this.colorValue);
      this.currentTaskId = created.id;
      this.isNewSticky = false;
      this.dirty = false;
      if (!silent) {
        this.store.showToast('已保存新建便签');
      }
      return;
    }
    if (this.currentTaskId.length > 0) {
      await this.store.saveSticky(this.currentTaskId, this.titleInput, this.contentInput, this.colorValue);
      this.dirty = false;
      if (!silent) {
        this.store.showToast('便签已保存并同步');
      }
    }
  }

  private copyNoteText(): void {
    const title = this.titleInput.trim();
    const body = markdownToCopyText(this.contentInput);
    const full = title.length > 0 && body.length > 0
      ? `${title}\n${body}`
      : (title.length > 0 ? title : body);
    if (full.length === 0) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, full);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.store.showToast('已复制便签内容');
      }).catch(() => {});
    } catch (error) {
      this.store.showToast('复制失败');
    }
  }

  private openSafeExternalLink(url: string): void {
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    const abilityContext = hostContext as common.UIAbilityContext;
    const want: Want = {
      action: 'ohos.want.action.viewData',
      uri: url
    };
    abilityContext.startAbility(want).catch(() => {
      this.store.showToast('无法拉起系统浏览器');
    });
  }

  private switchMode(editing: boolean): void {
    if (this.isEditing === editing) {
      return;
    }
    if (!editing) {
      this.contentController.stopEditing();
      if (this.dirty) {
        this.saveNow(true).catch(() => {});
      }
    } else {
      this.selectionStart = this.contentInput.length;
      this.selectionEnd = this.contentInput.length;
    }
    this.isEditing = editing;
  }

  private handleToggleChecklist(checklistIndex: number): void {
    const updated = toggleChecklistItemAt(this.contentInput, checklistIndex);
    if (updated === this.contentInput) {
      return;
    }
    this.contentInput = updated;
    this.dirty = true;
    this.saveNow(true).catch(() => {
      this.store.showToast('保存清单状态失败');
    });
  }

  private applyEditResult(result: MarkdownEditResult): void {
    this.contentInput = result.text;
    this.selectionStart = result.selectionStart;
    this.selectionEnd = result.selectionEnd;
    this.dirty = true;
    const targetStart = result.selectionStart;
    const targetEnd = result.selectionEnd;
    setTimeout(() => {
      try {
        if (targetStart === targetEnd) {
          this.contentController.caretPosition(targetStart);
        } else {
          this.contentController.setTextSelection(targetStart, targetEnd);
        }
      } catch (err) {
        // 忽略组件卸载或未聚焦时的选区更新异常
      }
    }, 20);
  }

  private handleFormatAction(action: MarkdownFormatAction): void {
    const result = applyMarkdownFormat(this.contentInput, this.selectionStart, this.selectionEnd, action);
    this.applyEditResult(result);
  }

  private handleWillInsert(info: InsertValue): boolean {
    if (info.insertValue === '\n' && this.selectionStart === this.selectionEnd) {
      const smart = applySmartNewline(this.contentInput, info.insertOffset);
      if (smart !== null) {
        this.applyEditResult(smart);
        return false;
      }
    }
    return true;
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
        Row({ space: 8 }) {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .padding({ right: 6, top: 6, bottom: 6 })
            .onClick(() => {
              if (this.dirty) {
                this.saveNow(true).finally(() => {
                  this.navPathStack.pop();
                });
              } else {
                this.navPathStack.pop();
              }
            })

          Blank()

          // 预览 / 编辑模式切换器
          Row({ space: 2 }) {
            Text('预览')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(!this.isEditing ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
              .backgroundColor(!this.isEditing ? $r('app.color.brand_primary') : Color.Transparent)
              .padding({ left: 11, right: 11, top: 5, bottom: 5 })
              .borderRadius(999)
              .onClick(() => {
                this.switchMode(false);
              })

            Text('编辑')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.isEditing ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
              .backgroundColor(this.isEditing ? $r('app.color.brand_primary') : Color.Transparent)
              .padding({ left: 11, right: 11, top: 5, bottom: 5 })
              .borderRadius(999)
              .onClick(() => {
                this.switchMode(true);
              })
          }
          .padding(2)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(999)
          .border({ width: 1, color: $r('app.color.border_subtle') })

          Blank()

          Text('复制')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
            .padding({ left: 6, right: 6, top: 6, bottom: 6 })
            .onClick(() => {
              this.copyNoteText();
            })

          Text('保存')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.dirty ? $r('app.color.brand_primary') : $r('app.color.text_muted'))
            .padding({ left: 6, top: 6, bottom: 6 })
            .onClick(() => {
              this.saveNow(false).catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })
        .alignItems(VerticalAlign.Center)

        // 6 色切换条与清单进度摘要
        Row({ space: 12 }) {
          Row({ space: 10 }) {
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
                if (!this.isEditing) {
                  this.saveNow(true).catch(() => {});
                }
              })
            }, (theme: StickyColorTheme) => theme.key)
          }

          Blank()

          if (this.getChecklist() !== null) {
            Text(`清单 ${this.getChecklist()?.completed ?? 0}/${this.getChecklist()?.total ?? 0}`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_muted'))
              .backgroundColor($r('app.color.bg_surface'))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(999)
              .border({ width: 1, color: $r('app.color.border_subtle') })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 10 })
        .alignItems(VerticalAlign.Center)

        // 清单完成进度细条
        if (this.getChecklist() !== null) {
          Row() {
            Row()
              .width(this.getChecklistPercent())
              .height(3)
              .borderRadius(2)
              .backgroundColor(this.getTheme().accent)
          }
          .width('100%')
          .height(3)
          .backgroundColor($r('app.color.md_code_bg'))
          .margin({ bottom: 6 })
        }

        if (this.isEditing) {
          // 编辑态：标题输入 + Markdown 源码编辑 + 底部格式工具栏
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
            placeholder: '支持 Markdown：# 标题、**加粗**、- [ ] 清单、代码块与文字颜色…',
            text: this.contentInput,
            controller: this.contentController
          })
            .layoutWeight(1)
            .width('100%')
            .fontSize(15)
            .lineHeight(24)
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_faint'))
            .backgroundColor(Color.Transparent)
            .padding({ left: 16, right: 16, top: 4, bottom: 16 })
            .onTextSelectionChange((start: number, end: number) => {
              this.selectionStart = start;
              this.selectionEnd = end;
            })
            .onWillInsert((info: InsertValue): boolean => this.handleWillInsert(info))
            .onChange((val: string) => {
              if (val !== this.contentInput) {
                this.contentInput = val;
                this.dirty = true;
              }
            })

          MarkdownToolbar({
            bottomPadding: this.store.bottomAvoidVp,
            onAction: (action: MarkdownFormatAction) => {
              this.handleFormatAction(action);
            }
          })
        } else {
          // 预览/阅读态：完整 Markdown 渲染 + 可交互清单勾选 + 安全外链
          Scroll() {
            Column({ space: 12 }) {
              Text(this.titleInput.trim().length > 0 ? this.titleInput.trim() : '未命名便签')
                .fontSize(21)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
                .width('100%')
                .onClick(() => {
                  this.switchMode(true);
                })

              Divider()
                .color(this.getTheme().border)

              MarkdownRenderer({
                content: this.contentInput,
                compact: false,
                interactiveChecklist: true,
                accentColor: this.getTheme().accent,
                emptyPlaceholder: '点击上方「编辑」记录 Markdown 内容…',
                onToggleChecklist: (checklistIndex: number) => {
                  this.handleToggleChecklist(checklistIndex);
                },
                onOpenLink: (url: string) => {
                  this.openSafeExternalLink(url);
                }
              })

              // 底部空白点击区域，点击可快速进入编辑
              Row() {
                Text('点击此处或顶部「编辑」继续修改')
                  .fontSize(12)
                  .fontColor($r('app.color.text_faint'))
              }
              .width('100%')
              .padding({ top: 24, bottom: this.store.bottomAvoidVp + 32 })
              .justifyContent(FlexAlign.Center)
              .onClick(() => {
                this.switchMode(true);
              })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 6 })
            .alignItems(HorizontalAlign.Start)
            .justifyContent(FlexAlign.Start)
          }
          .layoutWeight(1)
          .width('100%')
          .align(Alignment.TopStart)
          .scrollBar(BarState.Off)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.getTheme().bg)
      .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
    .hideTitleBar(true)
  }
}
