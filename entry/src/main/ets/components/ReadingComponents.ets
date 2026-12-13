import { fileUri } from '@kit.CoreFileKit';
import {
  READING_PERIOD_LABELS,
  readingCoverGlyph,
  readingCoverTone,
  readingMonthGrid,
  readingPaceText,
  readingPaceTone,
  readingPercent,
  readingPlanProgress,
  readingShortDate,
  readingTodayYmd
} from '../common/readingLogic';
import {
  ReadingBook,
  ReadingCalendarCell,
  ReadingLog,
  ReadingPaceTone,
  ReadingPlan,
  ReadingPlanBook,
  ReadingPlanProgress
} from '../models/readingModels';
import { ReadingStore } from '../stores/ReadingStore';
import { getToneColorResource, normalizeSvgPath } from './InventoryComponents';

export const READING_UI_ICON_PATHS: Record<string, string> = {
  'book': 'M4 19.5A2.5 2.5 0 0 1 6.5 17H20V3H6.5A2.5 2.5 0 0 0 4 5.5zM4 19.5A2.5 2.5 0 0 0 6.5 22H20v-5',
  'flame': 'M12 3c.5 3-2 4.5-2 7.5a3 3 0 0 0 6 0c0-1.5-.5-2.8-1-3.5 2.5 1.5 4 4 4 7a7 7 0 1 1-14 0c0-4.2 3-7.5 7-11z',
  'timer': 'M12 5a8 8 0 1 0 0 16 8 8 0 0 0 0-16zM12 9v4l2.5 2.5M9 2h6',
  'play': 'M8 5v14l11-7z',
  'pause': 'M7 5h3v14H7zM14 5h3v14h-3z',
  'plus': 'M12 5v14M5 12h14',
  'bell': 'M6 16v-5a6 6 0 0 1 12 0v5l2 2H4zM10 21h4',
  'check': 'M5 12l5 5 9-10',
  'star': 'M12 3l2.8 5.7 6.2.9-4.5 4.4 1.1 6.2L12 17.3l-5.6 2.9 1.1-6.2L3 9.6l6.2-.9z',
  'users': 'M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM2 21a7 7 0 0 1 14 0M16 3.5a4 4 0 0 1 0 7.5M22 21a7 7 0 0 0-4-6.3',
  'chevronLeft': 'M15 6l-6 6 6 6',
  'chevronRight': 'M9 6l6 6-6 6',
  'chevronDown': 'M6 9l6 6 6-6',
  'image': 'M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2zM21 15l-5-5L5 21M8.5 10a1.5 1.5 0 1 0 0-3 1.5 1.5 0 0 0 0 3z',
  'camera': 'M4 7h4l2-2h4l2 2h4v12H4zM12 16a3 3 0 1 0 0-6 3 3 0 0 0 0 6z',
  'edit': 'M4 20h4L19 9l-4-4L4 16z',
  'trash': 'M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13',
  'refresh': 'M20 11a8 8 0 1 0 2 5.3M20 4v7h-7',
  'search': 'M11 18a7 7 0 1 1 0-14 7 7 0 0 1 0 14zM20 20l-4-4',
  'close': 'M6 6l12 12M18 6 6 18'
};

export function getReadingHeatColor(level: number): Resource {
  if (level >= 4) {
    return $r('app.color.reading_heat_4');
  }
  if (level === 3) {
    return $r('app.color.reading_heat_3');
  }
  if (level === 2) {
    return $r('app.color.reading_heat_2');
  }
  if (level === 1) {
    return $r('app.color.reading_heat_1');
  }
  return $r('app.color.reading_heat_0');
}

export function getReadingPaceBg(tone: ReadingPaceTone): Resource {
  if (tone === 'success') {
    return $r('app.color.semantic_success_soft');
  }
  if (tone === 'warning') {
    return $r('app.color.semantic_warning_soft');
  }
  return $r('app.color.bg_muted');
}

export function getReadingPaceTextColor(tone: ReadingPaceTone): Resource {
  if (tone === 'success') {
    return $r('app.color.semantic_success_text');
  }
  if (tone === 'warning') {
    return $r('app.color.semantic_warning_text');
  }
  return $r('app.color.text_muted');
}

@ComponentV2
export struct ReadingSvgIcon {
  @Require @Param path: string;
  @Param iconSize: number = 18;
  @Param strokeColor: ResourceColor = $r('app.color.text_primary');
  @Param strokeWidth: number = 1.8;

