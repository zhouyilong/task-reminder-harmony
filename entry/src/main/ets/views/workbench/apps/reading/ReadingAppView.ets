import {
  readingAgeOf,
  readingFormatClock,
  readingStreakOf,
  readingTodayYmd
} from '../../../../common/readingLogic';
import { now, parseUtcIso } from '../../../../common/time';
import {
  READING_UI_ICON_PATHS,
  ReadingReaderAvatar,
  ReadingSvgIcon
} from '../../../../components/ReadingComponents';
import {
  BookStatus,
  ReadingBook,
  ReadingLog,
  ReadingPlan,
  ReadingReader
} from '../../../../models/readingModels';
import { AppStore } from '../../../../stores/AppStore';
import { ReadingStore } from '../../../../stores/ReadingStore';
import { ReadingBookEditorSheet, ReadingPlanEditorSheet } from './ReadingBookAndPlanSheets';
import { ReadingOverviewPane, ReadingPlansPane } from './ReadingOverviewPlansPanes';
import {
  ReadingAddReaderSheet,
  ReadingDailyReminderSheet,
  ReadingLogEditorSheet,
  ReadingReaderSwitcherSheet
} from './ReadingReaderAndLogSheets';
import { ReadingLogsPane, ReadingShelfPane } from './ReadingShelfLogsPanes';
import { ReadingPeoplePane, ReadingStatsPane } from './ReadingStatsPeoplePanes';

interface ReadingTabItem {
  key: string;
  label: string;
}

const READING_TABS: ReadingTabItem[] = [
  { key: 'overview', label: '总览' },
  { key: 'plans', label: '计划' },
  { key: 'shelf', label: '书架' },
  { key: 'logs', label: '记录' },
  { key: 'stats', label: '统计' },
  { key: 'people', label: '管理人' }
];

type ReadingSheetKind = 'none' | 'readers' | 'addReader' | 'log' | 'book' | 'plan' | 'reminder';

@ComponentV2
export struct ReadingAppView {
  @Local readingStore: ReadingStore = ReadingStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local activeTab: string = 'overview';
  @Local sheetOpen: boolean = false;
  @Local activeSheet: ReadingSheetKind = 'none';
  @Local sheetSessionId: number = 0;

  @Local editingLog: ReadingLog | null = null;
  @Local logInitialBookId: string = '';
  @Local logInitialMinutes: number = 20;

  @Local editingBook: ReadingBook | null = null;
  @Local bookDefaultStatus: BookStatus = 'want';

  @Local editingPlan: ReadingPlan | null = null;
  @Local planNextPeriod: boolean = false;

  @Local reminderPlan: ReadingPlan | null = null;

  @Local clockNowMs: number = now().getTime();
  private clockTimer: number = -1;

  aboutToAppear(): void {
    this.readingStore.init().then(() => {
      this.consumePendingTarget();
    }).catch(() => {});
    this.clockTimer = setInterval(() => {
      if (this.readingStore.timerRunning) {
        this.clockNowMs = now().getTime();
      }
    }, 1000);
  }

  @Monitor('appStore.workbenchTargetVersion', 'readingStore.dataVersion')
  onTargetOrDataChange(): void {
    this.consumePendingTarget();
  }

  private consumePendingTarget(): void {
    const target = this.appStore.peekWorkbenchTarget('reading');
    if (target === null) {
      return;
    }
    if (this.sheetOpen && (this.activeSheet === 'log' || this.activeSheet === 'book' ||
      this.activeSheet === 'plan' || this.activeSheet === 'addReader')) {
      return;
    }
    this.appStore.consumeWorkbenchTarget('reading');
    if (target.tab === 'overview' || target.tab === 'plans') {
      this.activeTab = target.tab;
    }
    if (target.readerId !== undefined && target.readerId.length > 0 &&
      target.readerId !== this.readingStore.currentReaderId) {
      this.readingStore.openReader(target.readerId).catch(() => {});
    }
  }

  aboutToDisappear(): void {
    if (this.clockTimer >= 0) {
      clearInterval(this.clockTimer);
      this.clockTimer = -1;
    }
  }

  private openSheet(kind: ReadingSheetKind): void {
    this.sheetSessionId++;
    this.activeSheet = kind;
    this.sheetOpen = true;
  }

  private closeSheet(): void {
    this.sheetOpen = false;
  }

  private openLogSheet(bookId: string = '', minutes: number = 20, log: ReadingLog | null = null): void {
    if (this.readingStore.isReadonly()) {
      this.appStore.showToast('离线状态仅可查看');
      return;
    }
    this.editingLog = log;
    this.logInitialBookId = bookId;
    this.logInitialMinutes = minutes;
    this.openSheet('log');
  }

