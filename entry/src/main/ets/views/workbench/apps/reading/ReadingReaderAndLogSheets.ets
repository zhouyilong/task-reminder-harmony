import {
  READING_QUICK_MINUTES,
  READING_READER_COLORS,
  readingShortDate,
  readingStreakOf,
  readingTodayYmd,
  sortReadingBooks,
  validateReadingLogDate
} from '../../../../common/readingLogic';
import { formatDate, generateUuidV4, now, parseBusinessDateTime } from '../../../../common/time';
import { getToneColorResource } from '../../../../components/InventoryComponents';
import { ReadingReaderAvatar } from '../../../../components/ReadingComponents';
import {
  LogCreateRequest,
  LogPatch,
  ReaderCreateRequest,
  ReadingBook,
  ReadingDailyReminderRequest,
  ReadingInvite,
  ReadingLog,
  ReadingPlan,
  ReadingReader,
  ReadingUser
} from '../../../../models/readingModels';
import { AppStore } from '../../../../stores/AppStore';
import { ReadingStore } from '../../../../stores/ReadingStore';

@ComponentV2
export struct ReadingReaderSwitcherSheet {
  @Event onClose: () => void = () => {};
  @Event onOpenAddReader: () => void = () => {};

  @Local readingStore: ReadingStore = ReadingStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();
  @Local busyInviteId: string = '';

  private handleSelectReader(readerId: string): void {
    this.readingStore.openReader(readerId)
      .then(() => {
        this.onClose();
      })
      .catch((err: Error) => {
        this.appStore.showToast(err.message || '切换读者失败');
      });
  }

  private handleAcceptInvite(invite: ReadingInvite): void {
    if (this.busyInviteId.length > 0) {
      return;
    }
    this.busyInviteId = invite.id;
    this.readingStore.acceptInvite(invite.id)
      .then(() => {
        this.appStore.showToast('已同意邀请');
        this.onClose();
      })
      .catch((err: Error) => {
        this.appStore.showToast(err.message || '操作失败');
      })
      .finally(() => {
        this.busyInviteId = '';
      });
  }

  private handleDeclineInvite(invite: ReadingInvite): void {
    if (this.busyInviteId.length > 0) {
      return;
    }
    this.busyInviteId = invite.id;
    this.readingStore.declineInvite(invite.id)
      .then(() => {
        this.appStore.showToast('已拒绝邀请');
      })
      .catch((err: Error) => {
        this.appStore.showToast(err.message || '操作失败');
      })
      .finally(() => {
        this.busyInviteId = '';
      });
  }

  private handleCancelSent(invite: ReadingInvite): void {
    if (this.busyInviteId.length > 0) {
      return;
    }
    this.busyInviteId = invite.id;
    this.readingStore.cancelInvite(invite.id)
      .then(() => {
        this.appStore.showToast('已撤回请求');
      })
      .catch((err: Error) => {
        this.appStore.showToast(err.message || '撤回失败');
      })
      .finally(() => {
        this.busyInviteId = '';
      });
  }

