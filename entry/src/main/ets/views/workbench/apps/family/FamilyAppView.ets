// 家庭日历工作台应用主视图（v3.2.27）：家庭切换、快速添加、月历日程、共同待办、家人与动态回收站。

import { FAMILY_OCCURRENCE_ONCE } from '../../../../common/constants';
import {
  addYmdDays,
  bucketFamilyOccurrencesByDay,
  buildDoneMap,
  currentFamilyTodo,
  daysBetweenYmd,
  FAMILY_WEEKDAY_NAMES,
  FamilyDayBucketItem,
  familyDayText,
  familyDayTitle,
  familyRuleText,
  familyWhenText,
  formatYmd,
  isCompletionDone,
  isFamilyEntryMine,
  isFamilyPersonActive,
  parseYmd
} from '../../../../common/familyRules';
import { FamilyQuickEntry, parseFamilyQuickInput } from '../../../../common/familyQuick';
import { lunarDayLabel } from '../../../../common/lunar';
import { generateUuidV4, now } from '../../../../common/time';
import {
  FamilyBoardData,
  FamilyEntry,
  FamilyOccurrenceRow,
  FamilyPerson
} from '../../../../models/familyModels';
import { InventorySpace } from '../../../../models/inventoryModels';
import { AppStore } from '../../../../stores/AppStore';
import { FamilyStore } from '../../../../stores/FamilyStore';
import {
  FamilyEntryDetailSheet,
  FamilyEntryEditorSheet,
  FamilyHistorySheet,
  FamilyPeopleSheet
} from './FamilyEditorSheets';
import { entryPeopleSummary, familyColorResource, primaryEntryColor } from './FamilyHelper';

interface CalendarDayCell {
  ymd: string;
  dayNumber: number;
  inMonth: boolean;
  isToday: boolean;
  lunarText: string;
  dotColors: string[];
}

interface FamilyTodoListItem {
  key: string;
  entry: FamilyEntry;
  occurrence: string;
  date: string | null;
  overdue: boolean;
  done: boolean;
  mine: boolean;
}

type FamilySheetKind = 'none' | 'editor' | 'detail' | 'people' | 'history' | 'createSpace';

@ComponentV2
export struct FamilyAppView {
  @Local familyStore: FamilyStore = FamilyStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local activeTab: 'calendar' | 'todos' = 'calendar';
  @Local viewYear: number = now().getFullYear();
  @Local viewMonth: number = now().getMonth() + 1;
  @Local selectedDate: string = formatYmd(now());
  @Local personFilter: string = 'all'; // 'all' | 'mine' | personId
  @Local showCompletedTodos: boolean = false;

  @Local quickInput: string = '';
  @Local quickSubmitting: boolean = false;

  @Local sheetOpen: boolean = false;
  @Local activeSheet: FamilySheetKind = 'none';
  @Local editingEntry: FamilyEntry | null = null;
  @Local detailEntry: FamilyEntry | null = null;
  @Local selectedOccurrenceKey: string = FAMILY_OCCURRENCE_ONCE;
  @Local selectedOccurrenceDate: string = '';
  @Local selectedOccurrenceDone: boolean = false;
  @Local pendingQuickDraft: FamilyQuickEntry | null = null;
  @Local historyInitialMode: 'activity' | 'trash' = 'activity';
  @Local newFamilyName: string = '';
  @Local creatingFamily: boolean = false;
  private sheetVisibleCount: number = 0;

  aboutToAppear(): void {
    this.familyStore.init().then(() => {
      this.consumePendingTarget();
    }).catch(() => {});
  }

  @Monitor('appStore.workbenchTargetVersion', 'familyStore.dataVersion')
  onTargetOrDataChanged(): void {
    this.consumePendingTarget();
  }

