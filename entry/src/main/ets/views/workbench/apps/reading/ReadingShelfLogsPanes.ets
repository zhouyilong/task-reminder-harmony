import {
  READING_STATUS_LABELS,
  readingAddDays,
  readingFormatMinutes,
  readingShortDate,
  readingTodayYmd,
  sortReadingBooks
} from '../../../../common/readingLogic';
import { ReadingBookCover } from '../../../../components/ReadingComponents';
import { BookStatus, ReadingBook, ReadingLog } from '../../../../models/readingModels';
import { ReadingStore } from '../../../../stores/ReadingStore';

interface ShelfFilterItem {
  key: string;
  label: string;
}

const SHELF_FILTERS: ShelfFilterItem[] = [
  { key: 'all', label: '全部' },
  { key: 'reading', label: '在读' },
  { key: 'want', label: '想读' },
  { key: 'finished', label: '读完' },
  { key: 'abandoned', label: '放弃' }
];

@ComponentV2
export struct ReadingShelfPane {
  @Event onOpenBookEditor: (book: ReadingBook | null, defaultStatus: BookStatus) => void = () => {};
  @Event onOpenLogForBook: (bookId: string) => void = () => {};

  @Local readingStore: ReadingStore = ReadingStore.obtain();
  @Local filter: string = 'all';
  @Local query: string = '';

