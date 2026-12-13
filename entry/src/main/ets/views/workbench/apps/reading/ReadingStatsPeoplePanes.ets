import {
  READING_READER_COLORS,
  readingShortDate,
  readingTodayYmd,
  readingYearStats
} from '../../../../common/readingLogic';
import { parseUtcIso } from '../../../../common/time';
import { getToneColorResource } from '../../../../components/InventoryComponents';
import { ReadingBookCover, ReadingReaderAvatar } from '../../../../components/ReadingComponents';
import {
  BookStatus,
  ReaderPatch,
  ReadingBook,
  ReadingInvite,
  ReadingManager,
  ReadingMonthStats,
  ReadingUser,
  ReadingYearStats
} from '../../../../models/readingModels';
import { AppStore } from '../../../../stores/AppStore';
import { ReadingStore } from '../../../../stores/ReadingStore';

@ComponentV2
export struct ReadingStatsPane {
  @Event onOpenBookEditor: (book: ReadingBook, status: BookStatus) => void = () => {};

  @Local readingStore: ReadingStore = ReadingStore.obtain();
  @Local selectedYear: number = Number(readingTodayYmd().slice(0, 4));
  @Local loadError: string = '';

  aboutToAppear(): void {
    this.fetchYear();
  }

  @Monitor('selectedYear', 'readingStore.currentReaderId', 'readingStore.dataVersion')
  onStatsSourceChanged(): void {
    this.fetchYear();
  }

  private fetchYear(): void {
    if (this.readingStore.currentReaderId.length === 0) {
      return;
    }
    this.loadError = '';
    this.readingStore.loadYear(this.selectedYear).catch((err: Error) => {
      this.loadError = err.message || '加载年度记录失败';
    });
  }

  private getAvailableYears(): number[] {
    const thisYear = Number(readingTodayYmd().slice(0, 4));
    let minYear = thisYear;
    const createdAt = this.readingStore.reader?.createdAt;
    if (createdAt !== undefined && createdAt.length > 0) {
      const parsed = parseUtcIso(createdAt);
      if (parsed !== null) {
        minYear = Math.min(minYear, parsed.getFullYear());
      }
    }
    for (const book of this.readingStore.books) {
      if (book.finishedOn !== null && book.finishedOn.length >= 4) {
        const y = Number(book.finishedOn.slice(0, 4));
        if (Number.isInteger(y) && y > 1900) {
          minYear = Math.min(minYear, y);
        }
      }
    }
    const years: number[] = [];
    for (let y = thisYear; y >= minYear; y--) {
      years.push(y);
    }
    return years;
  }

  private getStats(): ReadingYearStats {
    const _rev = this.readingStore.yearLogsRevision + this.readingStore.dataVersion;
    if (_rev < 0) {
      return readingYearStats([], [], this.selectedYear);
    }
    return readingYearStats(this.readingStore.getYearLogs(this.selectedYear), this.readingStore.books, this.selectedYear);
  }

  private getMaxMinutes(stats: ReadingYearStats): number {
    let maxVal = 60;
    for (const item of stats.months) {
      if (item.minutes > maxVal) {
        maxVal = item.minutes;
      }
    }
    return maxVal;
  }

  private getBarHeightVp(minutes: number, maxMinutes: number): number {
    if (minutes <= 0) {
      return 2;
    }
    return Math.max(6, Math.round((minutes / maxMinutes) * 112));
  }

