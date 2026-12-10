import { Countdown, dueCountdown } from '../common/countdown';
import { reminderOffsetsFromDb } from '../common/due';
import { formatFocusDuration } from '../common/focusStats';
import { ChecklistProgress, extractChecklistProgress, tagsFromDb } from '../common/normalize';
import { formatRelativeBusinessTime, isOverdue } from '../common/time';
import { TaskStatus } from '../models/kinds';
import { isNoteTask, SyncTaskRow } from '../models/syncModels';
import { getStickyColorTheme } from './StickyColorPalette';

@ComponentV2
export struct TaskItemCard {
  @Require @Param task: SyncTaskRow;
  @Param overdueHighlight: boolean = false;
  @Param focusSeconds: number = 0;
  @Event onToggleComplete: (task: SyncTaskRow) => void = () => {};
  @Event onOpenDetail: (task: SyncTaskRow) => void = () => {};

  private isCompleted(): boolean {
    return this.task.status === TaskStatus.COMPLETED;
  }

  private getAnchorTime(): string | null {
    return this.task.dueAt ?? this.task.reminderTime;
  }

  private isItemOverdue(): boolean {
    if (this.isCompleted()) {
      return false;
    }
    return isOverdue(this.getAnchorTime());
  }

  private getPriorityColor(): Resource {
    if (this.task.priority >= 3) {
      return $r('app.color.semantic_danger');
    }
    if (this.task.priority === 2) {
      return $r('app.color.semantic_warning');
    }
    return $r('app.color.brand_primary');
  }

  private getTimeText(): string {
    const anchor = this.getAnchorTime();
    if (anchor === null || anchor.length === 0) {
      return '';
    }
    const label = formatRelativeBusinessTime(anchor);
    if (this.isItemOverdue()) {
      return `${label} · 已逾期`;
    }
    if (this.task.dueAt !== null && this.task.reminderTime !== null && this.task.dueAt !== this.task.reminderTime) {
      return `${label} 截止`;
    }
    return label;
  }

  private getDueCountdown(): Countdown | null {
    if (this.isCompleted() || this.task.dueAt === null) {
      return null;
    }
    return dueCountdown(this.task.dueAt);
  }

  private getMultiReminderText(): string {
    if (this.isCompleted() || this.task.dueAt === null) {
      return '';
    }
    const offsets = reminderOffsetsFromDb(this.task.reminderOffsets);
    if (offsets.length < 2) {
      return '';
    }
    const nextText = this.task.reminderTime !== null ? formatRelativeBusinessTime(this.task.reminderTime) : '';
    return nextText.length > 0 ? `下次 ${nextText} · 共 ${offsets.length} 次` : `共 ${offsets.length} 次提醒`;
  }

  private getCountdownTextColor(countdown: Countdown): Resource {
    if (countdown.tone === 'overdue') {
      return $r('app.color.semantic_danger_text');
    }
    if (countdown.tone === 'today' || countdown.tone === 'soon') {
      return $r('app.color.semantic_warning_text');
    }
    return $r('app.color.text_muted');
  }

  private getCountdownBgColor(countdown: Countdown): Resource {
    if (countdown.tone === 'overdue') {
      return $r('app.color.semantic_danger_soft');
    }
    if (countdown.tone === 'today' || countdown.tone === 'soon') {
      return $r('app.color.semantic_warning_soft');
    }
    return $r('app.color.bg_muted');
  }

  private getTags(): string[] {
    return tagsFromDb(this.task.tags);
  }

  private getChecklist(): ChecklistProgress {
    const progress: ChecklistProgress | null = extractChecklistProgress(this.task.stickyContent);
    if (progress === null) {
      return { completed: 0, total: 0 };
    }
    return progress;
  }

