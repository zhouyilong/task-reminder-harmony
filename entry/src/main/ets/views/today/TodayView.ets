import { FAMILY_FEATURE_CORE } from '../../common/constants';
import { formatYmd } from '../../common/familyRules';
import { formatFocusDuration } from '../../common/focusStats';
import {
  computeRecurringAdvanceTrigger,
  effectiveRecurringTrigger,
  formatRecurringAnniversary,
  formatRecurringRule,
  parseRepeatOptions
} from '../../common/recurrence';
import {
  compareBusinessDateTime,
  formatRelativeBusinessTime,
  formatTimeHM,
  isOverdue,
  isToday,
  now,
  parseBusinessDateTime
} from '../../common/time';
import { AttentionPanel } from '../../components/AttentionPanel';
import { SyncStatusBadge } from '../../components/SyncStatusBadge';
import { TaskItemCard } from '../../components/TaskItemCard';
import { FamilyEntry, FamilyOccurrenceRow } from '../../models/familyModels';
import { SyncStatusCode, TaskStatus } from '../../models/kinds';
import { isTodoTask, SyncRecurringTaskRow, SyncTaskRow } from '../../models/syncModels';
import { AppStore, RouteParamId } from '../../stores/AppStore';
import { FamilyStore } from '../../stores/FamilyStore';

interface FamilyTimelinePayload {
  row: FamilyOccurrenceRow;
  entry: FamilyEntry;
}

interface TimelineEntry {
  key: string;
  timeText: string;
  sortKey: string;
  isRecurring: boolean;
  isAdvance: boolean;
  advanceDays: number;
  task: SyncTaskRow | null;
  recurring: SyncRecurringTaskRow | null;
  family: FamilyTimelinePayload | null;
  isPast: boolean;
}