  build() {
    Column({ space: 12 }) {
      Row() {
        Text('切换读者')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
      }
      .width('100%')
      .constraintSize({ minHeight: 40 })
      .padding({ left: 16, right: 64, top: 16 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 14 }) {
          // 读者列表
          Column({ space: 8 }) {
            ForEach(this.readingStore.readers, (reader: ReadingReader) => {
              Row({ space: 12 }) {
                ReadingReaderAvatar({
                  label: this.readingStore.getReaderLabel(reader),
                  tone: reader.color,
                  avatarSize: 38
                })

                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text(this.readingStore.getReaderLabel(reader))
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                    if (reader.lastReadOn === readingTodayYmd()) {
                      Text('今天已读 ✓')
                        .fontSize(10)
                        .fontColor($r('app.color.semantic_success_text'))
                        .backgroundColor($r('app.color.semantic_success_soft'))
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .borderRadius(999)
                    }
                  }
                  Text(reader.myRole === 'manager'
                    ? (reader.kind === 'self' ? '帮他制定计划' : '共同管理')
                    : (reader.kind === 'managed' ? '代管读者' : '我自己'))
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (reader.id === this.readingStore.currentReaderId) {
                  Text('当前')
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.brand_text'))
                }
              }
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor(reader.id === this.readingStore.currentReaderId
                ? $r('app.color.brand_soft')
                : $r('app.color.bg_muted'))
              .border({
                width: 1,
                color: reader.id === this.readingStore.currentReaderId
                  ? $r('app.color.brand_border')
                  : Color.Transparent
              })
              .onClick(() => {
                this.handleSelectReader(reader.id);
              })
            }, (reader: ReadingReader) =>
              `${reader.id}-${reader.name}-${reader.color}-${reader.lastReadOn ?? ''}-${this.readingStore.currentReaderId === reader.id}`)

            if (!this.readingStore.isReadonly()) {
              Button('+ 添加读者')
                .type(ButtonType.Capsule)
                .width('100%')
                .height(40)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .border({ width: 1, color: $r('app.color.brand_border') })
                .margin({ top: 4 })
                .onClick(() => {
                  this.onOpenAddReader();
                })
            }
          }
          .width('100%')

          // 收到的待处理邀请
          if (this.readingStore.invites.length > 0) {
            Column({ space: 8 }) {
              Text(`待处理邀请（${this.readingStore.invites.length}）`)
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_muted'))
                .width('100%')

              ForEach(this.readingStore.invites, (invite: ReadingInvite) => {
                Column({ space: 8 }) {
                  Text(invite.kind === 'plan_for'
                    ? `${invite.fromName} 想为你制定读书计划`
                    : `${invite.fromName} 邀请你一起管理「${invite.readerName}」的阅读`)
                    .fontSize(13)
                    .lineHeight(19)
                    .fontColor($r('app.color.text_title'))
                    .width('100%')

                  Row({ space: 8 }) {
                    Button('同意')
                      .type(ButtonType.Capsule)
                      .height(30)
                      .fontSize(12)
                      .fontColor($r('app.color.text_on_brand'))
                      .backgroundColor($r('app.color.brand_primary'))
                      .padding({ left: 14, right: 14 })
                      .enabled(!this.readingStore.isReadonly() && this.busyInviteId.length === 0)
                      .onClick(() => {
                        this.handleAcceptInvite(invite);
                      })
                    Button('拒绝')
                      .type(ButtonType.Capsule)
                      .height(30)
                      .fontSize(12)
                      .fontColor($r('app.color.text_primary'))
                      .backgroundColor($r('app.color.bg_surface'))
                      .border({ width: 1, color: $r('app.color.border_subtle') })
                      .padding({ left: 14, right: 14 })
                      .enabled(!this.readingStore.isReadonly() && this.busyInviteId.length === 0)
                      .onClick(() => {
                        this.handleDeclineInvite(invite);
                      })
                  }
                  .width('100%')
                }
                .width('100%')
                .padding(12)
                .borderRadius(14)
                .backgroundColor($r('app.color.semantic_warning_soft'))
                .border({ width: 1, color: $r('app.color.semantic_warning_border') })
              }, (invite: ReadingInvite) => invite.id)
            }
            .width('100%')
          }

          // 发出的 plan_for 请求
          if (this.readingStore.sent.length > 0) {
            Column({ space: 8 }) {
              Text('等待对方同意')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_muted'))
                .width('100%')

              ForEach(this.readingStore.sent, (invite: ReadingInvite) => {
                Row({ space: 8 }) {
                  Text(`为 ${invite.toName} 制定计划`)
                    .fontSize(13)
                    .fontColor($r('app.color.text_primary'))
                    .layoutWeight(1)
                  if (!this.readingStore.isReadonly()) {
                    Text('撤回')
                      .fontSize(12)
                      .fontColor($r('app.color.brand_text'))
                      .padding({ left: 8, top: 4, bottom: 4 })
                      .onClick(() => {
                        this.handleCancelSent(invite);
                      })
                  }
                }
                .width('100%')
                .padding(12)
                .borderRadius(12)
                .backgroundColor($r('app.color.bg_muted'))
                .alignItems(VerticalAlign.Center)
              }, (invite: ReadingInvite) => invite.id)
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 28 })
      }
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }
}

@ComponentV2
export struct ReadingAddReaderSheet {
  @Param sessionKey: number = 0;
  @Event onClose: () => void = () => {};

