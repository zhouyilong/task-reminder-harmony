import {
  readingAddDays,
  readingDaysBetween,
  readingDefaultRange,
  readingFormatMinutes,
  readingLastPage,
  readingMinutesBetween,
  readingPlanProgress,
  readingStreakOf,
  readingTodayYmd,
  sortReadingPlans
} from '../../../../common/readingLogic';
import { now, parseUtcIso } from '../../../../common/time';
import { ReadingBookCover, ReadingMonthCalendar, ReadingPlanCard } from '../../../../components/ReadingComponents';
import { ReadingActivity, ReadingBook, ReadingPlan } from '../../../../models/readingModels';
import { ReadingStore } from '../../../../stores/ReadingStore';

function formatRelativeTime(iso: string): string {
  const parsed = parseUtcIso(iso);
  if (parsed === null) {
    return '';
  }
  const diff = now().getTime() - parsed.getTime();
  if (diff < 60_000) {
    return '刚刚';
  }
  if (diff < 3_600_000) {
    return `${Math.floor(diff / 60_000)} 分钟前`;
  }
  if (diff < 86_400_000) {
    return `${Math.floor(diff / 3_600_000)} 小时前`;
  }
  return `${parsed.getMonth() + 1}月${parsed.getDate()}日`;
}

@ComponentV2
export struct ReadingOverviewPane {
  @Event onOpenPlanEditor: (plan: ReadingPlan | null, nextPeriod: boolean) => void = () => {};
  @Event onOpenLogForBook: (bookId: string) => void = () => {};
  @Event onOpenDailyReminder: (plan: ReadingPlan) => void = () => {};
  @Event onDeletePlan: (plan: ReadingPlan) => void = () => {};
  @Event onJumpTab: (tab: string) => void = () => {};

  @Local readingStore: ReadingStore = ReadingStore.obtain();