  private consumePendingTarget(): void {
    const target = this.appStore.peekWorkbenchTarget('family');
    if (target === null) {
      return;
    }
    // 编辑弹窗打开时不强行切换，避免丢失用户输入。
    if (this.sheetOpen && this.activeSheet === 'editor') {
      return;
    }
    this.appStore.consumeWorkbenchTarget('family');
    if (target.spaceId !== undefined && target.spaceId.length > 0) {
      this.familyStore.selectSpace(target.spaceId);
    }
    if (target.page === 'todos' || target.page === 'calendar') {
      this.activeTab = target.page;
    }
    if (target.date !== undefined && target.date.length > 0 && parseYmd(target.date) !== null) {
      const d = parseYmd(target.date)!;
      this.viewYear = d.getFullYear();
      this.viewMonth = d.getMonth() + 1;
      this.selectedDate = target.date;
    }
    if (target.add === true) {
      this.openEditor(null, FAMILY_OCCURRENCE_ONCE, '', null);
      return;
    }
    if (target.entryId !== undefined && target.entryId.length > 0) {
      const board = this.familyStore.currentBoard();
      const entry = board?.entries.find((e: FamilyEntry): boolean => e.id === target.entryId) ?? null;
      if (board !== null && entry !== null) {
        const occ = target.occurrence !== undefined && target.occurrence.length > 0 ?
          target.occurrence : FAMILY_OCCURRENCE_ONCE;
        const doneMap = buildDoneMap(board.completions);
        this.openDetail(entry, occ, target.date ?? entry.startDate ?? '', isCompletionDone(doneMap, entry.id, occ));
      }
    }
  }

  private openSheet(kind: FamilySheetKind): void {
    this.activeSheet = kind;
    this.sheetOpen = true;
  }

  private resetSheetState(): void {
    this.activeSheet = 'none';
    this.editingEntry = null;
    this.detailEntry = null;
    this.pendingQuickDraft = null;
  }

  private closeSheet(): void {
    this.sheetOpen = false;
  }

  private openEditor(entry: FamilyEntry | null, occKey: string, occDate: string, draft: FamilyQuickEntry | null): void {
    if (this.familyStore.isReadonly()) {
      this.appStore.showToast('离线状态仅可查看');
      return;
    }
    this.editingEntry = entry;
    this.selectedOccurrenceKey = occKey;
    this.selectedOccurrenceDate = occDate;
    this.pendingQuickDraft = draft;
    this.openSheet('editor');
  }

  private openDetail(entry: FamilyEntry, occKey: string, occDate: string, done: boolean): void {
    this.detailEntry = entry;
    this.selectedOccurrenceKey = occKey;
    this.selectedOccurrenceDate = occDate;
    this.selectedOccurrenceDone = done;
    this.openSheet('detail');
  }

  private shiftMonth(delta: number): void {
    const d = new Date(this.viewYear, this.viewMonth - 1 + delta, 1);
    this.viewYear = d.getFullYear();
    this.viewMonth = d.getMonth() + 1;
  }

  private jumpToday(): void {
    const t = now();
    this.viewYear = t.getFullYear();
    this.viewMonth = t.getMonth() + 1;
    this.selectedDate = formatYmd(t);
  }

  private getQuickPreview(board: FamilyBoardData): FamilyQuickEntry | null {
    if (this.quickInput.trim().length === 0) {
      return null;
    }
    return parseFamilyQuickInput(this.quickInput, {
      people: board.people,
      ref: now(),
      defaultDate: this.activeTab === 'calendar' ? this.selectedDate : null
    });
  }

  private async submitQuickInput(board: FamilyBoardData): Promise<void> {
    if (this.quickSubmitting || this.familyStore.isReadonly()) {
      return;
    }
    const preview = this.getQuickPreview(board);
    if (preview === null || preview.title.length === 0) {
      this.appStore.showToast('请输入具体内容');
      return;
    }
    this.quickSubmitting = true;
    try {
      await this.familyStore.createEntry(board.spaceId, {
        id: generateUuidV4(),
        kind: preview.kind,
        title: preview.title,
        location: '',
        note: '',
        startDate: preview.startDate,
        startTime: preview.startTime,
        endDate: preview.endDate,
        endTime: preview.endTime,
        rule: preview.rule,
        people: preview.people,
        reminders: preview.reminders
      });
      this.quickInput = '';
      if (preview.warning.length > 0) {
        this.appStore.showToast(preview.warning);
      } else {
        this.appStore.showToast(preview.kind === 'event' ? '已添加日程' : '已添加待办');
      }
    } catch (error) {
      this.appStore.showToast((error as Error).message || '添加失败');
    } finally {
      this.quickSubmitting = false;
    }
  }

