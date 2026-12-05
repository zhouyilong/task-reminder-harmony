import { ChecklistProgress, extractChecklistProgress, tagsFromDb } from '../common/normalize';
import { formatRelativeBusinessTime } from '../common/time';
import { SyncTaskRow } from '../models/syncModels';
import { MarkdownRenderer } from './MarkdownRenderer';
import { getStickyColorTheme, StickyColorTheme } from './StickyColorPalette';

@ComponentV2
export struct StickyNoteCard {
  @Require @Param task: SyncTaskRow;
  @Event onOpenSticky: (task: SyncTaskRow) => void = () => {};

  private getTheme(): StickyColorTheme {
    return getStickyColorTheme(this.task.stickyColor);
  }

  private getChecklist(): ChecklistProgress {
    const progress: ChecklistProgress | null = extractChecklistProgress(this.task.stickyContent);
    if (progress === null) {
      return { completed: 0, total: 0 };
    }
    return progress;
  }

  private getChecklistPercent(): string {
    const progress = this.getChecklist();
    if (progress.total <= 0) {
      return '0%';
    }
    const pct = Math.round((progress.completed / progress.total) * 100);
    return `${pct}%`;
  }

  private getTimeFooter(): string {
    const target = this.task.dueAt ?? this.task.reminderTime;
    if (target !== null && target.length > 0) {
      return formatRelativeBusinessTime(target);
    }
    if (this.task.updatedAt !== null && this.task.updatedAt.length > 0) {
      return formatRelativeBusinessTime(this.task.updatedAt);
    }
    return '';
  }

  build() {
    Column() {
      // 顶部 3vp 语义色强调条
      Row()
        .width('100%')
        .height(3)
        .backgroundColor(this.getTheme().accent)

      Column({ space: 8 }) {
        Text(this.task.description.length > 0 ? this.task.description : '未命名便签')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        MarkdownRenderer({
          content: this.task.stickyContent,
          compact: true,
          maxPreviewBlocks: 5,
          interactiveChecklist: false,
          accentColor: this.getTheme().accent,
          emptyPlaceholder: '点击记录便签内容…'
        })

        if (this.getChecklist().total > 0) {
          Column({ space: 4 }) {
            Row() {
              Row()
                .width(this.getChecklistPercent())
                .height(3)
                .borderRadius(2)
                .backgroundColor(this.getTheme().accent)
            }
            .width('100%')
            .height(3)
            .borderRadius(2)
            .backgroundColor($r('app.color.md_code_bg'))
          }
          .width('100%')
        }

        Row({ space: 6 }) {
          if (this.getChecklist().total > 0) {
            Text(`清单 ${this.getChecklist().completed}/${this.getChecklist().total}`)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_muted'))
          }

          if (this.getTimeFooter().length > 0) {
            Text(this.getTimeFooter())
              .fontSize(11)
              .fontColor(this.task.reminderTime !== null ? $r('app.color.brand_text') : $r('app.color.text_faint'))
              .backgroundColor(this.task.reminderTime !== null ? $r('app.color.brand_soft') : Color.Transparent)
              .padding(this.task.reminderTime !== null
                ? { left: 7, right: 7, top: 2, bottom: 2 }
                : { left: 0, right: 0, top: 0, bottom: 0 })
              .borderRadius(999)
          }
        }
        .width('100%')
        .justifyContent(FlexAlign.SpaceBetween)
        .alignItems(VerticalAlign.Center)

        if (tagsFromDb(this.task.tags).length > 0) {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(tagsFromDb(this.task.tags).slice(0, 3), (tag: string) => {
              Text(`#${tag}`)
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
                .backgroundColor($r('app.color.bg_surface'))
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .borderRadius(999)
                .margin({ right: 4, top: 2 })
            }, (tag: string) => tag)
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding(12)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .backgroundColor(this.getTheme().bg)
    .borderRadius(16)
    .clip(true)
    .border({
      width: 1,
      color: this.getTheme().border
    })
    .shadow({
      radius: 6,
      color: $r('app.color.shadow_card'),
      offsetX: 0,
      offsetY: 2
    })
    .onClick(() => {
      this.onOpenSticky(this.task);
    })
  }
}