  private getTodayMinutes(): number {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return 0;
    }
    const today = readingTodayYmd();
    return readingMinutesBetween(this.readingStore.logs, today, today);
  }

  private getReadToday(): boolean {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return false;
    }
    return readingStreakOf(this.readingStore.logs, readingTodayYmd()).readToday;
  }

  private getMonthDays(): number {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return 0;
    }
    const range = readingDefaultRange('month', readingTodayYmd());
    return readingDaysBetween(this.readingStore.logs, range.start, range.end);
  }

  private getMonthMinutes(): number {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return 0;
    }
    const range = readingDefaultRange('month', readingTodayYmd());
    return readingMinutesBetween(this.readingStore.logs, range.start, range.end);
  }

  private getYearFinishedCount(): number {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return 0;
    }
    const prefix = `${readingTodayYmd().slice(0, 4)}-`;
    return this.readingStore.books.filter((book: ReadingBook): boolean =>
      book.status === 'finished' && book.finishedOn?.startsWith(prefix) === true).length;
  }

  private getLast7Minutes(): number {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return 0;
    }
    const today = readingTodayYmd();
    return readingMinutesBetween(this.readingStore.logs, readingAddDays(today, -6), today);
  }

  private getActivePlans(): ReadingPlan[] {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return [];
    }
    const today = readingTodayYmd();
    const sorted = sortReadingPlans(this.readingStore.plans, this.readingStore.logs, this.readingStore.books, today);
    return sorted.filter((plan: ReadingPlan): boolean =>
      readingPlanProgress(plan, this.readingStore.logs, this.readingStore.books, today).phase === 'active').slice(0, 3);
  }

  private getReadingBooks(): ReadingBook[] {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return [];
    }
    return this.readingStore.books.filter((book: ReadingBook): boolean => book.status === 'reading').slice(0, 6);
  }

  private getActivities(): ReadingActivity[] {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return [];
    }
    return this.readingStore.activities.slice(0, 8);
  }

  private getBookProgressText(book: ReadingBook): string {
    const page = readingLastPage(book.id, this.readingStore.logs);
    if (page !== null && book.totalPages !== null) {
      return `读到第 ${page} / ${book.totalPages} 页`;
    }
    if (page !== null) {
      return `读到第 ${page} 页`;
    }
    return book.author.length > 0 ? book.author : '在读';
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        // 3 个核心数据指标卡片
        Row({ space: 8 }) {
          Column({ space: 4 }) {
            Text('今天')
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
            Row({ space: 2 }) {
              Text(`${this.getTodayMinutes()}`)
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
              Text('分钟')
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
                .padding({ bottom: 2 })
            }
            .alignItems(VerticalAlign.Bottom)
            Text(this.getReadToday() ? '今天已读 ✓' : '今天还没读')
              .fontSize(11)
              .fontColor(this.getReadToday()
                ? $r('app.color.semantic_success_text')
                : $r('app.color.text_faint'))
          }
          .layoutWeight(1)
          .padding(12)
          .borderRadius(14)
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .alignItems(HorizontalAlign.Start)

          Column({ space: 4 }) {
            Text('本月')
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
            Row({ space: 2 }) {
              Text(`${this.getMonthDays()}`)
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
              Text('天')
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
                .padding({ bottom: 2 })
            }
            .alignItems(VerticalAlign.Bottom)
            Text(readingFormatMinutes(this.getMonthMinutes()))
              .fontSize(11)
              .fontColor($r('app.color.text_faint'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .padding(12)
          .borderRadius(14)
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .alignItems(HorizontalAlign.Start)

          Column({ space: 4 }) {
            Text('今年读完')
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
            Row({ space: 2 }) {
              Text(`${this.getYearFinishedCount()}`)
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
              Text('本')
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
                .padding({ bottom: 2 })
            }
            .alignItems(VerticalAlign.Bottom)
            Text(`近7天 ${this.getLast7Minutes()}分`)
              .fontSize(11)
              .fontColor($r('app.color.text_faint'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .padding(12)
          .borderRadius(14)
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')

        // 进行中的计划
        Column({ space: 10 }) {
          Row() {
            Text('进行中的计划')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Blank()
            if (!this.readingStore.isReadonly()) {
              Button('新建计划')
                .type(ButtonType.Capsule)
                .height(30)
                .fontSize(12)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .padding({ left: 12, right: 12 })
                .onClick(() => {
                  this.onOpenPlanEditor(null, false);
                })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          if (this.getActivePlans().length > 0) {
            Column({ space: 10 }) {
              ForEach(this.getActivePlans(), (plan: ReadingPlan) => {
                ReadingPlanCard({
                  plan: plan,
                  readerId: this.readingStore.currentReaderId,
                  logs: this.readingStore.logs,
                  books: this.readingStore.books,
                  detailed: true,
                  readonly: this.readingStore.isReadonly(),
                  dataVersion: this.readingStore.dataVersion,
                  onLogBook: (bookId: string) => {
                    this.onOpenLogForBook(bookId);
                  },
                  onEdit: (target: ReadingPlan) => {
                    this.onOpenPlanEditor(target, false);
                  },
                  onNextPeriod: (target: ReadingPlan) => {
                    this.onOpenPlanEditor(target, true);
                  },
                  onDailyReminder: (target: ReadingPlan) => {
                    this.onOpenDailyReminder(target);
                  },
                  onDelete: (target: ReadingPlan) => {
                    this.onDeletePlan(target);
                  }
                })
              }, (plan: ReadingPlan) => `${plan.id}-${plan.updatedAt}-${this.readingStore.dataVersion}`)
            }
            .width('100%')
          } else {
            Column({ space: 8 }) {
              Text('还没有进行中的计划')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title'))
              Text('从“每天 20 分钟”或“本月书单”开始，坚持一个月就能看到明显的变化。')
                .fontSize(12)
                .lineHeight(18)
                .fontColor($r('app.color.text_muted'))
                .textAlign(TextAlign.Center)
              if (!this.readingStore.isReadonly()) {
                Button('制定读书计划')
                  .type(ButtonType.Capsule)
                  .height(34)
                  .fontSize(13)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.brand_primary'))
                  .padding({ left: 16, right: 16 })
                  .margin({ top: 4 })
                  .onClick(() => {
                    this.onOpenPlanEditor(null, false);
                  })
              }
            }
            .width('100%')
            .padding(20)
            .borderRadius(16)
            .backgroundColor($r('app.color.bg_surface'))
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .alignItems(HorizontalAlign.Center)
          }
        }
        .width('100%')

        // 阅读月历
        Column({ space: 10 }) {
          Text('阅读月历')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .width('100%')
          Column() {
            ReadingMonthCalendar({
              logs: this.readingStore.logs,
              dataVersion: this.readingStore.dataVersion
            })
          }
          .width('100%')
          .padding(14)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.border_subtle') })
        }
        .width('100%')

        // 在读的书
        Column({ space: 10 }) {
          Row() {
            Text('在读')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Blank()
            Text('全部书架 ›')
              .fontSize(12)
              .fontColor($r('app.color.brand_text'))
              .onClick(() => {
                this.onJumpTab('shelf');
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          if (this.getReadingBooks().length > 0) {
            Column({ space: 8 }) {
              ForEach(this.getReadingBooks(), (book: ReadingBook) => {
                Row({ space: 10 }) {
                  ReadingBookCover({
                    readerId: this.readingStore.currentReaderId,
                    title: book.title,
                    coverSha: book.cover?.thumb ?? '',
                    coverWidth: 38,
                    coverHeight: 52,
                    cornerRadius: 7
                  })

                  Column({ space: 3 }) {
                    Text(book.title)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.getBookProgressText(book))
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  if (!this.readingStore.isReadonly()) {
                    Button('记录')
                      .type(ButtonType.Capsule)
                      .height(30)
                      .fontSize(12)
                      .fontColor($r('app.color.brand_text'))
                      .backgroundColor($r('app.color.brand_soft'))
                      .padding({ left: 12, right: 12 })
                      .onClick(() => {
                        this.onOpenLogForBook(book.id);
                      })
                  }
                }
                .width('100%')
                .padding(10)
                .borderRadius(12)
                .backgroundColor($r('app.color.bg_surface'))
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .alignItems(VerticalAlign.Center)
              }, (book: ReadingBook) => `${book.id}-${book.updatedAt}-${this.readingStore.dataVersion}`)
            }
            .width('100%')
          } else {
            Text('没有在读的书。记录阅读时选择一本书，它会自动变成“在读”。')
              .fontSize(12)
              .lineHeight(18)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
              .padding(14)
              .borderRadius(14)
              .backgroundColor($r('app.color.bg_surface'))
              .border({ width: 1, color: $r('app.color.border_subtle') })
          }
        }
        .width('100%')

        // 最近动态
        Column({ space: 10 }) {
          Text('最近动态')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .width('100%')

          Column({ space: 10 }) {
            if (this.getActivities().length > 0) {
              ForEach(this.getActivities(), (item: ReadingActivity) => {
                Row({ space: 8 }) {
                  Text(item.actorName)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_title'))
                  Text(item.summary)
                    .fontSize(12)
                    .fontColor($r('app.color.text_primary'))
                    .layoutWeight(1)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(formatRelativeTime(item.createdAt))
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              }, (item: ReadingActivity) => `act-${item.id}`)
            } else {
              Text('还没有动态')
                .fontSize(12)
                .fontColor($r('app.color.text_faint'))
                .width('100%')
            }
          }
          .width('100%')
          .padding(14)
          .borderRadius(14)
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.border_subtle') })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 96 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.TopStart)
    .scrollBar(BarState.Off)
  }
}

@ComponentV2
export struct ReadingPlansPane {
  @Event onOpenPlanEditor: (plan: ReadingPlan | null, nextPeriod: boolean) => void = () => {};
  @Event onOpenLogForBook: (bookId: string) => void = () => {};
  @Event onOpenDailyReminder: (plan: ReadingPlan) => void = () => {};
  @Event onDeletePlan: (plan: ReadingPlan) => void = () => {};

  @Local readingStore: ReadingStore = ReadingStore.obtain();

  private getSortedPlans(): ReadingPlan[] {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return [];
    }
    return sortReadingPlans(
      this.readingStore.plans,
      this.readingStore.logs,
      this.readingStore.books,
      readingTodayYmd()
    );
  }

  private getPlansByPhase(phase: 'active' | 'upcoming' | 'ended'): ReadingPlan[] {
    const today = readingTodayYmd();
    return this.getSortedPlans().filter((plan: ReadingPlan): boolean =>
      readingPlanProgress(plan, this.readingStore.logs, this.readingStore.books, today).phase === phase);
  }

  @Builder
  private buildGroup(title: string, items: ReadingPlan[], detailed: boolean) {
    if (items.length > 0) {
      Column({ space: 10 }) {
        Text(`${title}（${items.length}）`)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_muted'))
          .width('100%')
        ForEach(items, (plan: ReadingPlan) => {
          ReadingPlanCard({
            plan: plan,
            readerId: this.readingStore.currentReaderId,
            logs: this.readingStore.logs,
            books: this.readingStore.books,
            detailed: detailed,
            readonly: this.readingStore.isReadonly(),
            dataVersion: this.readingStore.dataVersion,
            onLogBook: (bookId: string) => {
              this.onOpenLogForBook(bookId);
            },
            onEdit: (target: ReadingPlan) => {
              this.onOpenPlanEditor(target, false);
            },
            onNextPeriod: (target: ReadingPlan) => {
              this.onOpenPlanEditor(target, true);
            },
            onDailyReminder: (target: ReadingPlan) => {
              this.onOpenDailyReminder(target);
            },
            onDelete: (target: ReadingPlan) => {
              this.onDeletePlan(target);
            }
          })
        }, (plan: ReadingPlan) => `${plan.id}-${plan.updatedAt}-${this.readingStore.dataVersion}`)
      }
      .width('100%')
    }
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row() {
          Text(`共 ${this.readingStore.plans.length} 个计划`)
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
          Blank()
          if (!this.readingStore.isReadonly()) {
            Button('新建计划')
              .type(ButtonType.Capsule)
              .height(32)
              .fontSize(12)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .padding({ left: 14, right: 14 })
              .onClick(() => {
                this.onOpenPlanEditor(null, false);
              })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.readingStore.plans.length === 0) {
          Column({ space: 8 }) {
            Text('还没有读书计划')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_title'))
            Text('支持每周、每月和自定义周期，可指定每日时长、每周天数和书单。')
              .fontSize(12)
              .lineHeight(18)
              .fontColor($r('app.color.text_muted'))
              .textAlign(TextAlign.Center)
            if (!this.readingStore.isReadonly()) {
              Button('制定第一个计划')
                .type(ButtonType.Capsule)
                .height(36)
                .fontSize(13)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.brand_primary'))
                .padding({ left: 18, right: 18 })
                .margin({ top: 4 })
                .onClick(() => {
                  this.onOpenPlanEditor(null, false);
                })
            }
          }
          .width('100%')
          .padding(24)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .alignItems(HorizontalAlign.Center)
        } else {
          this.buildGroup('进行中', this.getPlansByPhase('active'), true);
          this.buildGroup('即将开始', this.getPlansByPhase('upcoming'), true);
          this.buildGroup('已结束', this.getPlansByPhase('ended'), false);
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 96 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.TopStart)
    .scrollBar(BarState.Off)
  }
}
