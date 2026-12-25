import { FAMILY_FEATURE_CORE } from '../../common/constants';
import { recurringCountdown } from '../../common/countdown';
import { formatYmd } from '../../common/familyRules';
import { lunarDayLabel, lunarDayName, lunarMonthName, solarToLunar } from '../../common/lunar';
import { tagsFromDb } from '../../common/normalize';
import {
  describeRepeatMode,
  effectiveRecurringTrigger,
  formatRecurringAnniversary,
  formatRecurringEnd,
  formatRecurringRule,
  isRecurringEnded,
  isTodoOnTriggerRecurring
} from '../../common/recurrence';
import {
  addDays, compareBusinessDateTime, formatDate, formatRelativeBusinessTime, isSameLocalDay, now, parseBusinessDateTime
} from '../../common/time';
import { TaskItemCard } from '../../components/TaskItemCard';
import { FamilyEntry, FamilyOccurrenceRow } from '../../models/familyModels';
import { isKnownRepeatMode, parseRepeatMode, TaskStatus } from '../../models/kinds';
import { isTodoTask, SyncRecurringTaskRow, SyncTaskRow } from '../../models/syncModels';
import { AppStore, RouteParamId } from '../../stores/AppStore';
import { FamilyStore } from '../../stores/FamilyStore';

interface CalendarFamilyItem {
  key: string;
  row: FamilyOccurrenceRow;
  entry: FamilyEntry;
}

interface DayCell {
  offset: number;
  date: Date;
  dateKey: string;
  dayNum: string;
  weekLabel: string;
  lunarText: string;
  lunarFestival: boolean;
  count: number;
}

