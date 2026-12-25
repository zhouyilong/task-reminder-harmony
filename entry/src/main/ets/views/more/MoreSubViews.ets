import { FocusDayBucket, FocusRank, FocusSummary, formatFocusDuration } from '../../common/focusStats';
import { formatRelativeBusinessTime } from '../../common/time';
import { ChatAvatar } from '../../components/ChatAvatar';
import { TaskItemCard } from '../../components/TaskItemCard';
import { ChatContact, ChatConversationSummary } from '../../models/chatModels';
import { ReminderAction, ReminderKind, TaskStatus } from '../../models/kinds';
import { isNoteTask, isTodoTask, SyncRecurringTaskRow, SyncReminderRecordRow, SyncTaskRow } from '../../models/syncModels';
import { AppStore, RouteParamId } from '../../stores/AppStore';

@ComponentV2
export struct GlobalSearchView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();
  @Local query: string = '';

  private getMatchedTasks(): SyncTaskRow[] {
    const terms = this.query.trim().toLowerCase().split(/\s+/).filter((s: string): boolean => s.length > 0);
    if (terms.length === 0) {
      return [];
    }
    const result: SyncTaskRow[] = [];
    for (let i = 0; i < this.store.tasks.length; i++) {
      const t = this.store.tasks[i];
      const hay = `${t.description} ${t.stickyContent} #${t.tags} @${t.project}`.toLowerCase();
      let ok = true;
      for (let j = 0; j < terms.length; j++) {
        if (!hay.includes(terms[j])) {
          ok = false;
          break;
        }
      }
      if (ok) {
        result.push(t);
      }
    }
    return result;
  }

  build() {
    NavDestination() {
      Column() {
        Row({ space: 10 }) {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .onClick(() => {
              this.navPathStack.pop();
            })

          TextInput({ placeholder: '搜索待办、便签、#标签 或 @项目', text: this.query })
            .layoutWeight(1)
            .height(40)
            .fontSize(14)
            .backgroundColor($r('app.color.bg_input'))
            .borderRadius(999)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .padding({ left: 14, right: 14 })
            .onChange((val: string) => {
              this.query = val;
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        if (this.query.trim().length === 0) {
          Column({ space: 6 }) {
            Text('输入关键字进行全局搜索')
              .fontSize(14)
              .fontColor($r('app.color.text_muted'))
            Text('支持多词“且”查询，例如：@鸿蒙版 #评审')
              .fontSize(12)
              .fontColor($r('app.color.text_faint'))
          }
          .width('100%')
          .padding({ top: 60 })
          .alignItems(HorizontalAlign.Center)
        } else if (this.getMatchedTasks().length === 0) {
          Text('未找到匹配内容')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
            .margin({ top: 60 })
        } else {
          List({ space: 10 }) {
            ForEach(this.getMatchedTasks(), (task: SyncTaskRow) => {
              ListItem() {
                TaskItemCard({
                  task: task,
                  focusSeconds: this.store.getTaskFocusSeconds(task.id),
                  onToggleComplete: (t: SyncTaskRow) => {
                    this.store.toggleTaskComplete(t).catch(() => {});
                  },
                  onOpenDetail: (t: SyncTaskRow) => {
                    const param: RouteParamId = { id: t.id };
                    this.navPathStack.pushPathByName(isNoteTask(t) ? 'StickyDetailPage' : 'TaskDetailPage', param);
                  }
                })
              }
            }, (task: SyncTaskRow) => `${task.id}:${task.updatedAt ?? ''}`)
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 16, right: 16, top: 12, bottom: this.store.bottomAvoidVp + 16 })
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
    }
    .hideTitleBar(true)
  }
}

@ComponentV2
export struct CompletedView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();

  private getCompletedTasks(): SyncTaskRow[] {
    return this.store.tasks.filter((t: SyncTaskRow): boolean => t.status === TaskStatus.COMPLETED);
  }

  build() {
    NavDestination() {
      Column() {
        Row() {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .onClick(() => this.navPathStack.pop())
          Text(`已办归档 (${this.getCompletedTasks().length})`)
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
          Text('    ')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        if (this.getCompletedTasks().length === 0) {
          Text('暂无已完成待办')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
            .margin({ top: 64 })
        } else {
          List({ space: 10 }) {
            ForEach(this.getCompletedTasks(), (task: SyncTaskRow) => {
              ListItem() {
                TaskItemCard({
                  task: task,
                  focusSeconds: this.store.getTaskFocusSeconds(task.id),
                  onToggleComplete: (t: SyncTaskRow) => {
                    this.store.toggleTaskComplete(t).catch(() => {});
                  },
                  onOpenDetail: (t: SyncTaskRow) => {
                    const param: RouteParamId = { id: t.id };
                    this.navPathStack.pushPathByName(isNoteTask(t) ? 'StickyDetailPage' : 'TaskDetailPage', param);
                  }
                })
              }
            }, (task: SyncTaskRow) => `${task.id}:${task.updatedAt ?? ''}`)
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 16, right: 16, top: 12, bottom: this.store.bottomAvoidVp + 16 })
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
    }
    .hideTitleBar(true)
  }
}

@ComponentV2
export struct RecordsView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();
  @Local kindFilter: string = 'ALL';

  private kindLabel(kind: string): string {
    if (kind === ReminderKind.TASK) {
      return '待办';
    }
    if (kind === ReminderKind.RECURRING) {
      return '循环';
    }
    if (kind === ReminderKind.FAMILY) {
      return '家庭';
    }
    return kind;
  }

  private filteredRecords(): SyncReminderRecordRow[] {
    if (this.kindFilter === 'ALL') {
      return this.store.records;
    }
    return this.store.records.filter((r: SyncReminderRecordRow): boolean => r.type === this.kindFilter);
  }

  @Builder
  private buildKindFilterChip(value: string, label: string) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.kindFilter === value ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.kindFilter === value ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
      .backgroundColor(this.kindFilter === value ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
      .padding({ left: 12, right: 12, top: 5, bottom: 5 })
      .borderRadius(999)
      .border({
        width: 1,
        color: this.kindFilter === value ? $r('app.color.brand_primary') : $r('app.color.border_subtle')
      })
      .onClick(() => {
        this.kindFilter = value;
      })
  }

  private actionLabel(action: string): string {
    if (action === ReminderAction.COMPLETED) {
      return '已完成';
    }
    if (action === ReminderAction.DISMISSED) {
      return '已忽略';
    }
    if (action === ReminderAction.SNOOZED) {
      return '已推迟';
    }
    if (action === ReminderAction.PENDING) {
      return '待处理';
    }
    return action;
  }

  build() {
    NavDestination() {
      Column() {
        Row() {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .onClick(() => this.navPathStack.pop())
          Text(`提醒记录 (${this.store.records.length})`)
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
          Text('    ')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        Row({ space: 8 }) {
          this.buildKindFilterChip('ALL', '全部')
          this.buildKindFilterChip(ReminderKind.TASK, '待办')
          this.buildKindFilterChip(ReminderKind.RECURRING, '循环')
          this.buildKindFilterChip(ReminderKind.FAMILY, '家庭')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 4 })

        if (this.filteredRecords().length === 0) {
          Text('暂无提醒触发记录')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
            .margin({ top: 64 })
        } else {
          List({ space: 10 }) {
            ForEach(this.filteredRecords(), (rec: SyncReminderRecordRow) => {
              ListItem() {
                Row({ space: 10 }) {
                  Column({ space: 4 }) {
                    Row({ space: 6 }) {
                      Text(this.kindLabel(rec.type))
                        .fontSize(10)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(rec.type === ReminderKind.FAMILY
                          ? $r('app.color.text_on_brand')
                          : $r('app.color.text_muted'))
                        .backgroundColor(rec.type === ReminderKind.FAMILY
                          ? $r('app.color.wb_app_rose_bg')
                          : $r('app.color.bg_muted'))
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .borderRadius(6)
                      Text(rec.description.length > 0 ? rec.description : '提醒记录')
                        .fontSize(15)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_title'))
                        .layoutWeight(1)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .width('100%')
                    Text(formatRelativeBusinessTime(rec.triggerTime))
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Text(this.actionLabel(rec.action))
                    .fontSize(12)
                    .fontColor($r('app.color.brand_text'))
                    .backgroundColor($r('app.color.brand_soft'))
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .borderRadius(999)

                  Text('删')
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .padding(6)
                    .onClick(() => {
                      this.store.deleteRecord(rec.id).catch(() => {});
                    })
                }
                .width('100%')
                .padding(14)
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(14)
                .border({ width: 1, color: $r('app.color.border_subtle') })
              }
            }, (rec: SyncReminderRecordRow) => `${rec.id}:${rec.updatedAt ?? ''}`)
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 16, right: 16, top: 12, bottom: this.store.bottomAvoidVp + 16 })
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
    }
    .hideTitleBar(true)
  }
}

@ComponentV2
export struct StatsView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();

  private countTasksByStatus(status: string): number {
    return this.store.tasks.filter((t: SyncTaskRow): boolean =>
      t.status === status && (status === TaskStatus.COMPLETED || isTodoTask(t))).length;
  }

  private countRecordsByAction(action: string): number {
    return this.store.records.filter((r: SyncReminderRecordRow): boolean => r.action === action).length;
  }

  private getFocusSummary(): FocusSummary {
    return this.store.getFocusSummary();
  }

  private getMaxFocusDaySeconds(days: FocusDayBucket[]): number {
    let maxSec = 60;
    for (let i = 0; i < days.length; i++) {
      if (days[i].seconds > maxSec) {
        maxSec = days[i].seconds;
      }
    }
    return maxSec;
  }

  private getFocusBarHeight(seconds: number, maxSec: number): number {
    if (seconds <= 0) {
      return 6;
    }
    return Math.max(12, Math.round((seconds / maxSec) * 68));
  }

  private formatBarMinutes(seconds: number): string {
    if (seconds < 60) {
      return '';
    }
    const mins = Math.floor(seconds / 60);
    return mins >= 60 ? `${(mins / 60).toFixed(1).replace(/\.0$/, '')}h` : `${mins}m`;
  }

  private weekdayLabel(index: number): string {
    const names: string[] = ['一', '二', '三', '四', '五', '六', '日'];
    return names[index] ?? '';
  }

  @Builder
  private buildFocusSection(summary: FocusSummary) {
    Column({ space: 12 }) {
      Row() {
        Text('专注概览')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
        Blank()
        Text(this.store.supportsTimeSessions() ? '已同步云端计时' : '待服务端升级')
          .fontSize(11)
          .fontColor(this.store.supportsTimeSessions()
            ? $r('app.color.semantic_violet_text')
            : $r('app.color.text_faint'))
      }
      .width('100%')

      Row({ space: 10 }) {
        Column({ space: 4 }) {
          Text('今日专注')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
          Text(summary.todaySeconds >= 60 ? formatFocusDuration(summary.todaySeconds) : '0 分钟')
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.semantic_violet'))
          Text(summary.todayPomodoros > 0 ? `完成 ${summary.todayPomodoros} 个番茄` : '今日暂无番茄')
            .fontSize(11)
            .fontColor($r('app.color.text_faint'))
        }
        .layoutWeight(1)
        .padding(12)
        .backgroundColor($r('app.color.bg_muted'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        Column({ space: 4 }) {
          Text('本周累计')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
          Text(summary.weekSeconds >= 60 ? formatFocusDuration(summary.weekSeconds) : '0 分钟')
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.brand_primary'))
          Text(`共 ${summary.weekRanks.length} 项任务投入`)
            .fontSize(11)
            .fontColor($r('app.color.text_faint'))
        }
        .layoutWeight(1)
        .padding(12)
        .backgroundColor($r('app.color.bg_muted'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')

      // 本周按天柱状图
      Column({ space: 6 }) {
        Text('本周每日专注')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_muted'))
          .width('100%')

        Row({ space: 6 }) {
          ForEach(summary.weekDays, (bucket: FocusDayBucket, idx: number) => {
            Column({ space: 4 }) {
              Text(this.formatBarMinutes(bucket.seconds))
                .fontSize(10)
                .fontColor($r('app.color.semantic_violet_text'))
                .height(14)

              Column()
                .width('64%')
                .height(this.getFocusBarHeight(bucket.seconds, this.getMaxFocusDaySeconds(summary.weekDays)))
                .borderRadius(6)
                .backgroundColor(bucket.seconds > 0
                  ? $r('app.color.semantic_violet')
                  : $r('app.color.chart_track'))

              Text(this.weekdayLabel(idx))
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
            }
            .layoutWeight(1)
            .height(104)
            .justifyContent(FlexAlign.End)
            .alignItems(HorizontalAlign.Center)
          }, (bucket: FocusDayBucket) => bucket.date)
        }
        .width('100%')
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('app.color.bg_muted'))
      .borderRadius(12)

      // 本周按待办专注排行 Top 5
      if (summary.weekRanks.length > 0) {
        Column({ space: 6 }) {
          Text('本周任务专注排行')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_muted'))
            .width('100%')

          ForEach(summary.weekRanks.slice(0, 5), (rank: FocusRank, idx: number) => {
            Row({ space: 8 }) {
              Text(`${idx + 1}`)
                .fontSize(11)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.semantic_violet_text'))
                .width(18)
              Text(rank.description.length > 0 ? rank.description : '未关联任务')
                .fontSize(13)
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(`${formatFocusDuration(rank.seconds)} · ${rank.count}次`)
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.bg_muted'))
            .borderRadius(10)
            .onClick(() => {
              if (rank.taskId.length > 0 && this.store.getTaskById(rank.taskId) !== null) {
                const param: RouteParamId = { id: rank.taskId };
                this.navPathStack.pushPathByName('TaskDetailPage', param);
              }
            })
          }, (rank: FocusRank, idx: number) => `${idx}:${rank.taskId}:${rank.seconds}`)
        }
        .width('100%')
      } else if (!this.store.supportsTimeSessions()) {
        Text('服务端升级到 v3.2.2 后，桌面端记录的专注时长将自动同步展示在这里')
          .fontSize(12)
          .fontColor($r('app.color.text_faint'))
          .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.bg_surface'))
    .borderRadius(16)
    .border({ width: 1, color: $r('app.color.border_subtle') })
  }

  @Builder
  private buildMetricBox(label: string, value: number, colorRes: Resource) {
    Column({ space: 6 }) {
      Text(label)
        .fontSize(12)
        .fontColor($r('app.color.text_muted'))
      Text(`${value}`)
        .fontSize(26)
        .fontWeight(FontWeight.Bold)
        .fontColor(colorRes)
    }
    .layoutWeight(1)
    .padding(16)
    .backgroundColor($r('app.color.bg_surface'))
    .borderRadius(16)
    .border({ width: 1, color: $r('app.color.border_subtle') })
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    NavDestination() {
      Column() {
        Row() {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .onClick(() => this.navPathStack.pop())
          Text('数据统计')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
          Text('    ')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        Scroll() {
          Column({ space: 14 }) {
            Row({ space: 12 }) {
              this.buildMetricBox('待办中', this.countTasksByStatus(TaskStatus.PENDING), $r('app.color.brand_primary'));
              this.buildMetricBox('已完成', this.countTasksByStatus(TaskStatus.COMPLETED), $r('app.color.semantic_success'));
            }
            .width('100%')

            Row({ space: 12 }) {
              this.buildMetricBox('循环规则', this.store.recurrings.length, $r('app.color.semantic_violet'));
              this.buildMetricBox('历史提醒', this.store.records.length, $r('app.color.semantic_warning'));
            }
            .width('100%')

            this.buildFocusSection(this.getFocusSummary());

            Column({ space: 12 }) {
              Text('提醒处理结果分布')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
                .width('100%')

              Row() {
                Text('按时完成').fontSize(13).fontColor($r('app.color.text_muted'))
                Blank()
                Text(`${this.countRecordsByAction(ReminderAction.COMPLETED)}`)
                  .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.semantic_success'))
              }.width('100%')

              Row() {
                Text('稍后推迟').fontSize(13).fontColor($r('app.color.text_muted'))
                Blank()
                Text(`${this.countRecordsByAction(ReminderAction.SNOOZED)}`)
                  .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.semantic_warning'))
              }.width('100%')

              Row() {
                Text('直接忽略').fontSize(13).fontColor($r('app.color.text_muted'))
                Blank()
                Text(`${this.countRecordsByAction(ReminderAction.DISMISSED)}`)
                  .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.brand_primary'))
              }.width('100%')
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14, bottom: this.store.bottomAvoidVp + 24 })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
    }
    .hideTitleBar(true)
  }
}

@ComponentV2
export struct TrashView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();

  build() {
    NavDestination() {
      Column() {
        Row() {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .onClick(() => this.navPathStack.pop())
          Text('回收站')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
          Text('    ')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        if (this.store.deletedTasks.length === 0 && this.store.deletedRecurrings.length === 0) {
          Column({ space: 6 }) {
            Text('回收站为空')
              .fontSize(15)
              .fontColor($r('app.color.text_muted'))
            Text('云端同步模式下已删除条目保留 60 天')
              .fontSize(12)
              .fontColor($r('app.color.text_faint'))
          }
          .width('100%')
          .padding({ top: 64 })
          .alignItems(HorizontalAlign.Center)
        } else {
          List({ space: 10 }) {
            ForEach(this.store.deletedTasks, (task: SyncTaskRow) => {
              ListItem() {
                Row({ space: 10 }) {
                  Column({ space: 4 }) {
                    Text(task.description.length > 0 ? task.description : '已删除待办')
                      .fontSize(15)
                      .fontColor($r('app.color.text_title'))
                    Text(`删除于 ${formatRelativeBusinessTime(task.deletedAt)}`)
                      .fontSize(12)
                      .fontColor($r('app.color.text_faint'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Button('恢复')
                    .type(ButtonType.Capsule)
                    .height(28)
                    .fontSize(12)
                    .fontColor($r('app.color.brand_text'))
                    .backgroundColor($r('app.color.brand_soft'))
                    .onClick(() => {
                      this.store.restoreTask(task.id).catch(() => {});
                    })

                  Button('彻底删除')
                    .type(ButtonType.Capsule)
                    .height(28)
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .backgroundColor($r('app.color.semantic_danger_soft'))
                    .onClick(() => {
                      this.store.permanentlyDeleteTask(task.id).catch(() => {});
                    })
                }
                .width('100%')
                .padding(14)
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(14)
                .border({ width: 1, color: $r('app.color.border_subtle') })
              }
            }, (task: SyncTaskRow) => `${task.id}:${task.deletedAt ?? ''}`)

            ForEach(this.store.deletedRecurrings, (rec: SyncRecurringTaskRow) => {
              ListItem() {
                Row({ space: 10 }) {
                  Column({ space: 4 }) {
                    Text(`[循环] ${rec.description}`)
                      .fontSize(15)
                      .fontColor($r('app.color.text_title'))
                    Text(`删除于 ${formatRelativeBusinessTime(rec.deletedAt)}`)
                      .fontSize(12)
                      .fontColor($r('app.color.text_faint'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Button('恢复')
                    .type(ButtonType.Capsule)
                    .height(28)
                    .fontSize(12)
                    .fontColor($r('app.color.brand_text'))
                    .backgroundColor($r('app.color.brand_soft'))
                    .onClick(() => {
                      this.store.restoreRecurring(rec.id).catch(() => {});
                    })

                  Button('彻底删除')
                    .type(ButtonType.Capsule)
                    .height(28)
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .backgroundColor($r('app.color.semantic_danger_soft'))
                    .onClick(() => {
                      this.store.permanentlyDeleteRecurring(rec.id).catch(() => {});
                    })
                }
                .width('100%')
                .padding(14)
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(14)
                .border({ width: 1, color: $r('app.color.border_subtle') })
              }
            }, (rec: SyncRecurringTaskRow) => `${rec.id}:${rec.deletedAt ?? ''}`)
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 16, right: 16, top: 12, bottom: this.store.bottomAvoidVp + 16 })
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
    }
    .hideTitleBar(true)
  }
}

@ComponentV2
export struct ChatContactsView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Param mode: string = 'direct';
  @Local store: AppStore = AppStore.obtain();
  @Local contacts: ChatContact[] = [];
  @Local groupName: string = '';
  @Local selectedIds: string[] = [];

  aboutToAppear(): void {
    this.store.listChatContacts().then((list: ChatContact[]) => {
      this.contacts = list.filter((c: ChatContact): boolean => c.id !== this.store.userId);
    }).catch(() => {
      this.store.showToast('获取通讯录失败');
    });
  }

  private toggleSelect(userId: string): void {
    if (this.selectedIds.includes(userId)) {
      this.selectedIds = this.selectedIds.filter((id: string): boolean => id !== userId);
    } else {
      const next = this.selectedIds.slice();
      next.push(userId);
      this.selectedIds = next;
    }
  }

  private async handleCreateGroup(): Promise<void> {
    if (this.groupName.trim().length === 0) {
      this.store.showToast('请输入群名称');
      return;
    }
    try {
      const summary = await this.store.createGroupChat(this.groupName.trim(), this.selectedIds);
      this.navPathStack.pop();
      const param: RouteParamId = { id: summary.id };
      this.navPathStack.pushPathByName('ChatThreadPage', param);
    } catch (error) {
      this.store.showToast((error as Error).message || '建群失败');
    }
  }

  build() {
    NavDestination() {
      Column() {
        Row() {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .onClick(() => this.navPathStack.pop())
          Text(this.mode === 'group' ? '新建群聊' : '团队通讯录')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
          if (this.mode === 'group') {
            Text('创建')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_primary'))
              .onClick(() => {
                this.handleCreateGroup().catch(() => {});
              })
          } else {
            Text('    ')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        if (this.mode === 'group') {
          TextInput({ placeholder: '输入群聊名称（最多 40 字）', text: this.groupName })
            .height(44)
            .fontSize(14)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .margin({ left: 16, right: 16, top: 12 })
            .padding({ left: 14, right: 14 })
            .onChange((val: string) => {
              this.groupName = val;
            })
        }

        List({ space: 8 }) {
          ForEach(this.contacts, (contact: ChatContact) => {
            ListItem() {
              Row({ space: 12 }) {
                Stack({ alignContent: Alignment.BottomEnd }) {
                  ChatAvatar({
                    avatarHash: this.store.getUserAvatarHash(contact.id) ?? contact.avatar ?? null,
                    label: contact.nickname,
                    avatarSize: 40,
                    tone: 'brand'
                  })
                  Circle()
                    .width(9)
                    .height(9)
                    .fill(contact.online ? $r('app.color.semantic_success') : $r('app.color.text_faint'))
                    .stroke($r('app.color.bg_surface'))
                    .strokeWidth(1.5)
                }

                Column({ space: 2 }) {
                  Text(contact.nickname)
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_title'))
                  Text(`@${contact.username}`)
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (this.mode === 'group') {
                  Text(this.selectedIds.includes(contact.id) ? '已选 ✓' : '选择')
                    .fontSize(12)
                    .fontColor(this.selectedIds.includes(contact.id)
                      ? $r('app.color.text_on_brand')
                      : $r('app.color.brand_text'))
                    .backgroundColor(this.selectedIds.includes(contact.id)
                      ? $r('app.color.brand_primary')
                      : $r('app.color.brand_soft'))
                    .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                    .borderRadius(999)
                } else {
                  Text('发消息 ›')
                    .fontSize(12)
                    .fontColor($r('app.color.brand_primary'))
                }
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(14)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onClick(() => {
                if (this.mode === 'group') {
                  this.toggleSelect(contact.id);
                } else {
                  this.store.openDirectChat(contact.id).then((summary: ChatConversationSummary) => {
                    this.navPathStack.pop();
                    const param: RouteParamId = { id: summary.id };
                    this.navPathStack.pushPathByName('ChatThreadPage', param);
                  }).catch(() => {
                    this.store.showToast('打开私聊失败');
                  });
                }
              })
            }
          }, (c: ChatContact) => `${c.id}:${c.online}`)
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: this.store.bottomAvoidVp + 16 })
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
    }
    .hideTitleBar(true)
  }
}

@ComponentV2
export struct SettingsPasswordView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();
  @Local currentPassword: string = '';
  @Local newPassword: string = '';
  @Local confirmPassword: string = '';
  @Local submitting: boolean = false;
  @Local errorText: string = '';

  private async handleSave(): Promise<void> {
    if (this.currentPassword.length === 0 || this.newPassword.length < 6) {
      this.errorText = '请输入当前密码，且新密码不少于 6 位';
      return;
    }
    if (this.newPassword !== this.confirmPassword) {
      this.errorText = '两次输入的新密码不一致';
      return;
    }
    this.submitting = true;
    this.errorText = '';
    try {
      await this.store.changePassword(this.currentPassword, this.newPassword);
      this.navPathStack.pop();
    } catch (error) {
      this.errorText = (error as Error).message || '修改失败';
    } finally {
      this.submitting = false;
    }
  }

  build() {
    NavDestination() {
      Column() {
        Row() {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .onClick(() => this.navPathStack.pop())
          Text('修改登录密码')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
          Text('    ')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        Column() {
          Column({ space: 12 }) {
            TextInput({ placeholder: '当前密码', text: this.currentPassword })
              .type(InputType.Password)
              .height(46)
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onChange((v: string) => {
                this.currentPassword = v;
              })

            TextInput({ placeholder: '新密码（不少于 6 位）', text: this.newPassword })
              .type(InputType.Password)
              .height(46)
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onChange((v: string) => {
                this.newPassword = v;
              })

            TextInput({ placeholder: '再次输入新密码', text: this.confirmPassword })
              .type(InputType.Password)
              .height(46)
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onChange((v: string) => {
                this.confirmPassword = v;
              })

            if (this.errorText.length > 0) {
              Text(this.errorText)
                .fontSize(12)
                .fontColor($r('app.color.semantic_danger_text'))
                .width('100%')
            }

            Button(this.submitting ? '保存中…' : '保存新密码')
              .type(ButtonType.Capsule)
              .width('100%')
              .height(46)
              .fontSize(15)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .enabled(!this.submitting)
              .onClick(() => {
                this.handleSave().catch(() => {});
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(16)
          .border({ width: 1, color: $r('app.color.border_subtle') })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 16 })
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
    }
    .hideTitleBar(true)
  }
}