@ComponentV2
export struct TodayView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();
  @Local familyStore: FamilyStore = FamilyStore.obtain();
  @Local showCompletedToday: boolean = false;

  private getTodayDateSubtitle(): string {
    const d = now();
    const weekNames: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
    return `${d.getMonth() + 1}月${d.getDate()}日 ${weekNames[d.getDay()]}`;
  }

  private getOverdueTasks(): SyncTaskRow[] {
    const result: SyncTaskRow[] = [];
    for (let i = 0; i < this.store.tasks.length; i++) {
      const task = this.store.tasks[i];
      if (task.status === TaskStatus.COMPLETED || !isTodoTask(task)) {
        continue;
      }
      const anchor = task.dueAt ?? task.reminderTime;
      if (anchor !== null && isOverdue(anchor) && !isToday(anchor)) {
        result.push(task);
      }
    }
    result.sort((a: SyncTaskRow, b: SyncTaskRow): number =>
      compareBusinessDateTime(a.dueAt ?? a.reminderTime, b.dueAt ?? b.reminderTime));
    return result;
  }

  private getTodayPendingTasks(): SyncTaskRow[] {
    const result: SyncTaskRow[] = [];
    for (let i = 0; i < this.store.tasks.length; i++) {
      const task = this.store.tasks[i];
      if (task.status === TaskStatus.COMPLETED || !isTodoTask(task)) {
        continue;
      }
      const anchor = task.dueAt ?? task.reminderTime;
      if (anchor !== null && isToday(anchor)) {
        result.push(task);
      }
    }
    return result;
  }

  private getTodayCompletedTasks(): SyncTaskRow[] {
    const result: SyncTaskRow[] = [];
    for (let i = 0; i < this.store.tasks.length; i++) {
      const task = this.store.tasks[i];
      if (task.status === TaskStatus.COMPLETED && isToday(task.completedAt ?? task.updatedAt)) {
        result.push(task);
      }
    }
    return result;
  }

  private getTodayRecurrings(): SyncRecurringTaskRow[] {
    const result: SyncRecurringTaskRow[] = [];
    for (let i = 0; i < this.store.recurringSchedule.length; i++) {
      const item = this.store.recurringSchedule[i];
      if (item.isPaused || item.status === TaskStatus.COMPLETED) {
        continue;
      }
      const trigger = effectiveRecurringTrigger(item);
      if (isToday(trigger)) {
        result.push(item);
      } else if (isToday(effectiveRecurringTrigger(this.store.recurrings[i]))) {
        // 今天已响过的记录仍留在时间线上。
        result.push(this.store.recurrings[i]);
      }
    }
    return result;
  }

  private getTodayAdvanceRecurrings(): SyncRecurringTaskRow[] {
    const result: SyncRecurringTaskRow[] = [];
    for (let i = 0; i < this.store.recurringSchedule.length; i++) {
      const item = this.store.recurringSchedule[i];
      if (item.isPaused || item.status === TaskStatus.COMPLETED) {
        continue;
      }
      const advance = computeRecurringAdvanceTrigger(item);
      if (isToday(advance)) {
        result.push(item);
      }
    }
    return result;
  }

  private getTimelineEntries(): TimelineEntry[] {
    const refNow = now();
    const entries: TimelineEntry[] = [];
    const todayTasks = this.getTodayPendingTasks();
    for (let i = 0; i < todayTasks.length; i++) {
      const task = todayTasks[i];
      const anchor = task.dueAt ?? task.reminderTime ?? '';
      const dt = parseBusinessDateTime(anchor);
      const entry: TimelineEntry = {
        key: `task:${task.id}`,
        timeText: dt !== null ? formatTimeHM(dt) : '--:--',
        sortKey: anchor,
        isRecurring: false,
        isAdvance: false,
        advanceDays: 0,
        task: task,
        recurring: null,
        family: null,
        isPast: dt !== null && dt.getTime() < refNow.getTime()
      };
      entries.push(entry);
    }
    const todayRecs = this.getTodayRecurrings();
    for (let i = 0; i < todayRecs.length; i++) {
      const rec = todayRecs[i];
      const trigger = effectiveRecurringTrigger(rec);
      const dt = parseBusinessDateTime(trigger);
      const entry: TimelineEntry = {
        key: `rec:${rec.id}:${rec.updatedAt ?? ''}:${trigger ?? ''}`,
        timeText: dt !== null ? formatTimeHM(dt) : '--:--',
        sortKey: trigger ?? '',
        isRecurring: true,
        isAdvance: false,
        advanceDays: 0,
        task: null,
        recurring: rec,
        family: null,
        isPast: dt !== null && dt.getTime() < refNow.getTime()
      };
      entries.push(entry);
    }
    const todayAdvances = this.getTodayAdvanceRecurrings();
    for (let i = 0; i < todayAdvances.length; i++) {
      const rec = todayAdvances[i];
      const advance = computeRecurringAdvanceTrigger(rec, refNow);
      if (advance === null) {
        continue;
      }
      const dt = parseBusinessDateTime(advance);
      const days = parseRepeatOptions(rec.repeatOptions).advanceDays ?? 0;
      const entry: TimelineEntry = {
        key: `rec-adv:${rec.id}:${rec.updatedAt ?? ''}:${advance}`,
        timeText: dt !== null ? formatTimeHM(dt) : '--:--',
        sortKey: advance,
        isRecurring: true,
        isAdvance: true,
        advanceDays: days,
        task: null,
        recurring: rec,
        family: null,
        isPast: dt !== null && dt.getTime() < refNow.getTime()
      };
      entries.push(entry);
    }
    if (this.store.supportsFamilyFeature(FAMILY_FEATURE_CORE) && this.familyStore.boards.length > 0) {
      const todayStr = formatYmd(refNow);
      const rows = this.familyStore.expandOccurrences(todayStr, todayStr, todayStr);
      for (const row of rows) {
        if (!row.mine || row.missed) {
          continue;
        }
        const board = this.familyStore.getBoardById(row.spaceId);
        const famEntry = board?.entries.find((e: FamilyEntry): boolean => e.id === row.entryId);
        if (famEntry === undefined) {
          continue;
        }
        const isFirstDay = row.startDate === todayStr;
        const clock = isFirstDay && famEntry.startTime !== null ? famEntry.startTime : '全天';
        const sortTime = isFirstDay && famEntry.startTime !== null ? `${todayStr}T${famEntry.startTime}:00` : `${todayStr}T00:00:00`;
        const dt = isFirstDay && famEntry.startTime !== null ? parseBusinessDateTime(sortTime) : null;
        entries.push({
          key: `fam:${row.spaceId}:${row.entryId}:${row.occurrence}:${row.doneAt ?? ''}:${famEntry.updatedAt}`,
          timeText: clock,
          sortKey: sortTime,
          isRecurring: false,
          isAdvance: false,
          advanceDays: 0,
          task: null,
          recurring: null,
          family: { row: row, entry: famEntry },
          isPast: dt !== null && dt.getTime() < refNow.getTime()
        });
      }
    }
    entries.sort((a: TimelineEntry, b: TimelineEntry): number => compareBusinessDateTime(a.sortKey, b.sortKey));
    return entries;
  }

  private getTodayFocusSeconds(): number {
    return this.store.getFocusSummary().todaySeconds;
  }

  private getPastEntries(): TimelineEntry[] {
    return this.getTimelineEntries().filter((e: TimelineEntry): boolean => e.isPast);
  }

  private getUpcomingEntries(): TimelineEntry[] {
    return this.getTimelineEntries().filter((e: TimelineEntry): boolean => !e.isPast);
  }

  @Builder
  private buildStatTile(label: string, value: number, accentColor: Resource, valueColor: Resource) {
    Column() {
      Row()
        .width('100%')
        .height(2.5)
        .backgroundColor(accentColor)

      Column({ space: 6 }) {
        Text(label)
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
        Text(`${value}`)
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor(valueColor)
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 12 })
      .alignItems(HorizontalAlign.Start)
    }
    .layoutWeight(1)
    .backgroundColor($r('app.color.bg_surface'))
    .borderRadius(14)
    .clip(true)
    .border({ width: 1, color: $r('app.color.border_subtle') })
    .shadow({ radius: 6, color: $r('app.color.shadow_card'), offsetX: 0, offsetY: 2 })
  }

  @Builder
  private buildTimelineRow(entry: TimelineEntry) {
    Row({ space: 10 }) {
      Column() {
        Circle()
          .width(10)
          .height(10)
          .fill($r('app.color.bg_canvas'))
          .stroke(entry.isAdvance
            ? $r('app.color.semantic_warning')
            : (entry.isRecurring ? $r('app.color.semantic_success') : $r('app.color.brand_primary')))
          .strokeWidth(2)
      }
      .width(14)
      .margin({ top: 18 })

      if (entry.task !== null) {
        Column() {
          TaskItemCard({
            task: entry.task,
            focusSeconds: this.store.getTaskFocusSeconds(entry.task.id),
            onToggleComplete: (t: SyncTaskRow) => {
              this.store.toggleTaskComplete(t).catch(() => {});
            },
            onOpenDetail: (t: SyncTaskRow) => {
              const param: RouteParamId = { id: t.id };
              this.navPathStack.pushPathByName('TaskDetailPage', param);
            }
          })
        }
        .layoutWeight(1)
      } else if (entry.recurring !== null) {
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text(`${entry.timeText} ${entry.recurring.description}`)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_title'))
              .layoutWeight(1)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(entry.isAdvance ? '提前提醒' : '循环')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(entry.isAdvance
                ? $r('app.color.semantic_warning_text')
                : $r('app.color.semantic_success_text'))
              .backgroundColor(entry.isAdvance
                ? $r('app.color.semantic_warning_soft')
                : $r('app.color.semantic_success_soft'))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(999)
          }
          .width('100%')

          Row({ space: 6 }) {
            Text(entry.isAdvance
              ? `还有 ${entry.advanceDays} 天 · 原定 ${formatRelativeBusinessTime(entry.recurring.nextTrigger)}`
              : formatRecurringRule(entry.recurring))
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            if (formatRecurringAnniversary(entry.recurring).length > 0) {
              Text(formatRecurringAnniversary(entry.recurring))
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.semantic_violet_text'))
                .backgroundColor($r('app.color.semantic_violet_soft'))
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .borderRadius(999)
            }
          }
          .width('100%')
        }
        .layoutWeight(1)
        .padding(14)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(16)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .shadow({ radius: 6, color: $r('app.color.shadow_card'), offsetX: 0, offsetY: 2 })
        .alignItems(HorizontalAlign.Start)
        .onClick(() => {
          if (entry.recurring !== null) {
            const param: RouteParamId = { id: entry.recurring.id };
            this.navPathStack.pushPathByName('RecurringDetailPage', param);
          }
        })
      } else if (entry.family !== null) {
        Row({ space: 10 }) {
          if (entry.family.entry.kind === 'todo') {
            Stack({ alignContent: Alignment.Center }) {
              Circle()
                .width(20)
                .height(20)
                .fill(entry.family.row.doneAt !== null ? $r('app.color.semantic_success') : Color.Transparent)
                .stroke(entry.family.row.doneAt !== null ? $r('app.color.semantic_success') : $r('app.color.border_strong'))
                .strokeWidth(1.6)
              if (entry.family.row.doneAt !== null) {
                Text('✓')
                  .fontSize(11)
                  .fontColor($r('app.color.text_on_brand'))
              }
            }
            .onClick(() => {
              if (entry.family !== null) {
                this.familyStore.completeEntry(entry.family.row.spaceId, entry.family.entry.id,
                  entry.family.row.occurrence, entry.family.row.doneAt === null).catch((err: Error) => {
                  this.store.showToast(err.message || '更新失败');
                });
              }
            })
          }

          Column({ space: 4 }) {
            Row({ space: 6 }) {
              Text(`${entry.timeText} ${entry.family.entry.title}`)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(entry.family.row.doneAt !== null ? $r('app.color.text_muted') : $r('app.color.text_title'))
                .decoration({ type: entry.family.row.doneAt !== null ? TextDecorationType.LineThrough : TextDecorationType.None })
                .layoutWeight(1)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text('家')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.wb_app_rose_bg'))
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .borderRadius(999)
            }
            .width('100%')

            Text(`${entry.family.row.spaceName}${entry.family.entry.location.length > 0 ? ' · ' + entry.family.entry.location : ''}`)
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .padding(14)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(16)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .shadow({ radius: 6, color: $r('app.color.shadow_card'), offsetX: 0, offsetY: 2 })
        .onClick(() => {
          if (entry.family !== null) {
            this.store.openWorkbenchTarget({
              app: 'family',
              spaceId: entry.family.row.spaceId,
              page: entry.family.entry.kind === 'todo' ? 'todos' : 'calendar',
              date: entry.family.row.startDate,
              entryId: entry.family.entry.id,
              occurrence: entry.family.row.occurrence
            });
          }
        })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  build() {
    Column() {
      // 顶部栏
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('今日')
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Text(this.getTodayDateSubtitle())
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        SyncStatusBadge({
          status: this.store.syncStatus,
          sseConnected: this.store.sseConnected,
          offlineReason: this.store.syncOfflineReason,
          retryInSeconds: this.store.syncRetryInSeconds,
          onTapSync: () => {
            if (this.store.syncStatus === SyncStatusCode.OFFLINE) {
              this.store.reconnectNow();
              return;
            }
            this.store.syncNow().catch(() => {});
          }
        })

        Button('回顾')
          .type(ButtonType.Capsule)
          .height(34)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.brand_text'))
          .backgroundColor($r('app.color.brand_soft'))
          .padding({ left: 11, right: 11 })
          .onClick(() => {
            this.store.openManualReview('day');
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
      .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })

      Scroll() {
        Column({ space: 16 }) {
          // 统计卡（有今日专注时展示今日专注）
          Row({ space: 10 }) {
            this.buildStatTile('已逾期', this.getOverdueTasks().length,
              $r('app.color.semantic_danger'), $r('app.color.semantic_danger'))
            this.buildStatTile('今日待办', this.getTodayPendingTasks().length,
              $r('app.color.brand_primary'), $r('app.color.brand_primary'))
            this.buildStatTile('今日循环', this.getTodayRecurrings().length + this.getTodayAdvanceRecurrings().length,
              $r('app.color.semantic_success'), $r('app.color.semantic_success'))
          }
          .width('100%')

          if (this.getTodayFocusSeconds() > 0) {
            Row({ space: 10 }) {
              Text('今日专注')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_muted'))
              Text(formatFocusDuration(this.getTodayFocusSeconds()))
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.semantic_violet_text'))
              Blank()
              Text('查看统计 ›')
                .fontSize(12)
                .fontColor($r('app.color.brand_primary'))
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(14)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .onClick(() => {
              this.navPathStack.pushPathByName('StatsPage', null);
            })
          }

          // 需要关注（物品 / 阅读 / 家庭）
          AttentionPanel()

          // 逾期提醒分区
          if (this.getOverdueTasks().length > 0) {
            Column({ space: 10 }) {
              Row() {
                Text('逾期提醒')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.semantic_danger_text'))
                Blank()
                Text('需优先处理')
                  .fontSize(12)
                  .fontColor($r('app.color.semantic_danger_text'))
              }
              .width('100%')

              ForEach(this.getOverdueTasks(), (task: SyncTaskRow) => {
                TaskItemCard({
                  task: task,
                  overdueHighlight: true,
                  focusSeconds: this.store.getTaskFocusSeconds(task.id),
                  onToggleComplete: (t: SyncTaskRow) => {
                    this.store.toggleTaskComplete(t).catch(() => {});
                  },
                  onOpenDetail: (t: SyncTaskRow) => {
                    const param: RouteParamId = { id: t.id };
                    this.navPathStack.pushPathByName('TaskDetailPage', param);
                  }
                })
              }, (task: SyncTaskRow) => `${task.id}:${task.updatedAt ?? ''}:${task.status}`)
            }
            .width('100%')
            .padding(12)
            .backgroundColor($r('app.color.semantic_danger_soft'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.semantic_danger_border') })
          }

          // 今日时间线分区
          Row() {
            Text('今日时间线')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Blank()
            Text('按时间顺序')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
          }
          .width('100%')

          if (this.getTimelineEntries().length === 0) {
            Column({ space: 8 }) {
              Text('今天暂无安排提醒')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Text('点击右下角 + 快速记录一条待办，或前往「待办」规划日程')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding({ top: 32, bottom: 32, left: 20, right: 20 })
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })
          } else {
            Column({ space: 10 }) {
              ForEach(this.getPastEntries(), (entry: TimelineEntry) => {
                this.buildTimelineRow(entry);
              }, (entry: TimelineEntry) => entry.key)

              // 「现在 HH:MM」发光指示线
              Row({ space: 8 }) {
                Circle()
                  .width(10)
                  .height(10)
                  .fill($r('app.color.brand_primary'))
                Text(`现在 ${formatTimeHM(now())}`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.brand_primary'))
                  .padding({ left: 10, right: 10, top: 3, bottom: 3 })
                  .borderRadius(999)
                Row()
                  .layoutWeight(1)
                  .height(2)
                  .backgroundColor($r('app.color.brand_border'))
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .padding({ top: 2, bottom: 2 })

              ForEach(this.getUpcomingEntries(), (entry: TimelineEntry) => {
                this.buildTimelineRow(entry);
              }, (entry: TimelineEntry) => entry.key)
            }
            .width('100%')
          }

          // 今日已完成折叠栏
          Column({ space: 10 }) {
            Row() {
              Text(`今日已完成 (${this.getTodayCompletedTasks().length})`)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_muted'))
              Blank()
              Text(this.showCompletedToday ? '收起' : '展开 ›')
                .fontSize(13)
                .fontColor($r('app.color.text_faint'))
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 12, bottom: 12 })
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(14)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .onClick(() => {
              this.showCompletedToday = !this.showCompletedToday;
            })

            if (this.showCompletedToday) {
              ForEach(this.getTodayCompletedTasks(), (task: SyncTaskRow) => {
                TaskItemCard({
                  task: task,
                  focusSeconds: this.store.getTaskFocusSeconds(task.id),
                  onToggleComplete: (t: SyncTaskRow) => {
                    this.store.toggleTaskComplete(t).catch(() => {});
                  },
                  onOpenDetail: (t: SyncTaskRow) => {
                    const param: RouteParamId = { id: t.id };
                    this.navPathStack.pushPathByName('TaskDetailPage', param);
                  }
                })
              }, (task: SyncTaskRow) => `${task.id}:${task.updatedAt ?? ''}:done`)
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 96 })
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
  }
}