@ComponentV2
export struct TasksView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();
  @Local familyStore: FamilyStore = FamilyStore.obtain();
  @Local activeFilter: string = 'all';
  @Local selectedDayOffset: number = 0;

  private openRecurringEditor(id: string): void {
    const param: RouteParamId = { id: id };
    this.navPathStack.pushPathByName('RecurringDetailPage', param);
  }

  private getRecurringSubtitle(item: SyncRecurringTaskRow): string {
    const rule = formatRecurringRule(item);
    const endText = formatRecurringEnd(item);
    return endText.length > 0 ? `${rule} · ${endText}` : rule;
  }

  private getRecurringNextText(item: SyncRecurringTaskRow): string {
    if (!isKnownRepeatMode(parseRepeatMode(item.repeatMode))) {
      return '当前版本不支持调度';
    }
    if (item.isPaused && isRecurringEnded(item)) {
      return '已到结束条件，点击可重新配置';
    }
    const trigger = effectiveRecurringTrigger(item);
    if (trigger === null) {
      return item.isPaused ? '已暂停' : '暂无后续触发';
    }
    return `下次：${formatRelativeBusinessTime(trigger)}`;
  }

  private getPendingTasks(): SyncTaskRow[] {
    return this.store.tasks.filter((t: SyncTaskRow): boolean => t.status !== TaskStatus.COMPLETED && isTodoTask(t));
  }

  private getProjectChips(): string[] {
    const set = new Set<string>();
    const pending = this.getPendingTasks();
    for (let i = 0; i < pending.length; i++) {
      if (pending[i].project.length > 0) {
        set.add(pending[i].project);
      }
    }
    return Array.from(set).slice(0, 6);
  }

  private getFilteredTasks(): SyncTaskRow[] {
    const pending = this.getPendingTasks();
    let list: SyncTaskRow[] = [];
    if (this.activeFilter === 'urgent') {
      list = pending.filter((t: SyncTaskRow): boolean => t.urgent);
    } else if (this.activeFilter === 'high') {
      list = pending.filter((t: SyncTaskRow): boolean => t.priority >= 3);
    } else if (this.activeFilter.startsWith('proj:')) {
      const target = this.activeFilter.slice(5);
      list = pending.filter((t: SyncTaskRow): boolean => t.project === target);
    } else {
      list = pending.slice();
    }
    list.sort((a: SyncTaskRow, b: SyncTaskRow): number => {
      if (a.urgent !== b.urgent) {
        return a.urgent ? -1 : 1;
      }
      if (a.priority !== b.priority) {
        return b.priority - a.priority;
      }
      return compareBusinessDateTime(a.dueAt ?? a.reminderTime ?? '9999-12-31T23:59:59',
        b.dueAt ?? b.reminderTime ?? '9999-12-31T23:59:59');
    });
    return list;
  }

  private getUrgentCount(): number {
    return this.getPendingTasks().filter((t: SyncTaskRow): boolean => t.urgent).length;
  }

  private getWeekDays(): DayCell[] {
    const base = now();
    const weekNames: string[] = ['日', '一', '二', '三', '四', '五', '六'];
    const pending = this.getPendingTasks();
    const includeFamily = this.store.supportsFamilyFeature(FAMILY_FEATURE_CORE) &&
      this.store.showCalendarFamily && this.familyStore.boards.length > 0;
    const fromKey = formatDate(addDays(base, -1));
    const toKey = formatDate(addDays(base, 12));
    const familyRows = includeFamily ? this.familyStore.expandOccurrences(fromKey, toKey, formatYmd(base)) : [];
    const cells: DayCell[] = [];
    for (let offset = -1; offset <= 12; offset++) {
      const d = addDays(base, offset);
      const dKey = formatDate(d);
      let count = 0;
      for (let i = 0; i < pending.length; i++) {
        const dt = parseBusinessDateTime(pending[i].dueAt ?? pending[i].reminderTime);
        if (dt !== null && isSameLocalDay(dt, d)) {
          count++;
        }
      }
      if (includeFamily) {
        for (const r of familyRows) {
          if (r.startDate <= dKey && r.endDate >= dKey && !r.missed) {
            count++;
          }
        }
      }
      const lunar = lunarDayLabel(d);
      const cell: DayCell = {
        offset: offset,
        date: d,
        dateKey: formatDate(d),
        dayNum: `${d.getDate()}`,
        weekLabel: weekNames[d.getDay()],
        lunarText: lunar !== null ? lunar.text : '',
        lunarFestival: lunar !== null && lunar.festival,
        count: count
      };
      cells.push(cell);
    }
    return cells;
  }

  private getSelectedDayHeader(): string {
    const target = addDays(now(), this.selectedDayOffset);
    const solar = `${target.getFullYear()}年${target.getMonth() + 1}月${target.getDate()}日`;
    if (!this.store.showCalendarLunar) {
      return solar;
    }
    const lunar = solarToLunar(target);
    if (lunar === null) {
      return solar;
    }
    const label = lunarDayLabel(target);
    const festivalPart = label !== null && label.festival ? ` · ${label.text}` : '';
    return `${solar} · 农历${lunarMonthName(lunar.month, lunar.isLeap)}${lunarDayName(lunar.day)}${festivalPart}`;
  }

  private getSelectedDayTasks(): SyncTaskRow[] {
    const target = addDays(now(), this.selectedDayOffset);
    return this.getPendingTasks().filter((t: SyncTaskRow): boolean => {
      const dt = parseBusinessDateTime(t.dueAt ?? t.reminderTime);
      return dt !== null && isSameLocalDay(dt, target);
    });
  }

  private getSelectedDayFamilyItems(): CalendarFamilyItem[] {
    if (!this.store.supportsFamilyFeature(FAMILY_FEATURE_CORE) ||
      !this.store.showCalendarFamily || this.familyStore.boards.length === 0) {
      return [];
    }
    const targetKey = formatDate(addDays(now(), this.selectedDayOffset));
    const rows = this.familyStore.expandOccurrences(targetKey, targetKey, formatYmd(now()));
    const items: CalendarFamilyItem[] = [];
    for (const row of rows) {
      if (row.missed) {
        continue;
      }
      const board = this.familyStore.getBoardById(row.spaceId);
      const entry = board?.entries.find((e: FamilyEntry): boolean => e.id === row.entryId);
      if (entry !== undefined) {
        items.push({
          key: `cal-fam:${row.spaceId}:${row.entryId}:${row.occurrence}:${row.doneAt ?? ''}`,
          row: row,
          entry: entry
        });
      }
    }
    return items;
  }

  @Builder
  private buildSegmentPill(label: string, idx: number) {
    Text(label)
      .fontSize(13)
      .fontWeight(this.store.tasksSegmentIndex === idx ? FontWeight.Bold : FontWeight.Medium)
      .fontColor(this.store.tasksSegmentIndex === idx ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
      .backgroundColor(this.store.tasksSegmentIndex === idx ? $r('app.color.brand_primary') : Color.Transparent)
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .borderRadius(999)
      .onClick(() => {
        this.store.tasksSegmentIndex = idx;
      })
  }

  @Builder
  private buildFilterChip(label: string, key: string, danger: boolean = false) {
    Text(label)
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.activeFilter === key
        ? $r('app.color.text_on_brand')
        : (danger ? $r('app.color.semantic_danger_text') : $r('app.color.text_primary')))
      .backgroundColor(this.activeFilter === key
        ? $r('app.color.brand_primary')
        : (danger ? $r('app.color.semantic_danger_soft') : $r('app.color.bg_surface')))
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .borderRadius(999)
      .border({
        width: 1,
        color: this.activeFilter === key ? $r('app.color.brand_primary') : $r('app.color.border_subtle')
      })
      .onClick(() => {
        this.activeFilter = key;
      })
  }

  build() {
    Column() {
      // 顶部导航分段栏
      Row({ space: 10 }) {
        Row({ space: 2 }) {
          this.buildSegmentPill('待办', 0);
          this.buildSegmentPill('循环', 1);
          this.buildSegmentPill('日历', 2);
        }
        .padding(3)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(999)
        .border({ width: 1, color: $r('app.color.border_subtle') })

        Blank()

        if (this.store.tasksSegmentIndex === 1) {
          Button('+ 新建')
            .type(ButtonType.Capsule)
            .height(34)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .padding({ left: 12, right: 12 })
            .onClick(() => {
              this.openRecurringEditor('');
            })
        }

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

      if (this.store.tasksSegmentIndex === 0) {
        // 筛选芯片条
        Scroll() {
          Row({ space: 8 }) {
            this.buildFilterChip(`全部 (${this.getPendingTasks().length})`, 'all');
            this.buildFilterChip(`加急 (${this.getUrgentCount()})`, 'urgent', true);
            this.buildFilterChip('高优先', 'high');
            ForEach(this.getProjectChips(), (proj: string) => {
              this.buildFilterChip(`@${proj}`, `proj:${proj}`);
            }, (proj: string) => proj)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .margin({ bottom: 10 })

        if (this.getFilteredTasks().length === 0) {
          Column({ space: 8 }) {
            Text('当前筛选下暂无待办')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text('点击右下角 + 新建任务或切换其他筛选条件')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
          }
          .width('100%')
          .padding({ top: 64 })
          .alignItems(HorizontalAlign.Center)
        } else {
          List({ space: 10 }) {
            ForEach(this.getFilteredTasks(), (task: SyncTaskRow) => {
              ListItem() {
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
              }
            }, (task: SyncTaskRow) => `${task.id}:${task.updatedAt ?? ''}:${task.status}:${task.urgent}`)
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 16, right: 16, bottom: 96 })
          .scrollBar(BarState.Off)
        }
      } else if (this.store.tasksSegmentIndex === 1) {
        // 循环提醒列表
        if (this.store.recurrings.length === 0) {
          Column({ space: 10 }) {
            Text('暂无循环提醒')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text('点击下方按钮或右下角 + 创建循环提醒，云端多端实时同步')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
            Button('+ 新建循环提醒')
              .type(ButtonType.Capsule)
              .height(38)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .padding({ left: 18, right: 18 })
              .margin({ top: 6 })
              .onClick(() => {
                this.openRecurringEditor('');
              })
          }
          .width('100%')
          .padding({ top: 64, left: 24, right: 24 })
          .alignItems(HorizontalAlign.Center)
        } else {
          List({ space: 10 }) {
            ForEach(this.store.recurringSchedule, (item: SyncRecurringTaskRow) => {
              ListItem() {
                Column({ space: 8 }) {
                  Row({ space: 8 }) {
                    Text(item.description.length > 0 ? item.description : '未命名循环提醒')
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(item.isPaused ? $r('app.color.text_faint') : $r('app.color.text_title'))
                      .layoutWeight(1)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })

                    if (!isKnownRepeatMode(parseRepeatMode(item.repeatMode))) {
                      Text('只读模式')
                        .fontSize(11)
                        .fontColor($r('app.color.semantic_warning_text'))
                        .backgroundColor($r('app.color.semantic_warning_soft'))
                        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                        .borderRadius(999)
                    } else if (item.isPaused && isRecurringEnded(item)) {
                      Text('已结束')
                        .fontSize(11)
                        .fontColor($r('app.color.text_muted'))
                        .backgroundColor($r('app.color.bg_muted'))
                        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                        .borderRadius(999)
                    } else {
                      Button(item.isPaused ? '恢复' : '暂停')
                        .type(ButtonType.Capsule)
                        .height(26)
                        .fontSize(11)
                        .fontColor(item.isPaused ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                        .backgroundColor(item.isPaused ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                        .onClick(() => {
                          const original = this.store.getRecurringById(item.id);
                          if (original !== null) {
                            this.store.toggleRecurringPause(original).catch(() => {});
                          }
                        })
                    }
                  }
                  .width('100%')

                  Text(this.getRecurringSubtitle(item))
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')

                  Row({ space: 8 }) {
                    Text(describeRepeatMode(item.repeatMode))
                      .fontSize(11)
                      .fontColor($r('app.color.semantic_success_text'))
                      .backgroundColor($r('app.color.semantic_success_soft'))
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(999)

                    if (isTodoOnTriggerRecurring(item)) {
                      Text('待办')
                        .fontSize(11)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.semantic_warning_text'))
                        .backgroundColor($r('app.color.semantic_warning_soft'))
                        .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                        .borderRadius(999)
                    }

                    if (recurringCountdown(item).length > 0) {
                      Text(recurringCountdown(item))
                        .fontSize(11)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.brand_text'))
                        .backgroundColor($r('app.color.brand_soft'))
                        .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                        .borderRadius(999)
                    }

                    if (formatRecurringAnniversary(item).length > 0) {
                      Text(formatRecurringAnniversary(item))
                        .fontSize(11)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.semantic_violet_text'))
                        .backgroundColor($r('app.color.semantic_violet_soft'))
                        .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                        .borderRadius(999)
                    }

                    Text(this.getRecurringNextText(item))
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })

                    Text(isKnownRepeatMode(parseRepeatMode(item.repeatMode)) ? '编辑 ›' : '查看 ›')
                      .fontSize(12)
                      .fontColor($r('app.color.text_faint'))
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  if (tagsFromDb(item.tags).length > 0) {
                    Flex({ wrap: FlexWrap.Wrap }) {
                      ForEach(tagsFromDb(item.tags), (tag: string) => {
                        Text(`#${tag}`)
                          .fontSize(11)
                          .fontColor($r('app.color.text_muted'))
                          .backgroundColor($r('app.color.bg_muted'))
                          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                          .borderRadius(999)
                          .margin({ right: 6, top: 2 })
                      }, (tag: string) => tag)
                    }
                  }
                }
                .width('100%')
                .padding(14)
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(16)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .alignItems(HorizontalAlign.Start)
                .onClick(() => {
                  this.openRecurringEditor(item.id);
                })
              }
            }, (item: SyncRecurringTaskRow) =>
              `${item.id}:${item.updatedAt ?? ''}:${item.isPaused}:${item.nextTrigger}:${item.tempTrigger ?? ''}:${item.repeatOptions ?? ''}`)
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 16, right: 16, bottom: 96 })
          .scrollBar(BarState.Off)
        }
      } else {
        // 日历横滑日程视图
        Row({ space: 8 }) {
          Text(this.getSelectedDayHeader())
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_muted'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          if (this.store.supportsFamilyFeature(FAMILY_FEATURE_CORE) && this.familyStore.boards.length > 0) {
            Text(this.store.showCalendarFamily ? '隐藏家庭' : '显示家庭')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.store.showCalendarFamily
                ? $r('app.color.brand_text')
                : $r('app.color.text_muted'))
              .backgroundColor(this.store.showCalendarFamily
                ? $r('app.color.brand_soft')
                : $r('app.color.bg_surface'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(999)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onClick(() => {
                this.store.setShowCalendarFamily(!this.store.showCalendarFamily).catch(() => {});
              })
          }

          Text(this.store.showCalendarLunar ? '隐藏农历' : '显示农历')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.store.showCalendarLunar
              ? $r('app.color.brand_text')
              : $r('app.color.text_muted'))
            .backgroundColor(this.store.showCalendarLunar
              ? $r('app.color.brand_soft')
              : $r('app.color.bg_surface'))
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .borderRadius(999)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .onClick(() => {
              this.store.setShowCalendarLunar(!this.store.showCalendarLunar).catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 8 })

        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.getWeekDays(), (cell: DayCell) => {
              Column({ space: 3 }) {
                Text(cell.weekLabel)
                  .fontSize(11)
                  .fontColor(this.selectedDayOffset === cell.offset
                    ? $r('app.color.text_on_brand')
                    : $r('app.color.text_muted'))
                Text(cell.dayNum)
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.selectedDayOffset === cell.offset
                    ? $r('app.color.text_on_brand')
                    : $r('app.color.text_title'))
                if (this.store.showCalendarLunar && cell.lunarText.length > 0) {
                  Text(cell.lunarText)
                    .fontSize(10)
                    .fontWeight(cell.lunarFestival ? FontWeight.Medium : FontWeight.Regular)
                    .fontColor(this.selectedDayOffset === cell.offset
                      ? $r('app.color.text_on_brand')
                      : (cell.lunarFestival ? $r('app.color.semantic_danger_text') : $r('app.color.text_faint')))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Clip })
                }
                Circle()
                  .width(5)
                  .height(5)
                  .fill(cell.count > 0
                    ? (this.selectedDayOffset === cell.offset
                      ? $r('app.color.text_on_brand')
                      : $r('app.color.brand_primary'))
                    : Color.Transparent)
              }
              .width(52)
              .padding({ top: 9, bottom: 9 })
              .backgroundColor(this.selectedDayOffset === cell.offset
                ? $r('app.color.brand_primary')
                : $r('app.color.bg_surface'))
              .borderRadius(14)
              .border({
                width: 1,
                color: this.selectedDayOffset === cell.offset
                  ? $r('app.color.brand_primary')
                  : $r('app.color.border_subtle')
              })
              .onClick(() => {
                this.selectedDayOffset = cell.offset;
              })
            }, (cell: DayCell) => cell.dateKey)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .margin({ bottom: 12 })

        if (this.getSelectedDayTasks().length === 0 && this.getSelectedDayFamilyItems().length === 0) {
          Column({ space: 6 }) {
            Text('所选日期暂无日程与待办')
              .fontSize(14)
              .fontColor($r('app.color.text_muted'))
          }
          .width('100%')
          .padding({ top: 48 })
          .alignItems(HorizontalAlign.Center)
        } else {
          List({ space: 10 }) {
            ForEach(this.getSelectedDayFamilyItems(), (item: CalendarFamilyItem) => {
              ListItem() {
                Row({ space: 10 }) {
                  if (item.entry.kind === 'todo') {
                    Stack({ alignContent: Alignment.Center }) {
                      Circle()
                        .width(20)
                        .height(20)
                        .fill(item.row.doneAt !== null ? $r('app.color.semantic_success') : Color.Transparent)
                        .stroke(item.row.doneAt !== null ? $r('app.color.semantic_success') : $r('app.color.border_strong'))
                        .strokeWidth(1.6)
                      if (item.row.doneAt !== null) {
                        Text('✓')
                          .fontSize(11)
                          .fontColor($r('app.color.text_on_brand'))
                      }
                    }
                    .onClick(() => {
                      this.familyStore.completeEntry(item.row.spaceId, item.entry.id,
                        item.row.occurrence, item.row.doneAt === null).catch((err: Error) => {
                        this.store.showToast(err.message || '更新失败');
                      });
                    })
                  }
                  Column({ space: 3 }) {
                    Row({ space: 6 }) {
                      Text(item.entry.title)
                        .fontSize(15)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(item.row.doneAt !== null ? $r('app.color.text_muted') : $r('app.color.text_title'))
                        .decoration({ type: item.row.doneAt !== null ? TextDecorationType.LineThrough : TextDecorationType.None })
                        .layoutWeight(1)
                        .maxLines(1)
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
                    Text(`${item.entry.startTime ?? '全天'} · ${item.row.spaceName}${item.entry.location.length > 0 ? ' · ' + item.entry.location : ''}`)
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')
                .padding(14)
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(16)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onClick(() => {
                  this.store.openWorkbenchTarget({
                    app: 'family',
                    spaceId: item.row.spaceId,
                    page: item.entry.kind === 'todo' ? 'todos' : 'calendar',
                    date: item.row.startDate,
                    entryId: item.entry.id,
                    occurrence: item.row.occurrence
                  });
                })
              }
            }, (item: CalendarFamilyItem) => item.key)

            ForEach(this.getSelectedDayTasks(), (task: SyncTaskRow) => {
              ListItem() {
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
              }
            }, (task: SyncTaskRow) => `${task.id}:${task.updatedAt ?? ''}`)
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 16, right: 16, bottom: 96 })
          .scrollBar(BarState.Off)
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
  }
}