  @Local readingStore: ReadingStore = ReadingStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local mode: 'managed' | 'account' = 'managed';
  @Local name: string = '';
  @Local birthYearText: string = '';
  @Local color: string = 'rose';
  @Local query: string = '';
  @Local users: ReadingUser[] = [];
  @Local searching: boolean = false;
  @Local saving: boolean = false;
  @Local errorText: string = '';

  private searchTimer: number = -1;

  aboutToAppear(): void {
    this.resetForm();
  }

  aboutToDisappear(): void {
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
  }

  @Monitor('sessionKey')
  onSessionChanged(): void {
    this.resetForm();
  }

  private resetForm(): void {
    this.mode = 'managed';
    this.name = '';
    this.birthYearText = '';
    const idx = Math.floor(Math.random() * READING_READER_COLORS.length);
    this.color = READING_READER_COLORS[idx] ?? 'rose';
    this.query = '';
    this.users = [];
    this.searching = false;
    this.saving = false;
    this.errorText = '';
  }

  private async submitManaged(): Promise<void> {
    const trimmed = this.name.trim();
    if (trimmed.length === 0) {
      this.errorText = '请填写昵称';
      return;
    }
    let birthYear: number | null = null;
    if (this.birthYearText.trim().length > 0) {
      const y = Number(this.birthYearText.trim());
      if (!Number.isInteger(y) || y < 1900 || y > Number(readingTodayYmd().slice(0, 4))) {
        this.errorText = '出生年份无效';
        return;
      }
      birthYear = y;
    }
    this.saving = true;
    this.errorText = '';
    try {
      const req: ReaderCreateRequest = {
        id: generateUuidV4(),
        name: trimmed,
        color: this.color,
        birthYear: birthYear
      };
      await this.readingStore.createReader(req);
      this.appStore.showToast(`已添加读者「${trimmed}」`);
      this.onClose();
    } catch (error) {
      this.errorText = (error as Error).message || '添加失败';
    } finally {
      this.saving = false;
    }
  }

  private scheduleSearch(text: string): void {
    this.query = text;
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
    const keyword = text.trim();
    if (keyword.length < 2) {
      this.users = [];
      this.searching = false;
      return;
    }
    this.searching = true;
    this.errorText = '';
    this.searchTimer = setTimeout(() => {
      this.searchTimer = -1;
      this.readingStore.searchUsers(keyword)
        .then((list: ReadingUser[]) => {
          if (this.query.trim() === keyword) {
            this.users = list;
          }
        })
        .catch((err: Error) => {
          this.errorText = err.message || '搜索失败';
        })
        .finally(() => {
          if (this.query.trim() === keyword) {
            this.searching = false;
          }
        });
    }, 260);
  }