  private openBookSheet(book: ReadingBook | null, defaultStatus: BookStatus = 'want'): void {
    if (this.readingStore.isReadonly()) {
      this.appStore.showToast('离线状态仅可查看');
      return;
    }
    this.editingBook = book;
    this.bookDefaultStatus = defaultStatus;
    this.openSheet('book');
  }

  private openPlanSheet(plan: ReadingPlan | null, nextPeriod: boolean = false): void {
    if (this.readingStore.isReadonly()) {
      this.appStore.showToast('离线状态仅可查看');
      return;
    }
    this.editingPlan = plan;
    this.planNextPeriod = nextPeriod;
    this.openSheet('plan');
  }

  private openReminderSheet(plan: ReadingPlan): void {
    if (this.readingStore.isReadonly()) {
      this.appStore.showToast('离线状态仅可查看');
      return;
    }
    this.reminderPlan = plan;
    this.openSheet('reminder');
  }

  private confirmDeletePlan(plan: ReadingPlan): void {
    this.getUIContext().showAlertDialog({
      title: '删除计划',
      message: `删除计划「${plan.title}」？阅读记录不受影响。`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.semantic_danger'),
        action: () => {
          this.readingStore.deletePlan(plan.id)
            .then(() => {
              this.appStore.showToast('已删除计划');
            })
            .catch((err: Error) => {
              this.appStore.showToast(err.message || '删除失败');
            });
        }
      }
    });
  }

  private handleStartTimer(): void {
    if (this.readingStore.isReadonly()) {
      this.appStore.showToast('离线状态仅可查看');
      return;
    }
    try {
      this.readingStore.startTimer();
      this.clockNowMs = now().getTime();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '无法启动计时');
    }
  }

  private handleFinishTimer(): void {
    const result = this.readingStore.stopTimer();
    if (result === null) {
      return;
    }
    if (result.readerId !== this.readingStore.currentReaderId) {
      this.readingStore.openReader(result.readerId)
        .then(() => {
          this.openLogSheet(result.bookId, result.minutes, null);
        })
        .catch((err: Error) => {
          this.appStore.showToast(err.message || '切换读者失败');
        });
    } else {
      this.openLogSheet(result.bookId, result.minutes, null);
    }
  }

  private getReaderTitle(reader: ReadingReader): string {
    const label = this.readingStore.getReaderLabel(reader);
    return label === '我' ? '我的阅读' : reader.name;
  }

  private getReaderSubtitle(reader: ReadingReader): string {
    const parts: string[] = [];
    if (reader.kind === 'managed') {
      const age = readingAgeOf(reader.birthYear, readingTodayYmd());
      if (age !== null) {
        parts.push(`${age} 岁`);
      }
      parts.push('代管读者');
    } else if (reader.myRole === 'manager') {
      parts.push('帮他制定计划');
    } else {
      parts.push('我自己');
    }
    return parts.join(' · ');
  }

  private getStreakDays(): number {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return 0;
    }
    return readingStreakOf(this.readingStore.logs, readingTodayYmd()).days;
  }

  private getStreakHint(): string {
    const streak = readingStreakOf(this.readingStore.logs, readingTodayYmd());
    if (streak.readToday) {
      return '今天已经读过了，继续保持！';
    }
    return streak.days > 0 ? '今天读一下就能接上连续记录' : '今天开始第一天吧';
  }

  private getTimerReaderName(): string {
    const found = this.readingStore.readers.find((r: ReadingReader): boolean =>
      r.id === this.readingStore.timerReaderId);
    return found !== undefined ? this.readingStore.getReaderLabel(found) : '其他读者';
  }

  private getSyncedText(): string {
    if (this.readingStore.syncedAt.length === 0) {
      return '上次同步';
    }
    const parsed = parseUtcIso(this.readingStore.syncedAt);
    if (parsed === null) {
      return '上次同步';
    }
    const hh = `${parsed.getHours()}`.padStart(2, '0');
    const mm = `${parsed.getMinutes()}`.padStart(2, '0');
    return `${parsed.getMonth() + 1}/${parsed.getDate()} ${hh}:${mm} 同步`;
  }

  private getSheetDetents(): [SheetSize | Length, SheetSize | Length] {
    if (this.activeSheet === 'reminder' || this.activeSheet === 'readers') {
      return [SheetSize.MEDIUM, SheetSize.LARGE];
    }
    return [SheetSize.LARGE, SheetSize.LARGE];
  }

  @Builder
  private buildActiveSheet() {
    if (this.activeSheet === 'readers') {
      ReadingReaderSwitcherSheet({
        onClose: () => {
          this.closeSheet();
        },
        onOpenAddReader: () => {
          this.openSheet('addReader');
        }
      })
    } else if (this.activeSheet === 'addReader') {
      ReadingAddReaderSheet({
        sessionKey: this.sheetSessionId,
        onClose: () => {
          this.closeSheet();
        }
      })
    } else if (this.activeSheet === 'log') {
      ReadingLogEditorSheet({
        editingLog: this.editingLog,
        initialBookId: this.logInitialBookId,
        initialMinutes: this.logInitialMinutes,
        sessionKey: this.sheetSessionId,
        onClose: () => {
          this.closeSheet();
        }
      })
    } else if (this.activeSheet === 'book') {
      ReadingBookEditorSheet({
        editingBook: this.editingBook,
        defaultStatus: this.bookDefaultStatus,
        sessionKey: this.sheetSessionId,
        onClose: () => {
          this.closeSheet();
        }
      })
    } else if (this.activeSheet === 'plan') {
      ReadingPlanEditorSheet({
        sourcePlan: this.editingPlan,
        isNextPeriod: this.planNextPeriod,
        sessionKey: this.sheetSessionId,
        onClose: () => {
          this.closeSheet();
        }
      })
    } else if (this.activeSheet === 'reminder') {
      ReadingDailyReminderSheet({
        plan: this.reminderPlan,
        sessionKey: this.sheetSessionId,
        onClose: () => {
          this.closeSheet();
        }
      })
    }
  }

  @Builder
  private buildHeader() {
    if (this.readingStore.reader !== null) {
      Column({ space: 8 }) {
        Row({ space: 10 }) {
          // 读者头像 + 切换入口
          Row({ space: 10 }) {
            ReadingReaderAvatar({
              label: this.readingStore.getReaderLabel(this.readingStore.reader),
              tone: this.readingStore.reader.color,
              avatarSize: 38
            })
            Column({ space: 2 }) {
              Row({ space: 4 }) {
                Text(this.getReaderTitle(this.readingStore.reader))
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_title'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                ReadingSvgIcon({
                  path: READING_UI_ICON_PATHS['chevronDown'],
                  iconSize: 15,
                  strokeColor: $r('app.color.text_muted')
                })
                if (this.readingStore.invites.length > 0) {
                  Text(`${this.readingStore.invites.length}`)
                    .fontSize(10)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_on_brand'))
                    .backgroundColor($r('app.color.semantic_danger'))
                    .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                    .borderRadius(999)
                }
              }
              .alignItems(VerticalAlign.Center)

              Text(this.getReaderSubtitle(this.readingStore.reader))
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
            }
            .alignItems(HorizontalAlign.Start)
          }
          .layoutWeight(1)
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            this.openSheet('readers');
          })

          // 连续天数胶囊
          Row({ space: 4 }) {
            ReadingSvgIcon({
              path: READING_UI_ICON_PATHS['flame'],
              iconSize: 14,
              strokeColor: this.getStreakDays() > 0
                ? $r('app.color.semantic_warning')
                : $r('app.color.text_faint')
            })
            Text(`连续 ${this.getStreakDays()} 天`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.getStreakDays() > 0
                ? $r('app.color.semantic_warning_text')
                : $r('app.color.text_faint'))
          }
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .borderRadius(999)
          .backgroundColor(this.getStreakDays() > 0
            ? $r('app.color.semantic_warning_soft')
            : $r('app.color.bg_muted'))
          .onClick(() => {
            this.appStore.showToast(this.getStreakHint());
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // 待处理邀请快捷提示条
        if (this.readingStore.invites.length > 0) {
          Row({ space: 8 }) {
            Text(`你有 ${this.readingStore.invites.length} 条待处理的阅读邀请`)
              .fontSize(12)
              .fontColor($r('app.color.semantic_warning_text'))
              .layoutWeight(1)
            Text('去处理 ›')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_text'))
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(10)
          .backgroundColor($r('app.color.semantic_warning_soft'))
          .border({ width: 1, color: $r('app.color.semantic_warning_border') })
          .onClick(() => {
            this.openSheet('readers');
          })
        }

        // 计时阅读常驻横条
        if (this.readingStore.timerReaderId.length > 0) {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              ReadingSvgIcon({
                path: READING_UI_ICON_PATHS['timer'],
                iconSize: 16,
                strokeColor: $r('app.color.brand_primary')
              })
              Text(readingFormatClock(this.readingStore.getTimerElapsedMs(this.clockNowMs)))
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.brand_text'))
                .layoutWeight(1)

              Button(this.readingStore.timerRunning ? '暂停' : '继续')
                .type(ButtonType.Capsule)
                .height(28)
                .fontSize(12)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_surface'))
                .padding({ left: 10, right: 10 })
                .onClick(() => {
                  if (this.readingStore.timerRunning) {
                    this.readingStore.pauseTimer();
                  } else {
                    this.readingStore.resumeTimer();
                    this.clockNowMs = now().getTime();
                  }
                })

              Button('读完了')
                .type(ButtonType.Capsule)
                .height(28)
                .fontSize(12)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.brand_primary'))
                .padding({ left: 10, right: 10 })
                .onClick(() => {
                  this.handleFinishTimer();
                })

              Text('放弃')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .padding({ left: 4, right: 2 })
                .onClick(() => {
                  this.readingStore.cancelTimer();
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (this.readingStore.timerReaderId !== this.readingStore.currentReaderId) {
              Text(`计时属于「${this.getTimerReaderName()}」，结束时会切回该读者记录。`)
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
            }
          }
          .width('100%')
          .padding(10)
          .borderRadius(12)
          .backgroundColor($r('app.color.brand_soft'))
          .border({ width: 1, color: $r('app.color.brand_border') })
        }

        // 离线 / 错误提示
        if (this.readingStore.isReadonly()) {
          Row({ space: 8 }) {
            Text(`离线，只能查看 ${this.getSyncedText()} 的数据，连上后自动刷新。`)
              .fontSize(12)
              .fontColor($r('app.color.semantic_warning_text'))
              .layoutWeight(1)
            Text('重试')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_text'))
              .onClick(() => {
                this.readingStore.init(true).catch(() => {});
              })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(10)
          .backgroundColor($r('app.color.semantic_warning_soft'))
          .border({ width: 1, color: $r('app.color.semantic_warning_border') })
        } else if (this.readingStore.error.length > 0) {
          Text(this.readingStore.error)
            .fontSize(12)
            .fontColor($r('app.color.semantic_danger_text'))
            .width('100%')
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .borderRadius(10)
            .backgroundColor($r('app.color.semantic_danger_soft'))
        }

        // 6 个分栏 Tab
        Scroll() {
          Row({ space: 6 }) {
            ForEach(READING_TABS, (tab: ReadingTabItem) => {
              Row({ space: 4 }) {
                Text(tab.label)
                  .fontSize(13)
                  .fontWeight(this.activeTab === tab.key ? FontWeight.Bold : FontWeight.Regular)
                  .fontColor(this.activeTab === tab.key
                    ? $r('app.color.brand_text')
                    : $r('app.color.text_muted'))
                if (tab.key === 'people' && this.readingStore.readerInvites.length > 0) {
                  Column()
                    .width(6)
                    .height(6)
                    .borderRadius(3)
                    .backgroundColor($r('app.color.semantic_danger'))
                }
              }
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .borderRadius(10)
              .backgroundColor(this.activeTab === tab.key
                ? $r('app.color.brand_soft')
                : Color.Transparent)
              .onClick(() => {
                this.activeTab = tab.key;
              })
            }, (tab: ReadingTabItem) =>
              `${tab.key}-${this.activeTab === tab.key}-${this.readingStore.readerInvites.length}`)
          }
        }
        .width('100%')
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 8 })
      .backgroundColor($r('app.color.bg_base'))
      .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })
    }
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        if (this.readingStore.phase === 'loading' && this.readingStore.reader === null) {
          Column({ space: 10 }) {
            LoadingProgress()
              .width(34)
              .height(34)
              .color($r('app.color.brand_primary'))
            Text('正在加载阅读成长…')
              .fontSize(14)
              .fontColor($r('app.color.text_muted'))
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        } else if (this.readingStore.phase === 'unsupported') {
          Column({ space: 12 }) {
            ReadingSvgIcon({
              path: READING_UI_ICON_PATHS['book'],
              iconSize: 40,
              strokeColor: $r('app.color.text_faint')
            })
            Text('当前服务端版本不支持阅读成长')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Text('请先将云端服务端升级到 v3.2.14 并开启阅读成长功能后再使用。')
              .fontSize(13)
              .lineHeight(20)
              .fontColor($r('app.color.text_muted'))
              .textAlign(TextAlign.Center)
            Button('重新检测')
              .type(ButtonType.Capsule)
              .height(38)
              .fontSize(13)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .padding({ left: 20, right: 20 })
              .onClick(() => {
                this.readingStore.init(true).catch(() => {});
              })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .padding(28)
        } else if (this.readingStore.phase === 'error' && this.readingStore.reader === null) {
          Column({ space: 12 }) {
            Text('加载阅读成长失败')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Text(this.readingStore.error || '请检查网络连接后重试')
              .fontSize(13)
              .lineHeight(20)
              .fontColor($r('app.color.text_muted'))
              .textAlign(TextAlign.Center)
            Button('重试')
              .type(ButtonType.Capsule)
              .height(38)
              .fontSize(13)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .padding({ left: 22, right: 22 })
              .onClick(() => {
                this.readingStore.init(true).catch(() => {});
              })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .padding(28)
        } else {
          this.buildHeader();

          Column() {
            if (this.activeTab === 'overview') {
              ReadingOverviewPane({
                onOpenPlanEditor: (plan: ReadingPlan | null, nextPeriod: boolean) => {
                  this.openPlanSheet(plan, nextPeriod);
                },
                onOpenLogForBook: (bookId: string) => {
                  this.openLogSheet(bookId, 20, null);
                },
                onOpenDailyReminder: (plan: ReadingPlan) => {
                  this.openReminderSheet(plan);
                },
                onDeletePlan: (plan: ReadingPlan) => {
                  this.confirmDeletePlan(plan);
                },
                onJumpTab: (tab: string) => {
                  this.activeTab = tab;
                }
              })
            } else if (this.activeTab === 'plans') {
              ReadingPlansPane({
                onOpenPlanEditor: (plan: ReadingPlan | null, nextPeriod: boolean) => {
                  this.openPlanSheet(plan, nextPeriod);
                },
                onOpenLogForBook: (bookId: string) => {
                  this.openLogSheet(bookId, 20, null);
                },
                onOpenDailyReminder: (plan: ReadingPlan) => {
                  this.openReminderSheet(plan);
                },
                onDeletePlan: (plan: ReadingPlan) => {
                  this.confirmDeletePlan(plan);
                }
              })
            } else if (this.activeTab === 'shelf') {
              ReadingShelfPane({
                onOpenBookEditor: (book: ReadingBook | null, defaultStatus: BookStatus) => {
                  this.openBookSheet(book, defaultStatus);
                },
                onOpenLogForBook: (bookId: string) => {
                  this.openLogSheet(bookId, 20, null);
                }
              })
            } else if (this.activeTab === 'logs') {
              ReadingLogsPane({
                onEditLog: (log: ReadingLog) => {
                  this.openLogSheet('', log.minutes, log);
                }
              })
            } else if (this.activeTab === 'stats') {
              ReadingStatsPane({
                onOpenBookEditor: (book: ReadingBook, status: BookStatus) => {
                  this.openBookSheet(book, status);
                }
              })
            } else {
              ReadingPeoplePane()
            }
          }
          .layoutWeight(1)
          .width('100%')
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))

      // 右下角浮动快捷按钮（计时 + 记录阅读）
      if (this.readingStore.phase === 'ready' && this.readingStore.reader !== null && !this.readingStore.isReadonly()) {
        Row({ space: 10 }) {
          if (this.readingStore.timerReaderId.length === 0) {
            Row({ space: 5 }) {
              ReadingSvgIcon({
                path: READING_UI_ICON_PATHS['timer'],
                iconSize: 15,
                strokeColor: $r('app.color.text_primary')
              })
              Text('计时')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
            }
            .height(42)
            .padding({ left: 14, right: 16 })
            .borderRadius(999)
            .backgroundColor($r('app.color.bg_elevated'))
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .shadow({ radius: 10, color: $r('app.color.shadow_float'), offsetY: 3 })
            .onClick(() => {
              this.handleStartTimer();
            })
          }

          Row({ space: 5 }) {
            ReadingSvgIcon({
              path: READING_UI_ICON_PATHS['plus'],
              iconSize: 16,
              strokeColor: $r('app.color.text_on_brand'),
              strokeWidth: 2.2
            })
            Text('记录阅读')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_on_brand'))
          }
          .height(42)
          .padding({ left: 14, right: 16 })
          .borderRadius(999)
          .backgroundColor($r('app.color.brand_primary'))
          .shadow({ radius: 12, color: $r('app.color.shadow_float'), offsetY: 4 })
          .onClick(() => {
            this.openLogSheet();
          })
        }
        .margin({ right: 16, bottom: 18 })
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet(this.sheetOpen!!, this.buildActiveSheet(), {
      detents: this.getSheetDetents(),
      dragBar: true,
      backgroundColor: $r('app.color.bg_surface'),
      onDisappear: () => {
        this.sheetOpen = false;
        this.activeSheet = 'none';
      }
    })
  }
}