  build() {
    Shape() {
      Path()
        .commands(normalizeSvgPath(this.path))
        .fill(Color.Transparent)
        .stroke(this.strokeColor)
        .strokeWidth(`${this.strokeWidth}px`)
        .strokeLineCap(LineCapStyle.Round)
        .strokeLineJoin(LineJoinStyle.Round)
    }
    .viewPort({ x: '0px', y: '0px', width: '24px', height: '24px' })
    .width(this.iconSize)
    .height(this.iconSize)
  }
}

@ComponentV2
export struct ReadingReaderAvatar {
  @Require @Param label: string;
  @Param tone: string = 'green';
  @Param avatarSize: number = 32;

  private getGlyph(): string {
    const trimmed = this.label.trim();
    if (trimmed.length === 0) {
      return '读';
    }
    const cp = trimmed.codePointAt(0);
    return cp !== undefined ? String.fromCodePoint(cp) : '读';
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Text(this.getGlyph())
        .fontSize(Math.max(11, Math.round(this.avatarSize * 0.44)))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.wb_app_icon_fg'))
    }
    .width(this.avatarSize)
    .height(this.avatarSize)
    .borderRadius(Math.round(this.avatarSize * 0.5))
    .backgroundColor(getToneColorResource(this.tone))
  }
}

@ComponentV2
export struct ReadingBookCover {
  @Require @Param readerId: string;
  @Require @Param title: string;
  @Param coverSha: string = '';
  @Param coverWidth: number = 76;
  @Param coverHeight: number = 104;
  @Param cornerRadius: number = 10;

  @Local readingStore: ReadingStore = ReadingStore.obtain();
  @Local localUri: string = '';

  aboutToAppear(): void {
    this.loadCover();
  }

  @Monitor('readerId', 'coverSha', 'readingStore.coverCacheRevision')
  onSourceChange(): void {
    this.loadCover();
  }

  private loadCover(): void {
    const sha = this.coverSha.trim();
    const reader = this.readerId.trim();
    if (sha.length === 0 || reader.length === 0) {
      this.localUri = '';
      return;
    }
    const cached = this.readingStore.getCachedCoverPath(sha);
    if (cached !== null) {
      this.localUri = fileUri.getUriFromPath(cached);
      return;
    }
    this.localUri = '';
    this.readingStore.ensureCoverPath(reader, sha)
      .then((path: string) => {
        if (this.coverSha.trim() === sha && this.readerId.trim() === reader) {
          this.localUri = fileUri.getUriFromPath(path);
        }
      })
      .catch(() => {});
  }

  build() {
    if (this.localUri.length > 0) {
      Image(this.localUri)
        .width(this.coverWidth)
        .height(this.coverHeight)
        .borderRadius(this.cornerRadius)
        .objectFit(ImageFit.Cover)
        .backgroundColor($r('app.color.bg_muted'))
    } else {
      Stack({ alignContent: Alignment.Start }) {
        Column()
          .width(this.coverWidth)
          .height(this.coverHeight)
          .borderRadius(this.cornerRadius)
          .backgroundColor(getToneColorResource(readingCoverTone(this.title)))

        // 书脊高光条
        Column()
          .width(Math.max(4, Math.round(this.coverWidth * 0.1)))
          .height(this.coverHeight)
          .backgroundColor($r('app.color.chat_card_on_brand_bg'))
          .borderRadius({ topLeft: this.cornerRadius, bottomLeft: this.cornerRadius })

        Column({ space: 4 }) {
          Text(readingCoverGlyph(this.title))
            .fontSize(Math.max(14, Math.round(this.coverWidth * 0.34)))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.wb_app_icon_fg'))
          if (this.coverWidth >= 56) {
            Text(this.title)
              .fontSize(10)
              .lineHeight(13)
              .fontColor($r('app.color.wb_app_icon_fg'))
              .opacity(0.92)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.Center)
          }
        }
        .width(this.coverWidth)
        .padding({ left: 8, right: 6 })
        .alignItems(HorizontalAlign.Center)
      }
      .width(this.coverWidth)
      .height(this.coverHeight)
      .clip(true)
      .borderRadius(this.cornerRadius)
    }
  }
}

const WEEKDAY_HEADERS: string[] = ['一', '二', '三', '四', '五', '六', '日'];
const HEAT_LEVELS: number[] = [0, 1, 2, 3, 4];

@ComponentV2
export struct ReadingMonthCalendar {
  @Require @Param logs: ReadingLog[];
  @Param dataVersion: number = 0;

  @Local viewYear: number = Number(readingTodayYmd().slice(0, 4));
  @Local viewMonth: number = Number(readingTodayYmd().slice(5, 7));
  @Local selectedDate: string = '';

