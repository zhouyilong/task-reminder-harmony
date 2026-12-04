import { ChecklistProgress, extractChecklistProgress, markdownToPlainText, tagsFromDb } from '../common/normalize';
import { formatRelativeBusinessTime } from '../common/time';
import { SyncTaskRow } from '../models/syncModels';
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

  private getPreviewText(): string {
    const plain = markdownToPlainText(this.task.stickyContent);
    if (plain.length === 0) {
      return '点击记录便签内容…';
    }
    return plain;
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

        Text(this.getPreviewText())
          .fontSize(13)
          .lineHeight(19)
          .fontColor(this.task.stickyContent.trim().length > 0
            ? $r('app.color.text_primary')
            : $r('app.color.text_faint'))
          .maxLines(6)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Row({ space: 6 }) {
          if (this.getChecklist().total > 0) {
            Text(`进度 ${this.getChecklist().completed}/${this.getChecklist().total}`)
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