  private async sendPlanRequest(user: ReadingUser): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    try {
      await this.readingStore.requestPlanFor(user.id);
      this.users = this.users.map<ReadingUser>((item: ReadingUser): ReadingUser => {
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
      this.appStore.showToast(`已向 ${user.nickname || user.username} 发送请求，对方同意后生效`);
    } catch (error) {
      this.errorText = (error as Error).message || '发送请求失败';
    } finally {
      this.saving = false;
    }
  }

  build() {
    Column({ space: 12 }) {
      Row() {
        Text('添加读者')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
      }
      .width('100%')
      .constraintSize({ minHeight: 40 })
      .padding({ left: 16, right: 64, top: 16 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 14 }) {
          // 两种类型选择
          Column({ space: 8 }) {
            Column({ space: 4 }) {
              Text('添加孩子或家人')
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.mode === 'managed' ? $r('app.color.brand_text') : $r('app.color.text_title'))
              Text('对方没有账号：由你建档、做计划、帮他打卡，之后可以邀请家人一起管理。')
                .fontSize(12)
                .lineHeight(17)
                .fontColor($r('app.color.text_muted'))
            }
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor(this.mode === 'managed' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
            .border({
              width: 1,
              color: this.mode === 'managed' ? $r('app.color.brand_border') : Color.Transparent
            })
            .alignItems(HorizontalAlign.Start)
            .onClick(() => {
              this.mode = 'managed';
              this.errorText = '';
            })

            Column({ space: 4 }) {
              Text('为有账号的人制定计划')
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.mode === 'account' ? $r('app.color.brand_text') : $r('app.color.text_title'))
              Text('对方同意后，你可以给他建计划、看进度，由他自己打卡。')
                .fontSize(12)
                .lineHeight(17)
                .fontColor($r('app.color.text_muted'))
            }
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor(this.mode === 'account' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
            .border({
              width: 1,
              color: this.mode === 'account' ? $r('app.color.brand_border') : Color.Transparent
            })
            .alignItems(HorizontalAlign.Start)
            .onClick(() => {
              this.mode = 'account';
              this.errorText = '';
            })
          }
          .width('100%')

          if (this.mode === 'managed') {
            Column({ space: 12 }) {
              Column({ space: 6 }) {
                Text('昵称 *')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')
                TextInput({ text: this.name, placeholder: '如：朵朵' })
                  .width('100%')
                  .height(42)
                  .fontSize(14)
                  .maxLength(20)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .padding({ left: 12, right: 12 })
                  .onChange((val: string) => {
                    this.name = val;
                  })
              }
              .width('100%')

              Column({ space: 6 }) {
                Text('出生年份（可不填）')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')
                TextInput({ text: this.birthYearText, placeholder: '如：2018' })
                  .width('100%')
                  .height(42)
                  .fontSize(14)
                  .type(InputType.Number)
                  .maxLength(4)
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
                          width: this.color === tone ? 2.5 : 0,
                          color: $r('app.color.text_title')
                        })
                      if (this.color === tone) {
                        Text('✓')
                          .fontSize(12)
                          .fontWeight(FontWeight.Bold)
                          .fontColor($r('app.color.wb_app_icon_fg'))
                      }
                    }
                    .onClick(() => {
                      this.color = tone;
                    })
                  }, (tone: string) => `add-tone-${tone}-${this.color === tone}`)
                }
                .width('100%')
              }
              .width('100%')

              if (this.errorText.length > 0) {
                Text(this.errorText)
                  .fontSize(12)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .width('100%')
              }