  private async handleCreateSpace(): Promise<void> {
    const name = this.newFamilyName.trim();
    if (name.length === 0 || this.creatingFamily) {
      return;
    }
    this.creatingFamily = true;
    try {
      await this.familyStore.createFamilySpace(name);
      this.newFamilyName = '';
      this.closeSheet();
      this.appStore.showToast('已创建家庭');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '创建家庭失败');
    } finally {
      this.creatingFamily = false;
    }
  }

  private buildMonthRange(): [string, string] {
    const first = new Date(this.viewYear, this.viewMonth - 1, 1);
    const offset = (first.getDay() + 6) % 7;
    const gridStart = new Date(this.viewYear, this.viewMonth - 1, 1 - offset);
    const startYmd = formatYmd(gridStart);
    const endYmd = addYmdDays(startYmd, 41);
    return [startYmd, endYmd];
  }

  private buildEntryMap(board: FamilyBoardData): Map<string, FamilyEntry> {
    const map = new Map<string, FamilyEntry>();
    for (const entry of board.entries) {
      map.set(board.spaceId + '|' + entry.id, entry);
      map.set(entry.id, entry);
    }
    return map;
  }

  private getMonthBuckets(board: FamilyBoardData): Map<string, FamilyDayBucketItem[]> {
    const range = this.buildMonthRange();
    const rows = this.familyStore.expandOccurrences(range[0], range[1], formatYmd(now()), board.spaceId);
    const filtered = this.filterOccurrenceRows(board, rows);
    return bucketFamilyOccurrencesByDay(filtered, this.buildEntryMap(board), range[0], range[1]);
  }

  private filterOccurrenceRows(board: FamilyBoardData, rows: FamilyOccurrenceRow[]): FamilyOccurrenceRow[] {
    if (this.personFilter === 'all') {
      return rows;
    }
    const entryMap = this.buildEntryMap(board);
    return rows.filter((row: FamilyOccurrenceRow): boolean => {
      if (this.personFilter === 'mine') {
        return row.mine;
      }
      const entry = entryMap.get(row.entryId);
      return entry !== undefined && (entry.people.length === 0 || entry.people.includes(this.personFilter));
    });
  }

  private buildMonthCells(board: FamilyBoardData, buckets: Map<string, FamilyDayBucketItem[]>): CalendarDayCell[] {
    const range = this.buildMonthRange();
    const today = formatYmd(now());
    const cells: CalendarDayCell[] = [];
    for (let i = 0; i < 42; i++) {
      const ymd = i === 0 ? range[0] : addYmdDays(range[0], i);
      const d = parseYmd(ymd)!;
      const items = buckets.get(ymd) ?? [];
      const colors: string[] = [];
      for (const item of items) {
        const c = primaryEntryColor(item.entry, board.people);
        if (!colors.includes(c)) {
          colors.push(c);
          if (colors.length >= 3) {
            break;
          }
        }
      }
      const lunar = this.appStore.showCalendarLunar ? lunarDayLabel(d) : null;
      cells.push({
        ymd: ymd,
        dayNumber: d.getDate(),
        inMonth: d.getMonth() + 1 === this.viewMonth,
        isToday: ymd === today,
        lunarText: lunar !== null ? lunar.text : '',
        dotColors: colors
      });
    }
    return cells;
  }

  private getTodoItems(board: FamilyBoardData): FamilyTodoListItem[] {
    const today = formatYmd(now());
    const userId = this.appStore.userId;
    const doneMap = buildDoneMap(board.completions);
    const items: FamilyTodoListItem[] = [];
    for (const entry of board.entries) {
      if (entry.deletedAt !== null || entry.kind !== 'todo') {
        continue;
      }
      const mine = isFamilyEntryMine(board, entry, userId);
      if (this.personFilter === 'mine' && !mine) {
        continue;
      }
      if (this.personFilter !== 'all' && this.personFilter !== 'mine' &&
        entry.people.length > 0 && !entry.people.includes(this.personFilter)) {
        continue;
      }
      const state = currentFamilyTodo(entry, doneMap, today);
      if (state !== null) {
        items.push({
          key: `${entry.id}:${state.key}`,
          entry: entry,
          occurrence: state.key,
          date: state.date,
          overdue: state.date !== null && state.date < today,
          done: false,
          mine: mine
        });
      } else if (this.showCompletedTodos && entry.rule === null && isCompletionDone(doneMap, entry.id, FAMILY_OCCURRENCE_ONCE)) {
        items.push({
          key: `${entry.id}:done`,
          entry: entry,
          occurrence: FAMILY_OCCURRENCE_ONCE,
          date: entry.startDate,
          overdue: false,
          done: true,
          mine: mine
        });
      }
    }
    items.sort((a: FamilyTodoListItem, b: FamilyTodoListItem): number => {
      if (a.done !== b.done) {
        return a.done ? 1 : -1;
      }
      if (a.overdue !== b.overdue) {
        return a.overdue ? -1 : 1;
      }
      const da = a.date ?? '9999-99-99';
      const db = b.date ?? '9999-99-99';
      return da.localeCompare(db) || a.entry.createdAt.localeCompare(b.entry.createdAt);
    });
    return items;
  }

  private async toggleTodoDone(board: FamilyBoardData, entryId: string, occurrence: string, done: boolean): Promise<void> {
    if (this.familyStore.isReadonly()) {
      this.appStore.showToast('离线状态仅可查看');
      return;
    }
    try {
      await this.familyStore.completeEntry(board.spaceId, entryId, occurrence, done);
    } catch (error) {
      this.appStore.showToast((error as Error).message || '更新失败');
    }
  }

  @Builder
  private buildActiveSheet() {
    if (this.activeSheet === 'createSpace') {
      Column({ space: 14 }) {
        Row() {
          Text('创建家庭')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .layoutWeight(1)
          Button('取消')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .backgroundColor($r('app.color.bg_muted'))
            .onClick(() => this.closeSheet())
        }
        .width('100%')

        Text('家庭与「物品管理」共用，建好后可在两边一起管理日程、共同待办与物品。')
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
          .width('100%')

        TextInput({ placeholder: '输入家庭名称，如：我们的小家', text: this.newFamilyName })
          .height(44)
          .fontSize(15)
          .fontColor($r('app.color.text_title'))
          .backgroundColor($r('app.color.bg_input'))
          .borderRadius(12)
          .onChange((val: string) => {
            this.newFamilyName = val;
          })

        Button(this.creatingFamily ? '创建中…' : '创建家庭')
          .width('100%')
          .height(42)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .borderRadius(12)
          .enabled(!this.creatingFamily && this.newFamilyName.trim().length > 0)
          .onClick(() => {
            this.handleCreateSpace().catch(() => {});
          })
      }
      .width('100%')
      .padding(16)
      .backgroundColor($r('app.color.bg_surface'))
    } else if (this.familyStore.currentBoard() !== null) {
      if (this.activeSheet === 'editor') {
        FamilyEntryEditorSheet({
          board: this.familyStore.currentBoard()!,
          editingEntry: this.editingEntry,
          occurrenceKey: this.selectedOccurrenceKey,
          occurrenceDate: this.selectedOccurrenceDate,
          quickDraft: this.pendingQuickDraft,
          defaultDate: this.selectedDate,
          onSaved: () => {},
          onClose: () => this.closeSheet()
        })
      } else if (this.activeSheet === 'detail' && this.detailEntry !== null) {
        FamilyEntryDetailSheet({
          board: this.familyStore.currentBoard()!,
          entry: this.detailEntry,
          occurrenceKey: this.selectedOccurrenceKey,
          occurrenceDate: this.selectedOccurrenceDate,
          done: this.selectedOccurrenceDone,
          onEdit: (entry: FamilyEntry, occKey: string, occDate: string) => {
            this.openEditor(entry, occKey, occDate, null);
          },
          onClose: () => this.closeSheet()
        })
      } else if (this.activeSheet === 'people') {
        FamilyPeopleSheet({
          board: this.familyStore.currentBoard()!,
          onClose: () => this.closeSheet()
        })
      } else if (this.activeSheet === 'history') {
        FamilyHistorySheet({
          spaceId: this.familyStore.currentBoard()!.spaceId,
          initialMode: this.historyInitialMode,
          onClose: () => this.closeSheet()
        })
      }
    }
  }

  build() {
    Column() {
      if (this.familyStore.phase === 'loading' && this.familyStore.boards.length === 0) {
        Column({ space: 10 }) {
          Text('正在加载家庭日历…')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.familyStore.phase === 'unsupported') {
        Column({ space: 10 }) {
          Text('当前服务器暂未开启家庭日历')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_title'))
          Text('请将服务端升级至 v3.2.27 及以上并启用 FAMILY_ENABLED')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .padding(24)
        .justifyContent(FlexAlign.Center)
      } else if (this.familyStore.phase === 'empty' || this.familyStore.currentBoard() === null) {
        Column({ space: 12 }) {
          Text('还没有加入任何家庭')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Text('创建家庭或接受家人的邀请后，即可一起共用日历与待办。')
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
            .textAlign(TextAlign.Center)
          if (this.familyStore.online) {
            Button('创建家庭')
              .type(ButtonType.Capsule)
              .height(38)
              .fontSize(14)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .padding({ left: 20, right: 20 })
              .onClick(() => this.openSheet('createSpace'))
          } else {
            Button('重试加载')
              .type(ButtonType.Capsule)
              .height(36)
              .fontSize(13)
              .fontColor($r('app.color.brand_text'))
              .backgroundColor($r('app.color.brand_soft'))
              .onClick(() => {
                this.familyStore.refresh().catch(() => {});
              })
          }
        }
        .width('100%')
        .layoutWeight(1)
        .padding(24)
        .justifyContent(FlexAlign.Center)
      } else {
        this.buildMainContent(this.familyStore.currentBoard()!)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
    .bindSheet(this.sheetOpen!!, this.buildActiveSheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: false,
      dragBar: true,
      backgroundColor: $r('app.color.bg_surface'),
      onWillAppear: () => {
        this.sheetVisibleCount++;
      },
      onDisappear: () => {
        this.sheetVisibleCount = Math.max(0, this.sheetVisibleCount - 1);
        if (this.sheetVisibleCount === 0) {
          this.sheetOpen = false;
          this.resetSheetState();
        }
      }
    })
  }

  @Builder
  private buildMainContent(board: FamilyBoardData) {
    Column({ space: 10 }) {
      // 家庭切换栏 + 工具按钮
      Row({ space: 6 }) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.familyStore.spaces, (space: InventorySpace) => {
              Text(space.name)
                .fontSize(13)
                .fontWeight(board.spaceId === space.id ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(board.spaceId === space.id ? $r('app.color.brand_text') : $r('app.color.text_primary'))
                .backgroundColor(board.spaceId === space.id ? $r('app.color.brand_soft') : $r('app.color.bg_surface'))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(999)
                .border({
                  width: 1,
                  color: board.spaceId === space.id ? $r('app.color.brand_border') : $r('app.color.border_subtle')
                })
                .onClick(() => {
                  this.familyStore.selectSpace(space.id);
                  this.personFilter = 'all';
                })
            }, (space: InventorySpace) => space.id)

            if (this.familyStore.online && this.familyStore.spaces.length < 5) {
              Text('+ 建家庭')
                .fontSize(12)
                .fontColor($r('app.color.brand_primary'))
                .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                .onClick(() => this.openSheet('createSpace'))
            }
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .layoutWeight(1)

        Text('家人')
          .fontSize(12)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_surface'))
          .padding({ left: 9, right: 9, top: 6, bottom: 6 })
          .borderRadius(999)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .onClick(() => this.openSheet('people'))

        Text('动态')
          .fontSize(12)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_surface'))
          .padding({ left: 9, right: 9, top: 6, bottom: 6 })
          .borderRadius(999)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .onClick(() => {
            this.historyInitialMode = 'activity';
            this.openSheet('history');
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 8 })

      if (!this.familyStore.online) {
        Row({ space: 6 }) {
          Text('当前离线，仅显示缓存数据')
            .fontSize(12)
            .fontColor($r('app.color.semantic_warning_text'))
            .layoutWeight(1)
          Text('重试')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_primary'))
            .onClick(() => {
              this.familyStore.refresh().catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 6, bottom: 6 })
        .backgroundColor($r('app.color.semantic_warning_soft'))
      }

      // 快速添加栏
      if (!this.familyStore.isReadonly()) {
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            TextInput({ placeholder: '快速添加：如“周六下午3点 带小明看牙”', text: this.quickInput })
              .layoutWeight(1)
              .height(38)
              .fontSize(13)
              .fontColor($r('app.color.text_title'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(10)
              .onChange((val: string) => {
                this.quickInput = val;
              })
              .onSubmit(() => {
                this.submitQuickInput(board).catch(() => {});
              })
            Button(this.quickInput.trim().length > 0 ? '添加' : '+ 新建')
              .type(ButtonType.Capsule)
              .height(36)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .enabled(!this.quickSubmitting)
              .onClick(() => {
                if (this.quickInput.trim().length > 0) {
                  this.submitQuickInput(board).catch(() => {});
                } else {
                  this.openEditor(null, FAMILY_OCCURRENCE_ONCE, '', null);
                }
              })
          }
          .width('100%')

          if (this.getQuickPreview(board) !== null) {
            this.buildQuickPreviewBar(board, this.getQuickPreview(board)!)
          }
        }
        .width('100%')
        .padding({ left: 14, right: 14 })
      }

      // 视图切换 + 家人筛选
      Row({ space: 8 }) {
        Row({ space: 4 }) {
          this.buildSubTab('calendar', '日历')
          this.buildSubTab('todos', '共同待办')
        }
        .padding(3)
        .backgroundColor($r('app.color.bg_muted'))
        .borderRadius(999)

        Scroll() {
          Row({ space: 6 }) {
            this.buildPersonFilterChip('all', '全部', '')
            this.buildPersonFilterChip('mine', '与我有关', '')
            ForEach(board.people.filter((p: FamilyPerson): boolean => isFamilyPersonActive(p)), (p: FamilyPerson) => {
              this.buildPersonFilterChip(p.id, p.name, p.color)
            }, (p: FamilyPerson) => p.id)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 14, right: 14 })

      // 主内容区
      if (this.activeTab === 'calendar') {
        this.buildCalendarPane(board)
      } else {
        this.buildTodosPane(board)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private buildQuickPreviewBar(board: FamilyBoardData, preview: FamilyQuickEntry) {
    Row({ space: 6 }) {
      Text(preview.kind === 'event' ? '日程' : '待办')
        .fontSize(11)
        .fontColor($r('app.color.brand_text'))
        .backgroundColor($r('app.color.brand_soft'))
        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
        .borderRadius(6)
      Text(preview.startDate !== null
        ? familyWhenText(preview.startTime, preview.endTime, preview.startDate, preview.endDate, formatYmd(now()))
        : '无日期')
        .fontSize(11)
        .fontColor($r('app.color.text_muted'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      Text('详细编辑')
        .fontSize(11)
        .fontColor($r('app.color.brand_primary'))
        .onClick(() => {
          this.openEditor(null, FAMILY_OCCURRENCE_ONCE, '', preview);
          this.quickInput = '';
        })
    }
    .width('100%')
    .padding({ left: 4, right: 4 })
  }

  @Builder
  private buildSubTab(key: 'calendar' | 'todos', label: string) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.activeTab === key ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.activeTab === key ? $r('app.color.text_title') : $r('app.color.text_muted'))
      .backgroundColor(this.activeTab === key ? $r('app.color.bg_surface') : Color.Transparent)
      .padding({ left: 12, right: 12, top: 5, bottom: 5 })
      .borderRadius(999)
      .onClick(() => {
        this.activeTab = key;
      })
  }

  @Builder
  private buildPersonFilterChip(key: string, label: string, color: string) {
    Row({ space: 4 }) {
      if (color.length > 0) {
        Circle()
          .width(7)
          .height(7)
          .fill(familyColorResource(color))
      }
      Text(label)
        .fontSize(12)
        .fontColor(this.personFilter === key ? $r('app.color.brand_text') : $r('app.color.text_muted'))
    }
    .padding({ left: 9, right: 9, top: 5, bottom: 5 })
    .borderRadius(999)
    .backgroundColor(this.personFilter === key ? $r('app.color.brand_soft') : $r('app.color.bg_surface'))
    .border({
      width: 1,
      color: this.personFilter === key ? $r('app.color.brand_border') : $r('app.color.border_subtle')
    })
    .onClick(() => {
      this.personFilter = key;
    })
  }

  @Builder
  private buildCalendarPane(board: FamilyBoardData) {
    Scroll() {
      Column({ space: 12 }) {
        // 月份导航 + 网格
        Column({ space: 8 }) {
          Row() {
            Text('‹')
              .fontSize(18)
              .fontColor($r('app.color.text_primary'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .onClick(() => this.shiftMonth(-1))
            Text(`${this.viewYear}年${this.viewMonth}月`)
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
              .layoutWeight(1)
              .textAlign(TextAlign.Center)
            Text('今天')
              .fontSize(12)
              .fontColor($r('app.color.brand_primary'))
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .onClick(() => this.jumpToday())
            Text('›')
              .fontSize(18)
              .fontColor($r('app.color.text_primary'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .onClick(() => this.shiftMonth(1))
          }
          .width('100%')

          Row() {
            ForEach(Array.from(FAMILY_WEEKDAY_NAMES), (w: string) => {
              Text(w)
                .layoutWeight(1)
                .textAlign(TextAlign.Center)
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
            }, (w: string) => w)
          }
          .width('100%')

          this.buildCalendarGrid(board)
        }
        .width('100%')
        .padding(12)
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(14)
        .border({ width: 1, color: $r('app.color.border_subtle') })

        // 选中日安排
        this.buildSelectedDaySection(board)
      }
      .width('100%')
      .padding({ left: 14, right: 14, bottom: 24 })
    }
    .layoutWeight(1)
    .width('100%')
  }

  @Builder
  private buildCalendarGrid(board: FamilyBoardData) {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.buildMonthCells(board, this.getMonthBuckets(board)), (cell: CalendarDayCell) => {
        Column({ space: 2 }) {
          Text(`${cell.dayNumber}`)
            .fontSize(13)
            .fontWeight(cell.isToday || cell.ymd === this.selectedDate ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(cell.ymd === this.selectedDate
              ? $r('app.color.text_on_brand')
              : (cell.isToday
                ? $r('app.color.brand_primary')
                : (cell.inMonth ? $r('app.color.text_title') : $r('app.color.text_faint'))))
          if (cell.lunarText.length > 0) {
            Text(cell.lunarText)
              .fontSize(9)
              .fontColor(cell.ymd === this.selectedDate ? $r('app.color.text_on_brand') : $r('app.color.text_faint'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          Row({ space: 2 }) {
            ForEach(cell.dotColors, (color: string) => {
              Circle()
                .width(5)
                .height(5)
                .fill(cell.ymd === this.selectedDate ? $r('app.color.text_on_brand') : familyColorResource(color))
            }, (color: string) => color)
          }
          .height(6)
        }
        .width('14.28%')
        .padding({ top: 5, bottom: 5 })
        .borderRadius(10)
        .backgroundColor(cell.ymd === this.selectedDate ? $r('app.color.brand_primary') : Color.Transparent)
        .onClick(() => {
          this.selectedDate = cell.ymd;
        })
      }, (cell: CalendarDayCell) => `${cell.ymd}:${cell.dotColors.join(',')}:${this.selectedDate === cell.ymd ? 1 : 0}`)
    }
    .width('100%')
  }

  @Builder
  private buildSelectedDaySection(board: FamilyBoardData) {
    Column({ space: 8 }) {
      Row() {
        Text(familyDayTitle(this.selectedDate))
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
        Blank()
        if (!this.familyStore.isReadonly()) {
          Text('+ 添加到当天')
            .fontSize(12)
            .fontColor($r('app.color.brand_primary'))
            .onClick(() => this.openEditor(null, FAMILY_OCCURRENCE_ONCE, '', null))
        }
      }
      .width('100%')

      if ((this.getMonthBuckets(board).get(this.selectedDate) ?? []).length === 0) {
        Text('这一天没有家庭安排')
          .fontSize(13)
          .fontColor($r('app.color.text_muted'))
          .padding({ top: 18, bottom: 18 })
          .width('100%')
          .textAlign(TextAlign.Center)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(12)
      } else {
        ForEach(this.getMonthBuckets(board).get(this.selectedDate) ?? [], (item: FamilyDayBucketItem) => {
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
                this.toggleTodoDone(board, item.entry.id, item.row.occurrence, item.row.doneAt === null).catch(() => {});
              })
            } else {
              Row()
                .width(4)
                .height(34)
                .borderRadius(2)
                .backgroundColor(familyColorResource(primaryEntryColor(item.entry, board.people)))
            }

            Column({ space: 3 }) {
              Text(item.entry.title)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(item.row.doneAt !== null ? $r('app.color.text_muted') : $r('app.color.text_title'))
                .decoration({ type: item.row.doneAt !== null ? TextDecorationType.LineThrough : TextDecorationType.None })
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(`${item.allDay ? '全天' : item.time}${item.entry.location.length > 0 ? ' · ' + item.entry.location : ''} · ${entryPeopleSummary(item.entry, board.people)}`)
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            if (item.entry.rule !== null) {
              Text('重复')
                .fontSize(10)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(6)
            }
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(12)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .onClick(() => {
            this.openDetail(item.entry, item.row.occurrence, item.row.startDate, item.row.doneAt !== null);
          })
        }, (item: FamilyDayBucketItem) => `${item.key}:${item.row.doneAt ?? ''}:${item.entry.updatedAt}`)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private buildTodosPane(board: FamilyBoardData) {
    Column({ space: 8 }) {
      Row() {
        Text(`未完成 ${this.getTodoItems(board).filter((t: FamilyTodoListItem): boolean => !t.done).length} 项`)
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
        Blank()
        Text(this.showCompletedTodos ? '隐藏已完成' : '显示已完成')
          .fontSize(12)
          .fontColor($r('app.color.brand_primary'))
          .onClick(() => {
            this.showCompletedTodos = !this.showCompletedTodos;
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14 })

      if (this.getTodoItems(board).length === 0) {
        Column({ space: 8 }) {
          Text('暂无共同待办')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List({ space: 8 }) {
          ForEach(this.getTodoItems(board), (item: FamilyTodoListItem) => {
            ListItem() {
              Row({ space: 10 }) {
                Stack({ alignContent: Alignment.Center }) {
                  Circle()
                    .width(22)
                    .height(22)
                    .fill(item.done ? $r('app.color.semantic_success') : Color.Transparent)
                    .stroke(item.done ? $r('app.color.semantic_success') :
                      (item.overdue ? $r('app.color.semantic_danger') : $r('app.color.border_strong')))
                    .strokeWidth(1.6)
                  if (item.done) {
                    Text('✓')
                      .fontSize(12)
                      .fontColor($r('app.color.text_on_brand'))
                  }
                }
                .onClick(() => {
                  this.toggleTodoDone(board, item.entry.id, item.occurrence, !item.done).catch(() => {});
                })

                Column({ space: 4 }) {
                  Text(item.entry.title)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(item.done ? $r('app.color.text_muted') : $r('app.color.text_title'))
                    .decoration({ type: item.done ? TextDecorationType.LineThrough : TextDecorationType.None })
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Row({ space: 6 }) {
                    if (item.date !== null) {
                      Text(item.overdue
                        ? `逾期 ${daysBetweenYmd(item.date, formatYmd(now()))} 天`
                        : `${familyDayText(item.date, formatYmd(now()))}${item.entry.startTime !== null ? ' ' + item.entry.startTime : ''}`)
                        .fontSize(11)
                        .fontColor(item.overdue ? $r('app.color.semantic_danger_text') : $r('app.color.text_muted'))
                    }
                    Text(entryPeopleSummary(item.entry, board.people))
                      .fontSize(11)
                      .fontColor($r('app.color.text_muted'))
                    if (item.entry.rule !== null) {
                      Text(familyRuleText(item.entry.rule, item.entry.startDate))
                        .fontSize(11)
                        .fontColor($r('app.color.brand_text'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Circle()
                  .width(8)
                  .height(8)
                  .fill(familyColorResource(primaryEntryColor(item.entry, board.people)))
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(12)
              .border({
                width: 1,
                color: item.overdue && !item.done ? $r('app.color.semantic_danger_border') : $r('app.color.border_subtle')
              })
              .onClick(() => {
                this.openDetail(item.entry, item.occurrence, item.date ?? '', item.done);
              })
            }
          }, (item: FamilyTodoListItem) => `${item.key}:${item.done ? 1 : 0}:${item.entry.updatedAt}`)
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 14, right: 14, bottom: 20 })
      }
    }
    .width('100%')
    .layoutWeight(1)
  }
}