  private countFor(key: string): number {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return 0;
    }
    if (key === 'all') {
      return this.readingStore.books.length;
    }
    return this.readingStore.books.filter((book: ReadingBook): boolean => book.status === key).length;
  }

  private getFilteredBooks(): ReadingBook[] {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return [];
    }
    const keyword = this.query.trim().toLowerCase();
    const list = this.readingStore.books.filter((book: ReadingBook): boolean => {
      if (this.filter !== 'all' && book.status !== this.filter) {
        return false;
      }
      if (keyword.length > 0 &&
        !book.title.toLowerCase().includes(keyword) &&
        !book.author.toLowerCase().includes(keyword)) {
        return false;
      }
      return true;
    });
    return sortReadingBooks(list);
  }

  private defaultStatusForAdd(): BookStatus {
    if (this.filter === 'reading' || this.filter === 'want' || this.filter === 'finished' || this.filter === 'abandoned') {
      return this.filter;
    }
    return 'want';
  }

  private formatBookMeta(book: ReadingBook): string {
    const statusLabel = READING_STATUS_LABELS[book.status] ?? book.status;
    if (book.rating !== null && book.rating > 0) {
      return `${statusLabel} · ${'★'.repeat(book.rating)}`;
    }
    return statusLabel;
  }

  build() {
    Column({ space: 10 }) {
      // 筛选胶囊 + 加入书架
      Row({ space: 8 }) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(SHELF_FILTERS, (item: ShelfFilterItem) => {
              Text(`${item.label} ${this.countFor(item.key)}`)
                .fontSize(12)
                .fontWeight(this.filter === item.key ? FontWeight.Medium : FontWeight.Regular)
                .fontColor(this.filter === item.key
                  ? $r('app.color.text_on_brand')
                  : $r('app.color.text_primary'))
                .backgroundColor(this.filter === item.key
                  ? $r('app.color.brand_primary')
                  : $r('app.color.bg_surface'))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(999)
                .border({
                  width: 1,
                  color: this.filter === item.key
                    ? $r('app.color.brand_primary')
                    : $r('app.color.border_subtle')
                })
                .onClick(() => {
                  this.filter = item.key;
                })
            }, (item: ShelfFilterItem) => `${item.key}-${this.countFor(item.key)}-${this.filter === item.key}`)
          }
        }
        .layoutWeight(1)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)

        if (!this.readingStore.isReadonly()) {
          Button('加入书架')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .padding({ left: 12, right: 12 })
            .onClick(() => {
              this.onOpenBookEditor(null, this.defaultStatusForAdd());
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10 })
      .alignItems(VerticalAlign.Center)

      // 搜索框
      Row({ space: 8 }) {
        TextInput({ placeholder: '搜索书名或作者', text: this.query })
          .layoutWeight(1)
          .height(38)
          .fontSize(13)
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_faint'))
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(999)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .padding({ left: 14, right: 14 })
          .onChange((val: string) => {
            this.query = val;
          })
        if (this.query.length > 0) {
          Text('清除')
            .fontSize(12)
            .fontColor($r('app.color.brand_text'))
            .onClick(() => {
              this.query = '';
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16 })

      // 书架内容
      Scroll() {
        Column() {
          if (this.getFilteredBooks().length === 0) {
            Column({ space: 6 }) {
              Text(this.query.trim().length > 0 ? '没有找到匹配的书' : '书架上还没有书')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title'))
              if (this.query.trim().length === 0) {
                Text('把想读、在读的书加进来，做计划或打卡时直接选择。')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .textAlign(TextAlign.Center)
              }
            }
            .width('100%')
            .padding({ top: 44, bottom: 44, left: 20, right: 20 })
            .alignItems(HorizontalAlign.Center)
          } else {
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.getFilteredBooks(), (book: ReadingBook) => {
                Column({ space: 6 }) {
                  ReadingBookCover({
                    readerId: this.readingStore.currentReaderId,
                    title: book.title,
                    coverSha: book.cover?.thumb ?? '',
                    coverWidth: 92,
                    coverHeight: 126,
                    cornerRadius: 10
                  })
                  Text(book.title)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_title'))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .textAlign(TextAlign.Center)
                  Text(this.formatBookMeta(book))
                    .fontSize(10)
                    .fontColor(book.status === 'finished'
                      ? $r('app.color.semantic_success_text')
                      : $r('app.color.text_faint'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('33.33%')
                .padding({ left: 6, right: 6, top: 8, bottom: 12 })
                .alignItems(HorizontalAlign.Center)
                .onClick(() => {
                  if (!this.readingStore.isReadonly()) {
                    this.onOpenBookEditor(book, book.status);
                  }
                })
                .gesture(
                  LongPressGesture()
                    .onAction(() => {
                      if (!this.readingStore.isReadonly()) {
                        this.onOpenLogForBook(book.id);
                      }
                    })
                )
              }, (book: ReadingBook) =>
                `${book.id}-${book.updatedAt}-${book.cover?.thumb ?? ''}-${this.readingStore.coverCacheRevision}`)
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 4, bottom: 96 })
      }
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }
}

interface LogDateGroup {
  date: string;
  minutes: number;
  logs: ReadingLog[];
}

interface BookFilterOption {
  value: string;
  label: string;
}

@ComponentV2
export struct ReadingLogsPane {
  @Event onEditLog: (log: ReadingLog) => void = () => {};

  @Local readingStore: ReadingStore = ReadingStore.obtain();
  @Local bookFilter: string = '';

  private getFilterOptions(): BookFilterOption[] {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return [];
    }
    const options: BookFilterOption[] = [
      { value: '', label: '全部' },
      { value: '__free__', label: '自由阅读' }
    ];
    const seen = new Set<string>();
    for (const log of this.readingStore.logs) {
      if (log.bookTitle.length > 0 && !seen.has(log.bookTitle)) {
        seen.add(log.bookTitle);
        options.push({ value: log.bookTitle, label: log.bookTitle });
      }
    }
    return options;
  }

  private getFilteredLogs(): ReadingLog[] {
    const _ver = this.readingStore.dataVersion;
    if (_ver < 0) {
      return [];
    }
    if (this.bookFilter === '') {
      return this.readingStore.logs;
    }
    if (this.bookFilter === '__free__') {
      return this.readingStore.logs.filter((log: ReadingLog): boolean => log.bookTitle.length === 0);
    }
    return this.readingStore.logs.filter((log: ReadingLog): boolean => log.bookTitle === this.bookFilter);
  }

  private getTotalMinutes(logs: ReadingLog[]): number {
    let sum = 0;
    for (const log of logs) {
      sum += log.minutes;
    }
    return sum;
  }

  private getGroups(logs: ReadingLog[]): LogDateGroup[] {
    const map = new Map<string, ReadingLog[]>();
    for (const log of logs) {
      const existing = map.get(log.readOn);
      if (existing === undefined) {
        map.set(log.readOn, [log]);
      } else {
        existing.push(log);
      }
    }
    const groups: LogDateGroup[] = [];
    map.forEach((items: ReadingLog[], date: string) => {
      let mins = 0;
      for (const item of items) {
        mins += item.minutes;
      }
      groups.push({ date: date, minutes: mins, logs: items });
    });
    return groups;
  }

  private dayLabel(date: string): string {
    const today = readingTodayYmd();
    if (date === today) {
      return '今天';
    }
    if (date === readingAddDays(today, -1)) {
      return '昨天';
    }
    return readingShortDate(date);
  }

  build() {
    Column({ space: 10 }) {
      // 筛选条
      Scroll() {
        Row({ space: 6 }) {
          ForEach(this.getFilterOptions(), (opt: BookFilterOption) => {
            Text(opt.label)
              .fontSize(12)
              .fontWeight(this.bookFilter === opt.value ? FontWeight.Medium : FontWeight.Regular)
              .fontColor(this.bookFilter === opt.value
                ? $r('app.color.text_on_brand')
                : $r('app.color.text_primary'))
              .backgroundColor(this.bookFilter === opt.value
                ? $r('app.color.brand_primary')
                : $r('app.color.bg_surface'))
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .borderRadius(999)
              .border({
                width: 1,
                color: this.bookFilter === opt.value
                  ? $r('app.color.brand_primary')
                  : $r('app.color.border_subtle')
              })
              .maxLines(1)
              .onClick(() => {
                this.bookFilter = opt.value;
              })
          }, (opt: BookFilterOption) => `${opt.value}-${this.bookFilter === opt.value}`)
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10 })
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)

      // 汇总条
      Row() {
        Text(`${this.getFilteredLogs().length} 条记录 · 共 ${readingFormatMinutes(this.getTotalMinutes(this.getFilteredLogs()))}`)
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
      }
      .width('100%')
      .padding({ left: 16, right: 16 })

      Scroll() {
        Column({ space: 14 }) {
          if (this.getFilteredLogs().length === 0) {
            Column({ space: 6 }) {
              Text('还没有阅读记录')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title'))
              Text('每次读完点右下角“记录”，或用“计时”边读边计时。')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding({ top: 44, bottom: 44, left: 20, right: 20 })
            .alignItems(HorizontalAlign.Center)
          } else {
            ForEach(this.getGroups(this.getFilteredLogs()), (group: LogDateGroup) => {
              Column({ space: 8 }) {
                Row() {
                  Text(this.dayLabel(group.date))
                    .fontSize(13)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_title'))
                  Blank()
                  Text(`${group.minutes} 分钟`)
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                }
                .width('100%')

                Column({ space: 8 }) {
                  ForEach(group.logs, (log: ReadingLog) => {
                    Column({ space: 6 }) {
                      Row({ space: 6 }) {
                        Text(log.bookTitle.length > 0 ? `《${log.bookTitle}》` : '自由阅读')
                          .fontSize(14)
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.text_title'))
                          .layoutWeight(1)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(`${log.minutes} 分钟`)
                          .fontSize(13)
                          .fontWeight(FontWeight.Bold)
                          .fontColor($r('app.color.brand_text'))
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)

                      if (log.pageTo !== null || log.together) {
                        Row({ space: 8 }) {
                          if (log.pageTo !== null) {
                            Text(`读到第 ${log.pageTo} 页`)
                              .fontSize(11)
                              .fontColor($r('app.color.text_muted'))
                          }
                          if (log.together) {
                            Text('亲子共读')
                              .fontSize(10)
                              .fontWeight(FontWeight.Medium)
                              .fontColor($r('app.color.semantic_success_text'))
                              .backgroundColor($r('app.color.semantic_success_soft'))
                              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                              .borderRadius(999)
                          }
                        }
                        .width('100%')
                      }

                      if (log.note.length > 0) {
                        Text(log.note)
                          .fontSize(12)
                          .lineHeight(18)
                          .fontColor($r('app.color.text_primary'))
                          .width('100%')
                      }

                      Row() {
                        Text(`${log.recordedByName} 记录`)
                          .fontSize(11)
                          .fontColor($r('app.color.text_faint'))
                        Blank()
                        if (this.readingStore.canEditLog(log)) {
                          Text('修改')
                            .fontSize(12)
                            .fontColor($r('app.color.brand_text'))
                            .padding({ left: 8, top: 2, bottom: 2 })
                            .onClick(() => {
                              this.onEditLog(log);
                            })
                        }
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)
                    }
                    .width('100%')
                    .padding(12)
                    .borderRadius(14)
                    .backgroundColor($r('app.color.bg_surface'))
                    .border({ width: 1, color: $r('app.color.border_subtle') })
                  }, (log: ReadingLog) => `${log.id}-${log.minutes}-${log.readOn}-${log.note}`)
                }
                .width('100%')
              }
              .width('100%')
            }, (group: LogDateGroup) => `${group.date}-${group.minutes}-${group.logs.length}`)

            if (this.readingStore.logsSince.length > 0) {
              Text(`这里显示 ${readingShortDate(this.readingStore.logsSince)} 以来的记录，更早的年份可在“统计”里查看。`)
                .fontSize(11)
                .fontColor($r('app.color.text_faint'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 4 })
            }
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 2, bottom: 96 })
      }
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }
}