              Button(this.saving ? '添加中…' : '添加读者')
                .type(ButtonType.Capsule)
                .width('100%')
                .height(42)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.brand_primary'))
                .enabled(!this.saving)
                .onClick(() => {
                  this.submitManaged().catch(() => {});
                })
            }
            .width('100%')
          } else {
            Column({ space: 10 }) {
              TextInput({ text: this.query, placeholder: '搜索账号或昵称（至少 2 个字）' })
                .width('100%')
                .height(42)
                .fontSize(14)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .padding({ left: 12, right: 12 })
                .onChange((val: string) => {
                  this.scheduleSearch(val);
                })

              if (this.errorText.length > 0) {
                Text(this.errorText)
                  .fontSize(12)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .width('100%')
              }

              if (this.searching) {
                Text('正在搜索…')
                  .fontSize(12)
                  .fontColor($r('app.color.text_faint'))
                  .width('100%')
              } else if (this.query.trim().length >= 2 && this.users.length === 0) {
                Text('没有找到匹配的用户')
                  .fontSize(12)
                  .fontColor($r('app.color.text_faint'))
                  .width('100%')
              } else {
                Column({ space: 8 }) {
                  ForEach(this.users, (user: ReadingUser) => {
                    Row({ space: 10 }) {
                      ReadingReaderAvatar({
                        label: user.nickname || user.username,
                        tone: 'slate',
                        avatarSize: 34
                      })
                      Column({ space: 2 }) {
                        Text(user.nickname || user.username)
                          .fontSize(14)
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.text_title'))
                        Text(`@${user.username}`)
                          .fontSize(11)
                          .fontColor($r('app.color.text_faint'))
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)

                      if (user.manager) {
                        Text('已在制定中')
                          .fontSize(11)
                          .fontColor($r('app.color.text_faint'))
                      } else if (user.invited) {
                        Text('等待同意')
                          .fontSize(11)
                          .fontColor($r('app.color.text_faint'))
                      } else {
                        Button('发送请求')
                          .type(ButtonType.Capsule)
                          .height(30)
                          .fontSize(12)
                          .fontColor($r('app.color.text_on_brand'))
                          .backgroundColor($r('app.color.brand_primary'))
                          .padding({ left: 12, right: 12 })
                          .enabled(!this.saving)
                          .onClick(() => {
                            this.sendPlanRequest(user).catch(() => {});
                          })
                      }
                    }
                    .width('100%')
                    .padding(10)
                    .borderRadius(12)
                    .backgroundColor($r('app.color.bg_muted'))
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
        .padding({ left: 16, right: 16, bottom: 28 })
      }
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }
}

@ComponentV2
export struct ReadingLogEditorSheet {
  @Param editingLog: ReadingLog | null = null;
  @Param initialBookId: string = '';
  @Param initialMinutes: number = 20;
  @Param sessionKey: number = 0;
  @Event onClose: () => void = () => {};

  @Local readingStore: ReadingStore = ReadingStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local bookId: string = '';
  @Local minutesText: string = '20';
  @Local readOn: string = readingTodayYmd();
  @Local pageToText: string = '';
  @Local note: string = '';
  @Local together: boolean = false;
  @Local finishBook: boolean = false;
  @Local saving: boolean = false;
  @Local errorText: string = '';

  aboutToAppear(): void {
    this.initForm();
  }

  @Monitor('sessionKey')
  onSessionChanged(): void {
    this.initForm();
  }

  private getBookChoices(): ReadingBook[] {
    const sorted = sortReadingBooks(this.readingStore.books);
    return sorted.filter((book: ReadingBook): boolean =>
      book.status !== 'abandoned' || book.id === this.bookId);
  }

  private getSelectedBook(): ReadingBook | null {
    return this.bookId.length > 0 ? this.readingStore.getBookById(this.bookId) : null;
  }

  private initForm(): void {
    this.errorText = '';
    this.finishBook = false;
    this.saving = false;
    const log = this.editingLog;
    if (log !== null) {
      this.bookId = log.bookId !== null && this.readingStore.getBookById(log.bookId) !== null ? log.bookId : '';
      this.minutesText = `${log.minutes}`;
      this.readOn = log.readOn;
      this.pageToText = log.pageTo !== null ? `${log.pageTo}` : '';
      this.note = log.note;
      this.together = log.together;
    } else {
      const choices = this.getBookChoices();
      const firstReading = choices.find((item: ReadingBook): boolean => item.status === 'reading');
      this.bookId = this.initialBookId.length > 0 ? this.initialBookId : (firstReading?.id ?? '');
      this.minutesText = `${this.initialMinutes > 0 ? this.initialMinutes : 20}`;
      this.readOn = readingTodayYmd();
      this.pageToText = '';
      this.note = '';
      this.together = false;
    }
  }

  private openDatePicker(): void {
    const parsed = parseBusinessDateTime(`${this.readOn}T00:00:00`) ?? now();
    const options: DatePickerDialogOptions = {
      start: new Date(2020, 0, 1),
      end: now(),
      selected: parsed,
      showTime: false,
      onDateAccept: (value: Date) => {
        this.readOn = formatDate(value);
      }
    };
    this.getUIContext().showDatePickerDialog(options);
  }

  private async submit(): Promise<void> {
    const mins = Number(this.minutesText.trim());
    if (!Number.isInteger(mins) || mins < 1 || mins > 600) {
      this.errorText = '阅读时长须在 1–600 分钟之间';
      return;
    }
    if (this.editingLog === null) {
      const dateErr = validateReadingLogDate(this.readOn, readingTodayYmd());
      if (dateErr !== null) {
        this.errorText = dateErr;
        return;
      }
    }
    let pageTo: number | null = null;
    const selectedBook = this.getSelectedBook();
    if (this.pageToText.trim().length > 0) {
      const parsed = Number(this.pageToText.trim());
      if (!Number.isInteger(parsed) || parsed < 1 || parsed > 100000) {
        this.errorText = '页码须为正整数';
        return;
      }
      if (selectedBook !== null && selectedBook.totalPages !== null && parsed > selectedBook.totalPages) {
        this.errorText = `页码不能超过总页数（${selectedBook.totalPages} 页）`;
        return;
      }
      pageTo = parsed;
    }

    this.saving = true;
    this.errorText = '';
    const finishingTitle = this.editingLog === null && this.finishBook && selectedBook !== null ? selectedBook.title : '';
    try {
      if (this.editingLog !== null) {
        const patch: LogPatch = {
          bookId: this.bookId.length > 0 ? this.bookId : null,
          readOn: this.readOn,
          minutes: mins,
          pageTo: pageTo,
          note: this.note,
          together: this.together
        };
        await this.readingStore.updateLog(this.editingLog.id, patch);
        this.appStore.showToast('已保存阅读记录');
      } else {
        const req: LogCreateRequest = {
          id: generateUuidV4(),
          bookId: this.bookId.length > 0 ? this.bookId : null,
          readOn: this.readOn,
          minutes: mins,
          pageTo: pageTo,
          note: this.note,
          together: this.together,
          finishBook: this.finishBook
        };
        await this.readingStore.createLog(req);
        if (finishingTitle.length > 0) {
          this.appStore.showToast(`🎉 读完了《${finishingTitle}》！已放上书墙`);
        } else {
          const streak = readingStreakOf(this.readingStore.logs, readingTodayYmd()).days;
          this.appStore.showToast(`已记录 ${mins} 分钟，连续阅读 ${streak} 天`);
        }
      }
      this.onClose();
    } catch (error) {
      this.errorText = (error as Error).message || '保存失败';
    } finally {
      this.saving = false;
    }
  }

  private confirmDelete(): void {
    const log = this.editingLog;
    if (log === null) {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '删除阅读记录',
      message: '确定删除这条阅读记录？',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.semantic_danger'),
        action: () => {
          this.readingStore.deleteLog(log.id)
            .then(() => {
              this.appStore.showToast('已删除记录');
              this.onClose();
            })
            .catch((err: Error) => {
              this.appStore.showToast(err.message || '删除失败');
            });
        }
      }
    });
  }

  build() {
    Column({ space: 12 }) {
      Row() {
        Text(this.editingLog !== null
          ? '修改阅读记录'
          : `记录阅读 · ${this.readingStore.reader !== null ? this.readingStore.getReaderLabel(this.readingStore.reader) : ''}`)
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .constraintSize({ minHeight: 40 })
      .padding({ left: 16, right: 64, top: 16 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 14 }) {
          // 选书
          Column({ space: 8 }) {
            Text('读的书')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            Scroll() {
              Row({ space: 8 }) {
                Text('自由阅读')
                  .fontSize(12)
                  .fontWeight(this.bookId === '' ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor(this.bookId === '' ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                  .backgroundColor(this.bookId === '' ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                  .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                  .borderRadius(999)
                  .onClick(() => {
                    this.bookId = '';
                    this.finishBook = false;
                  })

                ForEach(this.getBookChoices(), (book: ReadingBook) => {
                  Text(book.status === 'finished' ? `${book.title}（读完）` : book.title)
                    .fontSize(12)
                    .fontWeight(this.bookId === book.id ? FontWeight.Medium : FontWeight.Regular)
                    .fontColor(this.bookId === book.id ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                    .backgroundColor(this.bookId === book.id ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                    .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                    .borderRadius(999)
                    .maxLines(1)
                    .onClick(() => {
                      this.bookId = book.id;
                      if (book.status === 'finished') {
                        this.finishBook = false;
                      }
                    })
                }, (book: ReadingBook) => `log-book-${book.id}-${this.bookId === book.id}`)
              }
            }
            .width('100%')
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
          }
          .width('100%')

          // 阅读时长
          Column({ space: 8 }) {
            Text('阅读时长（分钟）')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            Row({ space: 6 }) {
              ForEach(READING_QUICK_MINUTES, (val: number) => {
                Text(`${val}`)
                  .fontSize(13)
                  .fontWeight(this.minutesText === `${val}` ? FontWeight.Bold : FontWeight.Regular)
                  .fontColor(this.minutesText === `${val}` ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                  .backgroundColor(this.minutesText === `${val}` ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                  .layoutWeight(1)
                  .height(34)
                  .textAlign(TextAlign.Center)
                  .borderRadius(10)
                  .onClick(() => {
                    this.minutesText = `${val}`;
                  })
              }, (val: number) => `qm-${val}-${this.minutesText === `${val}`}`)
            }
            .width('100%')

            TextInput({ text: this.minutesText, placeholder: '自定义分钟数（1–600）' })
              .width('100%')
              .height(40)
              .fontSize(14)
              .type(InputType.Number)
              .maxLength(3)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(10)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .padding({ left: 12, right: 12 })
              .onChange((val: string) => {
                this.minutesText = val;
              })
          }
          .width('100%')

          // 日期与页码
          Row({ space: 10 }) {
            Column({ space: 6 }) {
              Text('日期')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
              Row() {
                Text(this.readOn)
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                Blank()
                Text('选择')
                  .fontSize(12)
                  .fontColor($r('app.color.brand_text'))
              }
              .width('100%')
              .height(40)
              .padding({ left: 12, right: 12 })
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(10)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onClick(() => {
                this.openDatePicker();
              })
            }
            .layoutWeight(1)

            Column({ space: 6 }) {
              Text(this.getSelectedBook()?.totalPages
                ? `读到第几页（共${this.getSelectedBook()!.totalPages}页）`
                : '读到第几页')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
                .maxLines(1)
              TextInput({ text: this.pageToText, placeholder: '可不填' })
                .width('100%')
                .height(40)
                .fontSize(14)
                .type(InputType.Number)
                .maxLength(6)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .padding({ left: 12, right: 12 })
                .onChange((val: string) => {
                  this.pageToText = val;
                })
            }
            .layoutWeight(1)
          }
          .width('100%')

          // 感想
          Column({ space: 6 }) {
            Text('感想（可不填）')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            TextArea({ text: this.note, placeholder: '一句话：最喜欢的情节、学到的词…' })
              .width('100%')
              .height(76)
              .fontSize(13)
              .maxLength(500)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(10)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .padding(10)
              .onChange((val: string) => {
                this.note = val;
              })
          }
          .width('100%')

          // 开关项
          Column({ space: 8 }) {
            Row() {
              Text('亲子共读')
                .fontSize(14)
                .fontColor($r('app.color.text_title'))
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.together })
                .selectedColor($r('app.color.brand_primary'))
                .onChange((isOn: boolean) => {
                  this.together = isOn;
                })
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .borderRadius(12)
            .backgroundColor($r('app.color.bg_muted'))

            if (this.editingLog === null && this.getSelectedBook() !== null && this.getSelectedBook()!.status !== 'finished') {
              Row() {
                Text('读完了这本书（放上书墙）')
                  .fontSize(14)
                  .fontColor($r('app.color.text_title'))
                Blank()
                Toggle({ type: ToggleType.Switch, isOn: this.finishBook })
                  .selectedColor($r('app.color.semantic_success'))
                  .onChange((isOn: boolean) => {
                    this.finishBook = isOn;
                  })
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .borderRadius(12)
              .backgroundColor($r('app.color.semantic_success_soft'))
            }
          }
          .width('100%')

          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(12)
              .fontColor($r('app.color.semantic_danger_text'))
              .width('100%')
          }

          Button(this.saving ? '保存中…' : (this.editingLog !== null ? '保存修改' : '完成打卡'))
            .type(ButtonType.Capsule)
            .width('100%')
            .height(44)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .enabled(!this.saving)
            .onClick(() => {
              this.submit().catch(() => {});
            })

          if (this.editingLog !== null && this.readingStore.canEditLog(this.editingLog)) {
            Button('删除这条记录')
              .type(ButtonType.Capsule)
              .width('100%')
              .height(40)
              .fontSize(14)
              .fontColor($r('app.color.semantic_danger_text'))
              .backgroundColor($r('app.color.semantic_danger_soft'))
              .border({ width: 1, color: $r('app.color.semantic_danger_border') })
              .onClick(() => {
                this.confirmDelete();
              })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 28 })
      }
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }
}

@ComponentV2
export struct ReadingDailyReminderSheet {
  @Param plan: ReadingPlan | null = null;
  @Param sessionKey: number = 0;
  @Event onClose: () => void = () => {};

  @Local readingStore: ReadingStore = ReadingStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local timeText: string = '20:00';
  @Local workdayOnly: boolean = false;
  @Local description: string = '';
  @Local saving: boolean = false;
  @Local errorText: string = '';

  aboutToAppear(): void {
    this.initForm();
  }

  @Monitor('sessionKey')
  onSessionChanged(): void {
    this.initForm();
  }

  private initForm(): void {
    this.errorText = '';
    this.saving = false;
    this.timeText = '20:00';
    this.workdayOnly = false;
    const p = this.plan;
    if (p !== null) {
      const reader = this.readingStore.reader;
      const who = reader !== null ? this.readingStore.getReaderLabel(reader) : '';
      const minutes = p.dailyMinutes !== null ? `读书 ${p.dailyMinutes} 分钟` : '读书';
      this.description = `${who === '我' ? '' : who}${minutes}（${p.title}）`;
    } else {
      this.description = '每日读书';
    }
  }

  private openTimePicker(): void {
    const parts = this.timeText.split(':');
    const selected = now();
    selected.setHours(Number(parts[0] ?? '20') || 20, Number(parts[1] ?? '0') || 0, 0, 0);
    const options: TimePickerDialogOptions = {
      selected: selected,
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        const hh = `${value.hour}`.padStart(2, '0');
        const mm = `${value.minute}`.padStart(2, '0');
        this.timeText = `${hh}:${mm}`;
      }
    };
    this.getUIContext().showTimePickerDialog(options);
  }

  private async submit(): Promise<void> {
    const text = this.description.trim();
    if (text.length === 0) {
      this.errorText = '请填写提醒内容';
      return;
    }
    this.saving = true;
    this.errorText = '';
    try {
      const today = readingTodayYmd();
      const endsOn = this.plan !== null && this.plan.endDate >= today ? this.plan.endDate : null;
      const req: ReadingDailyReminderRequest = {
        description: text,
        time: this.timeText,
        workdayOnly: this.workdayOnly,
        endsOn: endsOn
      };
      await this.readingStore.createDailyReminder(req);
      this.appStore.showToast(`已创建每日 ${this.timeText} 的阅读提醒`);
      this.onClose();
    } catch (error) {
      this.errorText = (error as Error).message || '创建提醒失败';
    } finally {
      this.saving = false;
    }
  }

  build() {
    Column({ space: 14 }) {
      Row() {
        Text('设置每日阅读提醒')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
      }
      .width('100%')
      .constraintSize({ minHeight: 40 })
      .padding({ left: 16, right: 64, top: 16 })
      .alignItems(VerticalAlign.Center)

      Column({ space: 14 }) {
        Text(`在你自己的循环提醒里新建一条，到时间弹出提醒；计划结束（${this.plan !== null ? readingShortDate(this.plan.endDate) : ''}）后自动停止。之后可在“循环提醒”中修改或删除。`)
          .fontSize(12)
          .lineHeight(18)
          .fontColor($r('app.color.text_muted'))
          .width('100%')

        Row() {
          Text('提醒时间')
            .fontSize(14)
            .fontColor($r('app.color.text_title'))
          Blank()
          Text(this.timeText)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 14, right: 14, top: 6, bottom: 6 })
            .borderRadius(10)
            .backgroundColor($r('app.color.brand_soft'))
            .onClick(() => {
              this.openTimePicker();
            })
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 10, bottom: 10 })
        .borderRadius(12)
        .backgroundColor($r('app.color.bg_muted'))

        Row() {
          Text('仅法定工作日')
            .fontSize(14)
            .fontColor($r('app.color.text_title'))
          Blank()
          Toggle({ type: ToggleType.Switch, isOn: this.workdayOnly })
            .selectedColor($r('app.color.brand_primary'))
            .onChange((isOn: boolean) => {
              this.workdayOnly = isOn;
            })
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .borderRadius(12)
        .backgroundColor($r('app.color.bg_muted'))

        Column({ space: 6 }) {
          Text('提醒内容')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .width('100%')
          TextInput({ text: this.description, placeholder: '提醒内容' })
            .width('100%')
            .height(42)
            .fontSize(14)
            .maxLength(80)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.bg_input'))
            .borderRadius(10)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .padding({ left: 12, right: 12 })
            .onChange((val: string) => {
              this.description = val;
            })
        }
        .width('100%')

        if (this.errorText.length > 0) {
          Text(this.errorText)
            .fontSize(12)
            .fontColor($r('app.color.semantic_danger_text'))
            .width('100%')
        }

        Button(this.saving ? '创建中…' : '创建提醒')
          .type(ButtonType.Capsule)
          .width('100%')
          .height(44)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .enabled(!this.saving)
          .onClick(() => {
            this.submit().catch(() => {});
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 28 })
    }
    .width('100%')
  }
}