  private hasStickyNote(): boolean {
    return this.task.stickyContent.trim().length > 0;
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 12 }) {
        // 圆形勾选框
        Stack({ alignContent: Alignment.Center }) {
          Circle()
            .width(22)
            .height(22)
            .fill(this.isCompleted() ? $r('app.color.semantic_success') : Color.Transparent)
            .stroke(this.isCompleted()
              ? $r('app.color.semantic_success')
              : (this.isItemOverdue() ? $r('app.color.semantic_danger') : $r('app.color.border_strong')))
            .strokeWidth(1.5)

          if (this.isCompleted()) {
            Text('✓')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_on_brand'))
          }
        }
        .width(28)
        .height(28)
        .onClick(() => {
          this.onToggleComplete(this.task);
        })

        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Text(this.task.description.length > 0 ? this.task.description : '未命名待办')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.isCompleted() ? $r('app.color.text_faint') : $r('app.color.text_title'))
              .decoration({
                type: this.isCompleted() ? TextDecorationType.LineThrough : TextDecorationType.None
              })
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            if (this.task.priority > 0 && !this.isCompleted()) {
              Circle()
                .width(8)
                .height(8)
                .fill(this.getPriorityColor())
                .margin({ top: 5 })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)

          // 语义胶囊行：记事 / 加急 / 时间 / 便签标记 / 项目 / 标签
          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
            if (isNoteTask(this.task)) {
              Text('记事')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.semantic_violet_text'))
                .backgroundColor($r('app.color.semantic_violet_soft'))
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(999)
                .margin({ right: 6, bottom: 4 })
            }

            if (this.task.urgent && !this.isCompleted()) {
              Text('加急')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.semantic_danger_text'))
                .backgroundColor($r('app.color.semantic_danger_soft'))
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(999)
                .margin({ right: 6, bottom: 4 })
            }

            if (this.getTimeText().length > 0) {
              Text(this.getTimeText())
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.isItemOverdue()
                  ? $r('app.color.semantic_danger_text')
                  : $r('app.color.brand_text'))
                .backgroundColor(this.isItemOverdue()
                  ? $r('app.color.semantic_danger_soft')
                  : $r('app.color.brand_soft'))
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(999)
                .margin({ right: 6, bottom: 4 })
            }

            if (this.getDueCountdown() !== null) {
              Text((this.getDueCountdown() as Countdown).label)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.getCountdownTextColor(this.getDueCountdown() as Countdown))
                .backgroundColor(this.getCountdownBgColor(this.getDueCountdown() as Countdown))
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(999)
                .margin({ right: 6, bottom: 4 })
            }

            if (this.getMultiReminderText().length > 0) {
              Text(this.getMultiReminderText())
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.semantic_violet_text'))
                .backgroundColor($r('app.color.semantic_violet_soft'))
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(999)
                .margin({ right: 6, bottom: 4 })
            }

            if (this.focusSeconds >= 60) {
              Text(`专注 ${formatFocusDuration(this.focusSeconds)}`)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.semantic_violet_text'))
                .backgroundColor($r('app.color.semantic_violet_soft'))
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(999)
                .margin({ right: 6, bottom: 4 })
            }

            if (this.hasStickyNote()) {
              Row({ space: 4 }) {
                Circle()
                  .width(6)
                  .height(6)
                  .fill(getStickyColorTheme(this.task.stickyColor).accent)
                Text('便签')
                  .fontSize(11)
                  .fontColor($r('app.color.text_muted'))
              }
              .backgroundColor($r('app.color.bg_muted'))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(999)
              .margin({ right: 6, bottom: 4 })
            }

            if (this.task.project.length > 0) {
              Text(`@${this.task.project}`)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(999)
                .margin({ right: 6, bottom: 4 })
            }

            ForEach(this.getTags(), (tag: string) => {
              Text(`#${tag}`)
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
                .backgroundColor($r('app.color.bg_muted'))
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(999)
                .margin({ right: 6, bottom: 4 })
            }, (tag: string) => tag)
          }
          .width('100%')

          if (this.getChecklist().total > 0) {
            Row({ space: 8 }) {
              Progress({
                value: this.getChecklist().completed,
                total: this.getChecklist().total,
                type: ProgressType.Linear
              })
                .color($r('app.color.brand_primary'))
                .backgroundColor($r('app.color.bg_muted'))
                .height(4)
                .layoutWeight(1)

              Text(`清单 ${this.getChecklist().completed}/${this.getChecklist().total}`)
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.overdueHighlight ? $r('app.color.bg_surface') : $r('app.color.bg_surface'))
    .borderRadius(16)
    .border({
      width: 1,
      color: this.overdueHighlight
        ? $r('app.color.semantic_danger_border')
        : $r('app.color.border_subtle')
    })
    .shadow({
      radius: 8,
      color: $r('app.color.shadow_card'),
      offsetX: 0,
      offsetY: 2
    })
    .onClick(() => {
      this.onOpenDetail(this.task);
    })
  }
}
