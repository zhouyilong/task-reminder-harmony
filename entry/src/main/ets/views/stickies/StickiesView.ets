import { resolveDisplayStickyColor } from '../../common/normalize';
import { STICKY_COLOR_THEMES, StickyColorTheme } from '../../components/StickyColorPalette';
import { StickyNoteCard } from '../../components/StickyNoteCard';
import { TaskStatus } from '../../models/kinds';
import { SyncTaskRow } from '../../models/syncModels';
import { AppStore, RouteParamId } from '../../stores/AppStore';

@ComponentV2
export struct StickiesView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();
  @Local selectedColor: string = 'all';

  private getStickyTasks(): SyncTaskRow[] {
    const result: SyncTaskRow[] = [];
    for (let i = 0; i < this.store.tasks.length; i++) {
      const task = this.store.tasks[i];
      if (task.status === TaskStatus.COMPLETED) {
        continue;
      }
      if (task.stickyContent.trim().length > 0 || task.stickyColor.length > 0) {
        if (this.selectedColor === 'all' || resolveDisplayStickyColor(task.stickyColor) === this.selectedColor) {
          result.push(task);
        }
      }
    }
    return result;
  }

  private getColumnItems(colIndex: number): SyncTaskRow[] {
    const all = this.getStickyTasks();
    const result: SyncTaskRow[] = [];
    for (let i = 0; i < all.length; i++) {
      if (i % 2 === colIndex) {
        result.push(all[i]);
      }
    }
    return result;
  }

  build() {
    Column() {
      // 顶部栏
      Row() {
        Column({ space: 2 }) {
          Text('便签')
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Text(`云端同步 · 共 ${this.getStickyTasks().length} 张`)
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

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
      .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })

      // 6 色筛选条
      Scroll() {
        Row({ space: 8 }) {
          Text('全部')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.selectedColor === 'all'
              ? $r('app.color.text_on_brand')
              : $r('app.color.text_primary'))
            .backgroundColor(this.selectedColor === 'all'
              ? $r('app.color.brand_primary')
              : $r('app.color.bg_surface'))
            .padding({ left: 14, right: 14, top: 6, bottom: 6 })
            .borderRadius(999)
            .border({
              width: 1,
              color: this.selectedColor === 'all' ? $r('app.color.brand_primary') : $r('app.color.border_subtle')
            })
            .onClick(() => {
              this.selectedColor = 'all';
            })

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
              this.selectedColor = theme.key;
            })
          }, (theme: StickyColorTheme) => theme.key)
        }
        .padding({ left: 16, right: 16 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .margin({ bottom: 12 })

      if (this.getStickyTasks().length === 0) {
        Column({ space: 10 }) {
          Text('暂无云端便签')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Text('点击右下角 + 新建一张便签，将自动与桌面端同步')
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
              ForEach(this.getColumnItems(0), (task: SyncTaskRow) => {
                StickyNoteCard({
                  task: task,
                  onOpenSticky: (t: SyncTaskRow) => {
                    const param: RouteParamId = { id: t.id };
                    this.navPathStack.pushPathByName('StickyDetailPage', param);
                  }
                })
              }, (task: SyncTaskRow) => `${task.id}:${task.updatedAt ?? ''}:${task.stickyColor}:${task.stickyContent.length}:${task.description}`)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            // 右列
            Column({ space: 12 }) {
              ForEach(this.getColumnItems(1), (task: SyncTaskRow) => {
                StickyNoteCard({
                  task: task,
                  onOpenSticky: (t: SyncTaskRow) => {
                    const param: RouteParamId = { id: t.id };
                    this.navPathStack.pushPathByName('StickyDetailPage', param);
                  }
                })
              }, (task: SyncTaskRow) => `${task.id}:${task.updatedAt ?? ''}:${task.stickyColor}:${task.stickyContent.length}:${task.description}`)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
          .padding({ left: 16, right: 16, bottom: 96 })
        }
        .layoutWeight(1)
        .align(Alignment.TopStart)
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
  }
}
