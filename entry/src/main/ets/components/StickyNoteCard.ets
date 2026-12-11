import { ChecklistProgress, extractChecklistProgress, tagsFromDb } from '../common/normalize';
import { formatRelativeBusinessTime, isOverdue } from '../common/time';
import { isNoteTask, SyncTaskRow } from '../models/syncModels';
import { MarkdownRenderer } from './MarkdownRenderer';
import { getStickyColorTheme, StickyColorTheme } from './StickyColorPalette';

@ComponentV2
export struct StickyNoteCard {
  @Require @Param task: SyncTaskRow;
  @Event onOpenSticky: (task: SyncTaskRow) => void = () => {};

  @Computed
  get theme(): StickyColorTheme {
    return getStickyColorTheme(this.task.stickyColor);
  }

  @Computed
  get checklist(): ChecklistProgress {
    const progress: ChecklistProgress | null = extractChecklistProgress(this.task.stickyContent);
    if (progress === null) {
      return { completed: 0, total: 0 };
    }
    return progress;
  }

  @Computed
  get checklistPercent(): string {
    const progress = this.checklist;
    if (progress.total <= 0) {
      return '0%';
    }
    const pct = Math.round((progress.completed / progress.total) * 100);
    return `${pct}%`;
  }

  @Computed
  get dueLabel(): string {
    if (this.task.dueAt !== null && this.task.dueAt.length > 0) {
      return `截止 ${formatRelativeBusinessTime(this.task.dueAt)}`;
    }
    return '';
  }

  @Computed
  get dueOverdue(): boolean {
    return this.task.dueAt !== null && this.task.dueAt.length > 0 && isOverdue(this.task.dueAt);
  }

  @Computed
  get reminderOrUpdatedFooter(): string {
    if (this.task.reminderTime !== null && this.task.reminderTime.length > 0 &&
      this.task.reminderTime !== this.task.dueAt) {
      return `提醒 ${formatRelativeBusinessTime(this.task.reminderTime)}`;
    }
    if (this.task.dueAt === null && this.task.updatedAt !== null && this.task.updatedAt.length > 0) {
      return formatRelativeBusinessTime(this.task.updatedAt);
    }
    return '';
  }

  @Computed
  get displayTags(): string[] {
    return tagsFromDb(this.task.tags).slice(0, 3);
  }

  private getPriorityLabel(): string {
    if (this.task.priority >= 3) {
      return '高';
    }
    if (this.task.priority === 2) {
      return '中';
    }
    if (this.task.priority === 1) {
      return '低';
    }
    return '';
  }

  private getPriorityTextColor(): Resource {
    if (this.task.priority >= 3) {
      return $r('app.color.semantic_danger_text');
    }
    if (this.task.priority === 2) {
      return $r('app.color.semantic_warning_text');
    }
    return $r('app.color.brand_text');
  }

  private getPriorityBgColor(): Resource {
    if (this.task.priority >= 3) {
      return $r('app.color.semantic_danger_soft');
    }
    if (this.task.priority === 2) {
      return $r('app.color.semantic_warning_soft');
    }
    return $r('app.color.brand_soft');
  }

  build() {
    Column() {
      // 顶部 3vp 语义色强调条
      Row()
        .width('100%')
        .height(3)
        .backgroundColor(this.theme.accent)

      Column({ space: 8 }) {
        Row({ space: 5 }) {
          if (isNoteTask(this.task)) {
            Text('记事')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.semantic_violet_text'))
              .backgroundColor($r('app.color.semantic_violet_soft'))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(999)
              .margin({ top: 2 })
          } else {
            if (this.task.priority > 0) {
              Text(this.getPriorityLabel())
                .fontSize(10)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.getPriorityTextColor())
                .backgroundColor(this.getPriorityBgColor())
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(999)
                .margin({ top: 2 })
            }
            if (this.task.urgent) {
              Text('急')
                .fontSize(10)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.semantic_danger_text'))
                .backgroundColor($r('app.color.semantic_danger_soft'))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(999)
                .margin({ top: 2 })
            }
          }
          Text(this.task.description.length > 0 ? this.task.description : (isNoteTask(this.task) ? '未命名记事' : '未命名便签'))
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)

        MarkdownRenderer({
          content: this.task.stickyContent,
          compact: true,
          maxPreviewBlocks: 5,
          interactiveChecklist: false,
          accentColor: this.theme.accent,
          emptyPlaceholder: '点击记录便签内容…'
        })

        if (this.checklist.total > 0) {
          Column({ space: 4 }) {
            Row() {
              Row()
                .width(this.checklistPercent)
                .height(3)
                .borderRadius(2)
                .backgroundColor(this.theme.accent)
            }
            .width('100%')
            .height(3)
            .borderRadius(2)
            .backgroundColor($r('app.color.md_code_bg'))
          }
          .width('100%')
        }

        if (this.checklist.total > 0 || this.dueLabel.length > 0 || this.reminderOrUpdatedFooter.length > 0) {
          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
            if (this.checklist.total > 0) {
              Text(`清单 ${this.checklist.completed}/${this.checklist.total}`)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_muted'))
                .margin({ right: 6, bottom: 2 })
            }

            if (this.dueLabel.length > 0) {
              Text(this.dueLabel)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.dueOverdue
                  ? $r('app.color.semantic_danger_text')
                  : $r('app.color.brand_text'))
                .backgroundColor(this.dueOverdue
                  ? $r('app.color.semantic_danger_soft')
                  : $r('app.color.brand_soft'))
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .borderRadius(999)
                .margin({ right: 6, bottom: 2 })
            }

            if (this.reminderOrUpdatedFooter.length > 0) {
              Text(this.reminderOrUpdatedFooter)
                .fontSize(11)
                .fontColor(this.task.reminderTime !== null && this.task.reminderTime !== this.task.dueAt
                  ? $r('app.color.brand_text')
                  : $r('app.color.text_faint'))
                .backgroundColor(this.task.reminderTime !== null && this.task.reminderTime !== this.task.dueAt
                  ? $r('app.color.brand_soft')
                  : Color.Transparent)
                .padding(this.task.reminderTime !== null && this.task.reminderTime !== this.task.dueAt
                  ? { left: 7, right: 7, top: 2, bottom: 2 }
                  : { left: 0, right: 0, top: 0, bottom: 0 })
                .borderRadius(999)
                .margin({ bottom: 2 })
            }
          }
          .width('100%')
        }

        if (this.displayTags.length > 0) {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.displayTags, (tag: string) => {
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
    .backgroundColor(this.theme.bg)
    .borderRadius(16)
    .clip(true)
    .border({
      width: 1,
      color: this.theme.border
    })
    .onClick(() => {
      this.onOpenSticky(this.task);
    })
  }
}
