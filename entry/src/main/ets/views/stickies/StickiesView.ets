import { resolveDisplayStickyColor } from '../../common/normalize';
import { STICKY_COLOR_THEMES, StickyColorTheme } from '../../components/StickyColorPalette';
import { StickyNoteCard } from '../../components/StickyNoteCard';
import { TaskStatus } from '../../models/kinds';
import { isNoteTask, isTodoTask, SyncTaskRow } from '../../models/syncModels';
import { AppStore } from '../../stores/AppStore';
import { StickyRouteParam } from './StickyDetailView';

@ComponentV2
export struct StickiesView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();
  @Local selectedKind: string = 'all';
  @Local selectedColor: string = 'all';
  @Local renderLimit: number = 8;
  private expandTimer: number = -1;

  aboutToAppear(): void {
    // 先渲染首屏卡片保障 Navigation 转场动画满帧，下一帧展开全部便签
    this.expandTimer = setTimeout(() => {
      this.expandTimer = -1;
      this.renderLimit = 10000;
    }, 120);
  }

  aboutToDisappear(): void {
    if (this.expandTimer >= 0) {
      clearTimeout(this.expandTimer);
      this.expandTimer = -1;
    }
  }

  @Computed
  get stickyTasks(): SyncTaskRow[] {
    const result: SyncTaskRow[] = [];
    for (let i = 0; i < this.store.tasks.length; i++) {
      const task = this.store.tasks[i];
      if (task.status === TaskStatus.COMPLETED) {
        continue;
      }
      if (task.stickyContent.trim().length > 0 || task.stickyColor.length > 0 || isNoteTask(task)) {
        if (this.selectedKind === 'notes' && !isNoteTask(task)) {
          continue;
        }
        if (this.selectedKind === 'todos' && !isTodoTask(task)) {
          continue;
        }
        if (this.selectedColor === 'all' || resolveDisplayStickyColor(task.stickyColor) === this.selectedColor) {
          result.push(task);
        }
      }
    }
    return result;
  }

  @Computed
  get leftColumnItems(): SyncTaskRow[] {
    const all = this.stickyTasks;
    const limit = Math.min(all.length, this.renderLimit);
    const result: SyncTaskRow[] = [];
    for (let i = 0; i < limit; i += 2) {
      result.push(all[i]);
    }
    return result;
  }

  @Computed
  get rightColumnItems(): SyncTaskRow[] {
    const all = this.stickyTasks;
    const limit = Math.min(all.length, this.renderLimit);
    const result: SyncTaskRow[] = [];
    for (let i = 1; i < limit; i += 2) {
      result.push(all[i]);
    }
    return result;
  }

  private getEmptyTitle(): string {
    if (this.selectedKind === 'notes') {
      return '暂无记事便签';
    }
    if (this.selectedKind === 'todos') {
      return '暂无待办便签';
    }
    return '暂无云端便签';
  }

  private getEmptyHint(): string {
    if (this.selectedKind === 'notes') {
      return '点击右上角「+ 记事」创建，记事不会进入待办与四象限';
    }
    return '点击右下角 + 新建一张便签，将自动与桌面端同步';
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Column() {
          // 顶部栏
          Row({ space: 8 }) {
            Text('‹ 返回')
              .fontSize(15)
              .fontColor($r('app.color.brand_primary'))
              .padding({ right: 6, top: 6, bottom: 6 })
              .onClick(() => {
                this.navPathStack.pop();
              })

            Column({ space: 2 }) {
              Text('便签')
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
              Text(`云端同步 · 共 ${this.stickyTasks.length} 张`)
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
            }
            .alignItems(HorizontalAlign.Start)

            Blank()

            Button('+ 记事')
              .type(ButtonType.Capsule)
              .height(34)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.semantic_violet_text'))
              .backgroundColor($r('app.color.semantic_violet_soft'))
              .padding({ left: 12, right: 12 })
              .onClick(() => {
                const param: StickyRouteParam = { id: '', isNote: true };
                this.navPathStack.pushPathByName('StickyDetailPage', param);
              })

            Button('搜')
              .type(ButtonType.Circle)
              .width(34)
              .height(34)
              .fontSize(13)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_surface'))
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onClick(() => {
                this.navPathStack.pushPathByName('GlobalSearchPage', null);
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })

          // 类型 + 6 色筛选条
          Scroll() {
            Row({ space: 8 }) {
              Text('全部')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.selectedKind === 'all'
                  ? $r('app.color.text_on_brand')
                  : $r('app.color.text_primary'))
                .backgroundColor(this.selectedKind === 'all'
                  ? $r('app.color.brand_primary')
                  : $r('app.color.bg_surface'))
                .padding({ left: 13, right: 13, top: 6, bottom: 6 })
                .borderRadius(999)
                .border({
                  width: 1,
                  color: this.selectedKind === 'all' ? $r('app.color.brand_primary') : $r('app.color.border_subtle')
                })
                .onClick(() => {
                  this.selectedKind = 'all';
                })

              Text('记事')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.selectedKind === 'notes'
                  ? $r('app.color.text_on_brand')
                  : $r('app.color.semantic_violet_text'))
                .backgroundColor(this.selectedKind === 'notes'
                  ? $r('app.color.semantic_violet')
                  : $r('app.color.semantic_violet_soft'))
                .padding({ left: 13, right: 13, top: 6, bottom: 6 })
                .borderRadius(999)
                .border({
                  width: 1,
                  color: this.selectedKind === 'notes' ? $r('app.color.semantic_violet') : $r('app.color.border_subtle')
                })
                .onClick(() => {
                  this.selectedKind = this.selectedKind === 'notes' ? 'all' : 'notes';
                })

              Text('待办便签')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.selectedKind === 'todos'
                  ? $r('app.color.text_on_brand')
                  : $r('app.color.text_primary'))
                .backgroundColor(this.selectedKind === 'todos'
                  ? $r('app.color.brand_primary')
                  : $r('app.color.bg_surface'))
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(999)
                .border({
                  width: 1,
                  color: this.selectedKind === 'todos' ? $r('app.color.brand_primary') : $r('app.color.border_subtle')
                })
                .onClick(() => {
                  this.selectedKind = this.selectedKind === 'todos' ? 'all' : 'todos';
                })

              Row()
                .width(1)
                .height(16)
                .backgroundColor($r('app.color.border_subtle'))

              ForEach(STICKY_COLOR_THEMES, (theme: StickyColorTheme) => {
                Row({ space: 6 }) {
                  Circle()
                    .width(8)
                    .height(8)
                    .fill(theme.accent)
                  Text(theme.label)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.selectedColor === theme.key
                      ? $r('app.color.brand_text')
                      : $r('app.color.text_primary'))
                }
                .padding({ left: 11, right: 12, top: 6, bottom: 6 })
                .backgroundColor(this.selectedColor === theme.key
                  ? $r('app.color.brand_soft')
                  : $r('app.color.bg_surface'))
                .borderRadius(999)
                .border({
                  width: 1,
                  color: this.selectedColor === theme.key
                    ? $r('app.color.brand_primary')
                    : $r('app.color.border_subtle')
                })
                .onClick(() => {
                  this.selectedColor = this.selectedColor === theme.key ? 'all' : theme.key;
                })
              }, (theme: StickyColorTheme) => theme.key)
            }
            .padding({ left: 16, right: 16 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
          .margin({ bottom: 12 })

          if (this.stickyTasks.length === 0) {
            Column({ space: 10 }) {
              Text(this.getEmptyTitle())
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Text(this.getEmptyHint())
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
            }
            .width('100%')
            .padding({ top: 64 })
            .alignItems(HorizontalAlign.Center)
          } else {
            Scroll() {
              Row({ space: 12 }) {
                // 左列
                Column({ space: 12 }) {
                  ForEach(this.leftColumnItems, (task: SyncTaskRow) => {
                    StickyNoteCard({
                      task: task,
                      onOpenSticky: (t: SyncTaskRow) => {
                        const param: StickyRouteParam = { id: t.id };
                        this.navPathStack.pushPathByName('StickyDetailPage', param);
                      }
                    })
                  }, (task: SyncTaskRow) =>
                    `${task.id}:${task.updatedAt ?? ''}:${task.status}`)
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                // 右列
                Column({ space: 12 }) {
                  ForEach(this.rightColumnItems, (task: SyncTaskRow) => {
                    StickyNoteCard({
                      task: task,
                      onOpenSticky: (t: SyncTaskRow) => {
                        const param: StickyRouteParam = { id: t.id };
                        this.navPathStack.pushPathByName('StickyDetailPage', param);
                      }
                    })
                  }, (task: SyncTaskRow) =>
                    `${task.id}:${task.updatedAt ?? ''}:${task.status}`)
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
              .padding({ left: 16, right: 16, bottom: this.store.bottomAvoidVp + 88 })
            }
            .layoutWeight(1)
            .align(Alignment.TopStart)
            .scrollBar(BarState.Off)
          }
        }
        .width('100%')
        .height('100%')

        // 页面内新建便签悬浮按钮
        Button('+')
          .type(ButtonType.Circle)
          .width(54)
          .height(54)
          .fontSize(28)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .shadow({
            radius: 16,
            color: $r('app.color.shadow_float'),
            offsetX: 0,
            offsetY: 6
          })
          .margin({ right: 18, bottom: this.store.bottomAvoidVp + 20 })
          .onClick(() => {
            const param: StickyRouteParam = { id: '' };
            this.navPathStack.pushPathByName('StickyDetailPage', param);
          })
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
      .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
    .hideTitleBar(true)
  }
}