  private getHoursText(minutes: number): string {
    return `${Math.round(minutes / 6) / 10}`;
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        // 年份切换
        Row({ space: 8 }) {
          Text('年度统计')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Blank()
          Scroll() {
            Row({ space: 6 }) {
              ForEach(this.getAvailableYears(), (year: number) => {
                Text(`${year} 年`)
                  .fontSize(12)
                  .fontWeight(this.selectedYear === year ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor(this.selectedYear === year
                    ? $r('app.color.text_on_brand')
                    : $r('app.color.text_primary'))
                  .backgroundColor(this.selectedYear === year
                    ? $r('app.color.brand_primary')
                    : $r('app.color.bg_surface'))
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(999)
                  .border({
                    width: 1,
                    color: this.selectedYear === year
                      ? $r('app.color.brand_primary')
                      : $r('app.color.border_subtle')
                  })
                  .onClick(() => {
                    this.selectedYear = year;
                  })
              }, (year: number) => `yr-${year}-${this.selectedYear === year}`)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .constraintSize({ maxWidth: '65%' })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.loadError.length > 0) {
          Text(this.loadError)
            .fontSize(12)
            .fontColor($r('app.color.semantic_danger_text'))
            .width('100%')
            .padding(10)
            .borderRadius(10)
            .backgroundColor($r('app.color.semantic_danger_soft'))
        }

        // 年度三指标
        Row({ space: 8 }) {
          Column({ space: 4 }) {
            Text('阅读天数')
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
            Row({ space: 2 }) {
              Text(`${this.getStats().days}`)
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
              Text('天')
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
                .padding({ bottom: 2 })
            }
            .alignItems(VerticalAlign.Bottom)
          }
          .layoutWeight(1)
          .padding(12)
          .borderRadius(14)
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .alignItems(HorizontalAlign.Start)

          Column({ space: 4 }) {
            Text('阅读时长')
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
            Row({ space: 2 }) {
              Text(this.getHoursText(this.getStats().minutes))
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
              Text('小时')
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
                .padding({ bottom: 2 })
            }
            .alignItems(VerticalAlign.Bottom)
          }
          .layoutWeight(1)
          .padding(12)
          .borderRadius(14)
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .alignItems(HorizontalAlign.Start)

          Column({ space: 4 }) {
            Text('读完')
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
            Row({ space: 2 }) {
              Text(`${this.getStats().finished.length}`)
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
              Text('本')
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
                .padding({ bottom: 2 })
            }
            .alignItems(VerticalAlign.Bottom)
          }
          .layoutWeight(1)
          .padding(12)
          .borderRadius(14)
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')

        // 每月阅读柱状图
        Column({ space: 10 }) {
          Text('每月阅读分钟')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .width('100%')

          Row({ space: 4 }) {
            ForEach(this.getStats().months, (item: ReadingMonthStats) => {
              Column({ space: 4 }) {
                Text(item.minutes > 0 ? `${item.minutes}` : '')
                  .fontSize(9)
                  .fontColor($r('app.color.text_faint'))
                  .height(14)
                Column() {
                  Blank()
                  Column()
                    .width('68%')
                    .height(this.getBarHeightVp(item.minutes, this.getMaxMinutes(this.getStats())))
                    .borderRadius({ topLeft: 4, topRight: 4 })
                    .backgroundColor(item.minutes > 0
                      ? $r('app.color.semantic_success')
                      : $r('app.color.bg_muted'))
                }
                .width('100%')
                .height(114)
                .alignItems(HorizontalAlign.Center)
                Text(`${item.month}月`)
                  .fontSize(10)
                  .fontColor($r('app.color.text_muted'))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Center)
            }, (item: ReadingMonthStats) => `m-${this.selectedYear}-${item.month}-${item.minutes}`)
          }
          .width('100%')
          .padding({ left: 8, right: 8, top: 14, bottom: 12 })
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.border_subtle') })
        }
        .width('100%')

        // 读完的书墙
        Column({ space: 10 }) {
          Text('读完的书墙')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .width('100%')

          if (this.getStats().finished.length > 0) {
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.getStats().finished, (book: ReadingBook) => {
                Column({ space: 5 }) {
                  ReadingBookCover({
                    readerId: this.readingStore.currentReaderId,
                    title: book.title,
                    coverSha: book.cover?.thumb ?? '',
                    coverWidth: 88,
                    coverHeight: 120,
                    cornerRadius: 10
                  })
                  Text(book.title)
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_title'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (book.finishedOn !== null && book.finishedOn.length > 0) {
                    Text(readingShortDate(book.finishedOn))
                      .fontSize(10)
                      .fontColor($r('app.color.text_faint'))
                  }
                }
                .width('33.33%')
                .padding({ left: 4, right: 4, top: 6, bottom: 10 })
                .alignItems(HorizontalAlign.Center)
                .onClick(() => {
                  if (!this.readingStore.isReadonly()) {
                    this.onOpenBookEditor(book, book.status);
                  }
                })
              }, (book: ReadingBook) =>
                `wall-${book.id}-${book.finishedOn ?? ''}-${this.readingStore.coverCacheRevision}`)
            }
            .width('100%')
            .padding(10)
            .borderRadius(16)
            .backgroundColor($r('app.color.bg_surface'))
            .border({ width: 1, color: $r('app.color.border_subtle') })
          } else {
            Text(`${this.selectedYear} 年还没有读完的书。记录阅读时勾选“读完了这本书”，它就会出现在这里。`)
              .fontSize(12)
              .lineHeight(18)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
              .padding(16)
              .borderRadius(14)
              .backgroundColor($r('app.color.bg_surface'))
              .border({ width: 1, color: $r('app.color.border_subtle') })
          }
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
export struct ReadingPeoplePane {
  @Local readingStore: ReadingStore = ReadingStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local readerName: string = '';
  @Local readerColor: string = 'green';
  @Local birthYearText: string = '';
  @Local savingProfile: boolean = false;

  @Local searchQuery: string = '';
  @Local searchResults: ReadingUser[] = [];
  @Local searching: boolean = false;
  @Local invitingUserId: string = '';

  private searchTimer: number = -1;

  aboutToAppear(): void {
    this.syncReaderFields();
  }

  aboutToDisappear(): void {
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
  }

  @Monitor('readingStore.currentReaderId', 'readingStore.dataVersion')
  onReaderChanged(): void {
    this.syncReaderFields();
  }

  private syncReaderFields(): void {
    const r = this.readingStore.reader;
    this.readerName = r?.name ?? '';
    this.readerColor = r?.color ?? 'green';
    this.birthYearText = r?.birthYear !== null && r?.birthYear !== undefined ? `${r.birthYear}` : '';
  }

  private isDirty(): boolean {
    const r = this.readingStore.reader;
    if (r === null) {
      return false;
    }
    const parsedYear = this.birthYearText.trim().length > 0 ? Number(this.birthYearText.trim()) : null;
    return this.readerName.trim() !== r.name ||
      this.readerColor !== r.color ||
      (r.kind === 'managed' && parsedYear !== r.birthYear);
  }

  private async saveProfile(): Promise<void> {
    const r = this.readingStore.reader;
    if (r === null || this.savingProfile) {
      return;
    }
    const trimmed = this.readerName.trim();
    if (trimmed.length === 0) {
      this.appStore.showToast('读者名称不能为空');
      return;
    }
    const patch: ReaderPatch = { name: trimmed, color: this.readerColor };
    if (r.kind === 'managed') {
      const yearStr = this.birthYearText.trim();
      if (yearStr.length === 0) {
        patch.birthYear = null;
      } else {
        const y = Number(yearStr);
        if (!Number.isInteger(y) || y < 1900 || y > Number(readingTodayYmd().slice(0, 4))) {
          this.appStore.showToast('出生年份无效');
          return;
        }
        patch.birthYear = y;
      }
    }
    this.savingProfile = true;
    try {
      await this.readingStore.updateReader(r.id, patch);
      this.appStore.showToast('已保存读者信息');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '保存失败');
    } finally {
      this.savingProfile = false;
    }
  }

  private scheduleSearch(text: string): void {
    this.searchQuery = text;
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
    const keyword = text.trim();
    const readerId = this.readingStore.currentReaderId;
    if (keyword.length < 2 || readerId.length === 0) {
      this.searchResults = [];
      this.searching = false;
      return;
    }
    this.searching = true;
    this.searchTimer = setTimeout(() => {
      this.searchTimer = -1;
      this.readingStore.searchUsers(keyword, readerId)
        .then((list: ReadingUser[]) => {
          if (this.searchQuery.trim() === keyword) {
            this.searchResults = list;
          }
        })
        .catch((err: Error) => {
          this.appStore.showToast(err.message || '搜索用户失败');
        })
        .finally(() => {
          if (this.searchQuery.trim() === keyword) {
            this.searching = false;
          }
        });
    }, 260);
  }

  private async inviteUser(user: ReadingUser): Promise<void> {
    const readerId = this.readingStore.currentReaderId;
    if (readerId.length === 0 || this.invitingUserId.length > 0) {
      return;
    }
    this.invitingUserId = user.id;
    try {
      await this.readingStore.inviteManagers(readerId, [user.id]);
      this.searchResults = this.searchResults.map<ReadingUser>((item: ReadingUser): ReadingUser => {
        if (item.id === user.id) {
          return {
            id: item.id,
            username: item.username,
            nickname: item.nickname,
            manager: item.manager,
            invited: true
          };
        }
        return item;
      });
      this.appStore.showToast(`已邀请 ${user.nickname || user.username}，对方同意后生效`);
    } catch (error) {
      this.appStore.showToast((error as Error).message || '邀请失败');
    } finally {
      this.invitingUserId = '';
    }
  }

  private managerDisplayName(manager: ReadingManager): string {
    return manager.nickname.trim().length > 0 ? manager.nickname.trim() : manager.username;
  }

  private inviteDisplayName(invite: ReadingInvite): string {
    return invite.kind === 'plan_for' ? invite.fromName : invite.toName;
  }

  private canCancelInvite(invite: ReadingInvite): boolean {
    return invite.fromUserId === this.readingStore.getMyUserId() ||
      (invite.kind === 'manage' && this.readingStore.isCurrentOwner());
  }

  private confirmRemoveManager(manager: ReadingManager): void {
    const reader = this.readingStore.reader;
    if (reader === null) {
      return;
    }
    const leaving = manager.userId === this.readingStore.getMyUserId();
    const label = this.managerDisplayName(manager);
    this.getUIContext().showAlertDialog({
      title: leaving ? '不再管理' : '移除共同管理人',
      message: leaving
        ? `不再管理「${reader.name}」？之后将看不到他的计划和记录。`
        : `移除共同管理人 ${label}？`,
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: leaving ? '退出' : '移除',
        fontColor: $r('app.color.semantic_danger'),
        action: () => {
          this.readingStore.removeManager(reader.id, manager.userId)
            .then(() => {
              this.appStore.showToast(leaving ? '已退出管理' : '已移除管理人');
            })
            .catch((err: Error) => {
              this.appStore.showToast(err.message || '操作失败');
            });
        }
      }
    });
  }

  private confirmDeleteReader(): void {
    const reader = this.readingStore.reader;
    if (reader === null) {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '删除读者',
      message: `删除「${reader.name}」及其全部书、计划和阅读记录？共同管理人也会看不到，此操作无法恢复。`,
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: '确认删除',
        fontColor: $r('app.color.semantic_danger'),
        action: () => {
          const targetName = reader.name;
          this.readingStore.deleteReader(reader.id)
            .then(() => {
              this.appStore.showToast(`已删除读者「${targetName}」`);
            })
            .catch((err: Error) => {
              this.appStore.showToast(err.message || '删除失败');
            });
        }
      }
    });
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        // 读者信息卡片
        if (this.readingStore.reader !== null) {
          Column({ space: 12 }) {
            Text('读者信息')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
              .width('100%')

            Column({ space: 6 }) {
              Text('名称')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
              TextInput({ text: this.readerName, placeholder: '读者名称' })
                .width('100%')
                .height(40)
                .fontSize(14)
                .maxLength(20)
                .enabled(this.readingStore.isCurrentOwner() && !this.readingStore.isReadonly())
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .padding({ left: 12, right: 12 })
                .onChange((val: string) => {
                  this.readerName = val;
                })
            }
            .width('100%')

            if (this.readingStore.reader.kind === 'managed') {
              Column({ space: 6 }) {
                Text('出生年份（可不填）')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')
                TextInput({ text: this.birthYearText, placeholder: '如：2018' })
                  .width('100%')
                  .height(40)
                  .fontSize(14)
                  .type(InputType.Number)
                  .maxLength(4)
                  .enabled(this.readingStore.isCurrentOwner() && !this.readingStore.isReadonly())
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .padding({ left: 12, right: 12 })
                  .onChange((val: string) => {
                    this.birthYearText = val;
                  })
              }
              .width('100%')
            }

            Column({ space: 8 }) {
              Text('颜色')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
              Row({ space: 10 }) {
                ForEach(READING_READER_COLORS, (tone: string) => {
                  Stack({ alignContent: Alignment.Center }) {
                    Column()
                      .width(28)
                      .height(28)
                      .borderRadius(14)
                      .backgroundColor(getToneColorResource(tone))
                      .border({
                        width: this.readerColor === tone ? 2.5 : 0,
                        color: $r('app.color.text_title')
                      })
                    if (this.readerColor === tone) {
                      Text('✓')
                        .fontSize(12)
                        .fontWeight(FontWeight.Bold)
                        .fontColor($r('app.color.wb_app_icon_fg'))
                    }
                  }
                  .onClick(() => {
                    if (this.readingStore.isCurrentOwner() && !this.readingStore.isReadonly()) {
                      this.readerColor = tone;
                    }
                  })
                }, (tone: string) => `tone-${tone}-${this.readerColor === tone}`)
              }
              .width('100%')
            }
            .width('100%')

            if (this.readingStore.isCurrentOwner()) {
              Row() {
                Blank()
                Button(this.savingProfile ? '保存中…' : '保存修改')
                  .type(ButtonType.Capsule)
                  .height(34)
                  .fontSize(13)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.brand_primary'))
                  .padding({ left: 16, right: 16 })
                  .enabled(!this.readingStore.isReadonly() && this.isDirty() && !this.savingProfile)
                  .opacity(!this.readingStore.isReadonly() && this.isDirty() ? 1 : 0.45)
                  .onClick(() => {
                    this.saveProfile().catch(() => {});
                  })
              }
              .width('100%')
            }
          }
          .width('100%')
          .padding(14)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.border_subtle') })
        }

        // 管理人列表与邀请
        Column({ space: 12 }) {
          Text(this.readingStore.reader?.kind === 'self' ? '谁在帮我制定计划' : '管理人')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .width('100%')

          Text(this.readingStore.reader?.kind === 'self'
            ? '共同管理人可以给你建计划、加书、看进度和帮你记录。你也可以邀请家人、老师帮你制定计划。'
            : `所有人与共同管理人都能做计划、帮${this.readingStore.reader?.name ?? ''}记录阅读、看统计；只有所有人能邀请或移除管理人、删除读者。`)
            .fontSize(12)
            .lineHeight(18)
            .fontColor($r('app.color.text_muted'))
            .width('100%')

          Column({ space: 8 }) {
            ForEach(this.readingStore.managers, (manager: ReadingManager) => {
              Row({ space: 10 }) {
                ReadingReaderAvatar({
                  label: this.managerDisplayName(manager),
                  tone: 'slate',
                  avatarSize: 34
                })
                Column({ space: 2 }) {
                  Text(`${this.managerDisplayName(manager)}${manager.userId === this.readingStore.getMyUserId() ? '（我）' : ''}`)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_title'))
                  Text(`@${manager.username}`)
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Text(manager.role === 'owner' ? '所有人' : '共同管理人')
                  .fontSize(11)
                  .fontColor($r('app.color.text_muted'))
                  .backgroundColor($r('app.color.bg_muted'))
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .borderRadius(999)

                if (manager.role !== 'owner' && !this.readingStore.isReadonly() &&
                  (this.readingStore.isCurrentOwner() || manager.userId === this.readingStore.getMyUserId())) {
                  Text(manager.userId === this.readingStore.getMyUserId() ? '退出' : '移除')
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .padding({ left: 6, top: 4, bottom: 4 })
                    .onClick(() => {
                      this.confirmRemoveManager(manager);
                    })
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }, (manager: ReadingManager) => `${manager.userId}-${manager.role}`)
          }
          .width('100%')

          // 当前读者待处理的邀请
          if (this.readingStore.readerInvites.length > 0) {
            Column({ space: 8 }) {
              Text('等待对方同意')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
                .padding({ top: 4 })

              ForEach(this.readingStore.readerInvites, (invite: ReadingInvite) => {
                Row({ space: 10 }) {
                  ReadingReaderAvatar({
                    label: this.inviteDisplayName(invite),
                    tone: 'slate',
                    avatarSize: 32
                  })
                  Column({ space: 2 }) {
                    Text(this.inviteDisplayName(invite))
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                    Text(invite.kind === 'plan_for' ? '请求为你制定计划' : '已邀请共同管理')
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  if (this.canCancelInvite(invite) && !this.readingStore.isReadonly()) {
                    Text('撤回')
                      .fontSize(12)
                      .fontColor($r('app.color.brand_text'))
                      .padding({ left: 8, top: 4, bottom: 4 })
                      .onClick(() => {
                        this.readingStore.cancelInvite(invite.id)
                          .then(() => {
                            this.appStore.showToast('已撤回邀请');
                          })
                          .catch((err: Error) => {
                            this.appStore.showToast(err.message || '撤回失败');
                          });
                      })
                  }
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              }, (invite: ReadingInvite) => invite.id)
            }
            .width('100%')
          }

          // 邀请共同管理人搜索区
          if (this.readingStore.isCurrentOwner() && !this.readingStore.isReadonly()) {
            Column({ space: 8 }) {
              Text(this.readingStore.reader?.kind === 'self' ? '邀请别人帮我制定计划' : '邀请家人一起管理')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title'))
                .width('100%')
                .padding({ top: 6 })

              TextInput({ placeholder: '搜索账号或昵称（至少 2 个字）', text: this.searchQuery })
                .width('100%')
                .height(38)
                .fontSize(13)
                .fontColor($r('app.color.text_primary'))
                .placeholderColor($r('app.color.text_faint'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .padding({ left: 12, right: 12 })
                .onChange((val: string) => {
                  this.scheduleSearch(val);
                })

              if (this.searching) {
                Text('正在搜索…')
                  .fontSize(12)
                  .fontColor($r('app.color.text_faint'))
                  .width('100%')
              } else if (this.searchQuery.trim().length >= 2 && this.searchResults.length === 0) {
                Text('没有找到匹配的用户')
                  .fontSize(12)
                  .fontColor($r('app.color.text_faint'))
                  .width('100%')
              } else if (this.searchResults.length > 0) {
                Column({ space: 8 }) {
                  ForEach(this.searchResults, (user: ReadingUser) => {
                    Row({ space: 10 }) {
                      ReadingReaderAvatar({
                        label: user.nickname || user.username,
                        tone: 'slate',
                        avatarSize: 32
                      })
                      Column({ space: 2 }) {
                        Text(user.nickname || user.username)
                          .fontSize(13)
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.text_title'))
                        Text(`@${user.username}`)
                          .fontSize(11)
                          .fontColor($r('app.color.text_faint'))
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)

                      if (user.manager) {
                        Text('已是管理人')
                          .fontSize(11)
                          .fontColor($r('app.color.text_faint'))
                      } else if (user.invited) {
                        Text('已邀请')
                          .fontSize(11)
                          .fontColor($r('app.color.text_faint'))
                      } else {
                        Button(this.invitingUserId === user.id ? '发送中' : '邀请')
                          .type(ButtonType.Capsule)
                          .height(28)
                          .fontSize(12)
                          .fontColor($r('app.color.text_on_brand'))
                          .backgroundColor($r('app.color.brand_primary'))
                          .padding({ left: 12, right: 12 })
                          .enabled(this.invitingUserId.length === 0)
                          .onClick(() => {
                            this.inviteUser(user).catch(() => {});
                          })
                      }
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)
                  }, (user: ReadingUser) => `${user.id}-${user.manager}-${user.invited}`)
                }
                .width('100%')
              }
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding(14)
        .borderRadius(16)
        .backgroundColor($r('app.color.bg_surface'))
        .border({ width: 1, color: $r('app.color.border_subtle') })

        // 危险区：删除代管读者
        if (this.readingStore.reader?.kind === 'managed' && this.readingStore.isCurrentOwner()) {
          Column({ space: 10 }) {
            Text('删除读者')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.semantic_danger_text'))
              .width('100%')
            Text(`删除「${this.readingStore.reader.name}」以及他的全部书、计划和阅读记录，共同管理人也会看不到，无法恢复。`)
              .fontSize(12)
              .lineHeight(18)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            Row() {
              Button('删除读者')
                .type(ButtonType.Capsule)
                .height(34)
                .fontSize(13)
                .fontColor($r('app.color.semantic_danger_text'))
                .backgroundColor($r('app.color.semantic_danger_soft'))
                .border({ width: 1, color: $r('app.color.semantic_danger_border') })
                .padding({ left: 16, right: 16 })
                .enabled(!this.readingStore.isReadonly())
                .onClick(() => {
                  this.confirmDeleteReader();
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .borderRadius(16)
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.semantic_danger_border') })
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