  private shiftMonth(delta: number): void {
    let year = this.viewYear;
    let month = this.viewMonth + delta;
    if (month < 1) {
      month = 12;
      year -= 1;
    } else if (month > 12) {
      month = 1;
      year += 1;
    }
    this.viewYear = year;
    this.viewMonth = month;
    this.selectedDate = '';
  }

  private isCurrentMonth(): boolean {
    const today = readingTodayYmd();
    return this.viewYear === Number(today.slice(0, 4)) && this.viewMonth === Number(today.slice(5, 7));
  }

  private getGrid(): ReadingCalendarCell[][] {
    if (this.dataVersion < 0) {
      return [];
    }
    return readingMonthGrid(this.viewYear, this.viewMonth, this.logs);
  }

  private findSelectedCell(weeks: ReadingCalendarCell[][]): ReadingCalendarCell | null {
    if (this.selectedDate.length === 0) {
      return null;
    }
    for (const week of weeks) {
      for (const cell of week) {
        if (cell.date === this.selectedDate) {
          return cell;
        }
      }
    }
    return null;
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(`${this.viewYear} 年 ${this.viewMonth} 月`)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))

        Blank()

        Row({ space: 6 }) {
          Stack({ alignContent: Alignment.Center }) {
            ReadingSvgIcon({
              path: READING_UI_ICON_PATHS['chevronLeft'],
              iconSize: 15,
              strokeColor: $r('app.color.text_primary')
            })
          }
          .width(28)
          .height(28)
          .borderRadius(8)
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => {
            this.shiftMonth(-1);
          })

          if (!this.isCurrentMonth()) {
            Text('本月')
              .fontSize(11)
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(8)
              .backgroundColor($r('app.color.brand_soft'))
              .onClick(() => {
                const today = readingTodayYmd();
                this.viewYear = Number(today.slice(0, 4));
                this.viewMonth = Number(today.slice(5, 7));
                this.selectedDate = '';
              })
          }

          Stack({ alignContent: Alignment.Center }) {
            ReadingSvgIcon({
              path: READING_UI_ICON_PATHS['chevronRight'],
              iconSize: 15,
              strokeColor: $r('app.color.text_primary')
            })
          }
          .width(28)
          .height(28)
          .borderRadius(8)
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => {
            this.shiftMonth(1);
          })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // 星期标题
      Row() {
        ForEach(WEEKDAY_HEADERS, (day: string) => {
          Text(day)
            .fontSize(11)
            .fontColor($r('app.color.text_faint'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
        }, (day: string) => day)
      }
      .width('100%')

      // 月历格子
      Column({ space: 6 }) {
        ForEach(this.getGrid(), (week: ReadingCalendarCell[], weekIdx: number) => {
          Row({ space: 6 }) {
            ForEach(week, (cell: ReadingCalendarCell) => {
              Stack({ alignContent: Alignment.Center }) {
                Text(`${cell.day}`)
                  .fontSize(12)
                  .fontWeight(cell.date === readingTodayYmd() ? FontWeight.Bold : FontWeight.Regular)
                  .fontColor(cell.level >= 3
                    ? $r('app.color.text_on_brand')
                    : (cell.inMonth ? $r('app.color.text_primary') : $r('app.color.text_faint')))
              }
              .layoutWeight(1)
              .height(32)
              .borderRadius(8)
              .backgroundColor(getReadingHeatColor(cell.level))
              .opacity(cell.inMonth ? 1 : 0.42)
              .border({
                width: cell.date === this.selectedDate || cell.date === readingTodayYmd() ? 1.5 : 0,
                color: cell.date === this.selectedDate
                  ? $r('app.color.brand_primary')
                  : $r('app.color.semantic_success')
              })
              .onClick(() => {
                this.selectedDate = this.selectedDate === cell.date ? '' : cell.date;
              })
            }, (cell: ReadingCalendarCell) => `${cell.date}-${cell.level}-${cell.minutes}`)
          }
          .width('100%')
        }, (_week: ReadingCalendarCell[], idx: number) => `w-${this.viewYear}-${this.viewMonth}-${idx}`)
      }
      .width('100%')

      // 底部图例 / 选中日期提示
      Row({ space: 8 }) {
        if (this.findSelectedCell(this.getGrid()) !== null) {
          Text(`${readingShortDate(this.selectedDate)}：${this.findSelectedCell(this.getGrid())!.minutes > 0
            ? `阅读 ${this.findSelectedCell(this.getGrid())!.minutes} 分钟`
            : '未记录阅读'}`)
            .fontSize(12)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
        } else {
          Text('点格子查看当日时长')
            .fontSize(11)
            .fontColor($r('app.color.text_faint'))
            .layoutWeight(1)
        }

        Row({ space: 4 }) {
          Text('少')
            .fontSize(10)
            .fontColor($r('app.color.text_faint'))
          ForEach(HEAT_LEVELS, (lvl: number) => {
            Column()
              .width(10)
              .height(10)
              .borderRadius(3)
              .backgroundColor(getReadingHeatColor(lvl))
          }, (lvl: number) => `heat-${lvl}`)
          Text('多')
            .fontSize(10)
            .fontColor($r('app.color.text_faint'))
        }
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
  }
}

interface ResolvedPlanBook {
  book: ReadingBook;
  due: string | null;
}

@ComponentV2
export struct ReadingPlanCard {
  @Require @Param plan: ReadingPlan;
  @Require @Param readerId: string;
  @Require @Param logs: ReadingLog[];
  @Require @Param books: ReadingBook[];
  @Param detailed: boolean = false;
  @Param readonly: boolean = false;
  @Param dataVersion: number = 0;

  @Event onLogBook: (bookId: string) => void = () => {};
  @Event onEdit: (plan: ReadingPlan) => void = () => {};
  @Event onNextPeriod: (plan: ReadingPlan) => void = () => {};
  @Event onDailyReminder: (plan: ReadingPlan) => void = () => {};
  @Event onDelete: (plan: ReadingPlan) => void = () => {};

  private getProgress(): ReadingPlanProgress {
    if (this.dataVersion < 0) {
      return readingPlanProgress(this.plan, [], [], readingTodayYmd());
    }
    return readingPlanProgress(this.plan, this.logs, this.books, readingTodayYmd());
  }

  private getPlanBooks(): ResolvedPlanBook[] {
    const map = new Map<string, ReadingBook>();
    for (const book of this.books) {
      map.set(book.id, book);
    }
    const items: ResolvedPlanBook[] = [];
    for (const entry of this.plan.books) {
      const found = map.get(entry.bookId);
      if (found !== undefined) {
        items.push({ book: found, due: entry.due ?? null });
      }
    }
    return items;
  }

  private getMetaSummary(progress: ReadingPlanProgress): string {
    const parts: string[] = [];
    if (progress.phase === 'active') {
      parts.push(`还剩 ${progress.remainingDays} 天`);
    }
    if (this.plan.dailyMinutes !== null) {
      parts.push(`每天 ${this.plan.dailyMinutes} 分钟`);
    }
    if (this.plan.weeklyDays !== null) {
      parts.push(`每周至少 ${this.plan.weeklyDays} 天`);
    }
    parts.push(`${this.plan.createdByName} 制定`);
    return parts.join(' · ');
  }

  @Builder
  private buildProgressBar(label: string, valueText: string, pct: number, accent: ResourceColor) {
    Column({ space: 4 }) {
      Row() {
        Text(label)
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
        Blank()
        Text(valueText)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
      }
      .width('100%')

      Stack({ alignContent: Alignment.Start }) {
        Column()
          .width('100%')
          .height(6)
          .borderRadius(999)
          .backgroundColor($r('app.color.bg_muted'))
        Column()
          .width(`${pct}%`)
          .height(6)
          .borderRadius(999)
          .backgroundColor(accent)
      }
      .width('100%')
      .height(6)
    }
    .width('100%')
  }

  build() {
    Column({ space: 12 }) {
      // 头部：名称 + 节奏胶囊
      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text(this.plan.title)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${readingShortDate(this.plan.startDate)} – ${readingShortDate(this.plan.endDate)} · ${READING_PERIOD_LABELS[this.plan.period] ?? this.plan.period}`)
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(readingPaceText(this.getProgress()))
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(getReadingPaceTextColor(readingPaceTone(this.getProgress())))
          .backgroundColor(getReadingPaceBg(readingPaceTone(this.getProgress())))
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(999)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      // 进度指标
      Column({ space: 8 }) {
        if (this.getProgress().booksTotal > 0) {
          this.buildProgressBar(
            '书目',
            `${this.getProgress().booksDone} / ${this.getProgress().booksTotal} 本`,
            readingPercent(this.getProgress().booksDone, this.getProgress().booksTotal),
            $r('app.color.semantic_success')
          );
        }
        if (this.getProgress().targetDays !== null) {
          this.buildProgressBar(
            '天数',
            `${this.getProgress().readDays} / ${this.getProgress().targetDays} 天`,
            readingPercent(this.getProgress().readDays, this.getProgress().targetDays),
            $r('app.color.brand_primary')
          );
        }
        if (this.getProgress().targetMinutes !== null) {
          this.buildProgressBar(
            '时长',
            `${this.getProgress().minutes} / ${this.getProgress().targetMinutes} 分钟`,
            readingPercent(this.getProgress().minutes, this.getProgress().targetMinutes),
            $r('app.color.semantic_violet')
          );
        }
        if (this.getProgress().booksTotal === 0 &&
          this.getProgress().targetDays === null &&
          this.getProgress().targetMinutes === null) {
          Row() {
            Text('已读')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
            Blank()
            Text(`${this.getProgress().readDays} 天 · ${this.getProgress().minutes} 分钟`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_title'))
          }
          .width('100%')
        }
      }
      .width('100%')

      // 计划书目明细
      if (this.detailed && this.getPlanBooks().length > 0) {
        Column({ space: 8 }) {
          ForEach(this.getPlanBooks(), (item: ResolvedPlanBook) => {
            Row({ space: 10 }) {
              ReadingBookCover({
                readerId: this.readerId,
                title: item.book.title,
                coverSha: item.book.cover?.thumb ?? '',
                coverWidth: 32,
                coverHeight: 44,
                cornerRadius: 6
              })

              Column({ space: 2 }) {
                Text(item.book.title)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(item.book.status === 'finished'
                    ? $r('app.color.text_muted')
                    : $r('app.color.text_title'))
                  .decoration({
                    type: item.book.status === 'finished'
                      ? TextDecorationType.LineThrough
                      : TextDecorationType.None
                  })
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (item.book.status === 'finished') {
                  Text('已读完')
                    .fontSize(11)
                    .fontColor($r('app.color.semantic_success_text'))
                } else if (item.due !== null && item.due.length > 0) {
                  Text(`${readingShortDate(item.due)}前`)
                    .fontSize(11)
                    .fontColor(item.due < readingTodayYmd()
                      ? $r('app.color.semantic_danger_text')
                      : $r('app.color.text_faint'))
                }
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              if (item.book.status !== 'finished' && this.getProgress().phase !== 'ended' && !this.readonly) {
                Button('记录')
                  .type(ButtonType.Capsule)
                  .height(28)
                  .fontSize(12)
                  .fontColor($r('app.color.brand_text'))
                  .backgroundColor($r('app.color.brand_soft'))
                  .padding({ left: 12, right: 12 })
                  .onClick(() => {
                    this.onLogBook(item.book.id);
                  })
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }, (item: ResolvedPlanBook) => `${item.book.id}-${item.book.status}-${item.due ?? ''}`)
        }
        .width('100%')
        .padding({ top: 4 })
      }

      // 备注
      if (this.detailed && this.plan.note.trim().length > 0) {
        Text(this.plan.note)
          .fontSize(12)
          .lineHeight(18)
          .fontColor($r('app.color.text_muted'))
          .width('100%')
          .padding(10)
          .borderRadius(10)
          .backgroundColor($r('app.color.bg_muted'))
      }

      // 底部元信息与操作按钮
      Column({ space: 8 }) {
        Text(this.getMetaSummary(this.getProgress()))
          .fontSize(11)
          .fontColor($r('app.color.text_faint'))
          .width('100%')

        if (!this.readonly) {
          Row({ space: 8 }) {
            if (this.getProgress().phase === 'ended') {
              Button('开始下一期')
                .type(ButtonType.Capsule)
                .height(30)
                .fontSize(12)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.brand_primary'))
                .padding({ left: 12, right: 12 })
                .onClick(() => {
                  this.onNextPeriod(this.plan);
                })
            } else {
              Button('每日提醒')
                .type(ButtonType.Capsule)
                .height(30)
                .fontSize(12)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .padding({ left: 12, right: 12 })
                .onClick(() => {
                  this.onDailyReminder(this.plan);
                })
            }

            Button('编辑')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(12)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .padding({ left: 12, right: 12 })
              .onClick(() => {
                this.onEdit(this.plan);
              })

            if (this.getProgress().phase !== 'ended') {
              Button('下一期')
                .type(ButtonType.Capsule)
                .height(30)
                .fontSize(12)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_muted'))
                .padding({ left: 10, right: 10 })
                .onClick(() => {
                  this.onNextPeriod(this.plan);
                })
            }

            Blank()

            Text('删除')
              .fontSize(12)
              .fontColor($r('app.color.semantic_danger_text'))
              .padding({ left: 6, right: 4, top: 4, bottom: 4 })
              .onClick(() => {
                this.onDelete(this.plan);
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .borderRadius(16)
    .backgroundColor($r('app.color.bg_surface'))
    .border({ width: 1, color: $r('app.color.border_subtle') })
    .opacity(this.getProgress().phase === 'ended' ? 0.85 : 1)
  }
}
