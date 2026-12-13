import { common } from '@kit.AbilityKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import {
  READING_CATEGORY_KEYS,
  READING_CATEGORY_LABELS,
  READING_PERIOD_KEYS,
  READING_PERIOD_LABELS,
  READING_PLAN_TEMPLATES,
  READING_STATUS_KEYS,
  READING_STATUS_LABELS,
  readingAddDays,
  readingDefaultPlanTitle,
  readingDefaultRange,
  readingDiffDays,
  readingNextRange,
  readingTodayYmd,
  validateReadingPlanRange
} from '../../../../common/readingLogic';
import { formatDate, generateUuidV4, now, parseBusinessDateTime } from '../../../../common/time';
import { ReadingBookCover } from '../../../../components/ReadingComponents';
import {
  BookCategory,
  BookCreateRequest,
  BookPatch,
  PlanCreateRequest,
  PlanPatch,
  PlanPeriod,
  ReadingBook,
  ReadingCover,
  ReadingPlan,
  ReadingPlanBook,
  ReadingPlanTemplate
} from '../../../../models/readingModels';
import { AppStore } from '../../../../stores/AppStore';
import { ReadingStore } from '../../../../stores/ReadingStore';

const STAR_VALUES: number[] = [1, 2, 3, 4, 5];
const WEEKLY_DAY_OPTIONS: number[] = [0, 1, 2, 3, 4, 5, 6, 7];

@ComponentV2
export struct ReadingBookEditorSheet {
  @Param editingBook: ReadingBook | null = null;
  @Param defaultStatus: string = 'want';
  @Param sessionKey: number = 0;
  @Event onClose: () => void = () => {};

  @Local readingStore: ReadingStore = ReadingStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local title: string = '';
  @Local author: string = '';
  @Local totalPagesText: string = '';
  @Local category: BookCategory = 'children';
  @Local status: 'want' | 'reading' | 'finished' | 'abandoned' = 'want';
  @Local startedOn: string = '';
  @Local finishedOn: string = '';
  @Local rating: number | null = null;
  @Local review: string = '';
  @Local cover: ReadingCover | null = null;
  @Local uploading: boolean = false;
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
    this.uploading = false;
    this.saving = false;
    const book = this.editingBook;
    if (book !== null) {
      this.title = book.title;
      this.author = book.author;
      this.totalPagesText = book.totalPages !== null ? `${book.totalPages}` : '';
      this.category = book.category;
      this.status = book.status;
      this.startedOn = book.startedOn ?? '';
      this.finishedOn = book.finishedOn ?? '';
      this.rating = book.rating;
      this.review = book.review;
      this.cover = book.cover !== null ? { sha256: book.cover.sha256, thumb: book.cover.thumb } : null;
    } else {
      this.title = '';
      this.author = '';
      this.totalPagesText = '';
      this.category = 'children';
      if (this.defaultStatus === 'reading' || this.defaultStatus === 'finished' || this.defaultStatus === 'abandoned') {
        this.status = this.defaultStatus;
      } else {
        this.status = 'want';
      }
      this.startedOn = '';
      this.finishedOn = '';
      this.rating = null;
      this.review = '';
      this.cover = null;
    }
  }

  private async pickCoverFromGallery(): Promise<void> {
    if (this.uploading) {
      return;
    }
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const picker = new photoAccessHelper.PhotoViewPicker();
      const result = await picker.select(options);
      if (result.photoUris.length > 0) {
        await this.uploadCover(result.photoUris[0]);
      }
    } catch (error) {
      this.errorText = (error as Error).message || '选择封面失败';
    }
  }

  private async takeCoverPhoto(): Promise<void> {
    if (this.uploading) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      const abilityContext = hostContext as common.UIAbilityContext;
      const profile: cameraPicker.PickerProfile = {
        cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK
      };
      const result = await cameraPicker.pick(abilityContext, [cameraPicker.PickerMediaType.PHOTO], profile);
      if (result.resultCode === 0 && result.resultUri.length > 0) {
        await this.uploadCover(result.resultUri);
      }
    } catch (error) {
      this.errorText = (error as Error).message || '拍照失败';
    }
  }

  private async uploadCover(uri: string): Promise<void> {
    this.uploading = true;
    this.errorText = '';
    try {
      this.cover = await this.readingStore.uploadCoverFromUri(uri);
    } catch (error) {
      this.errorText = (error as Error).message || '封面上传失败';
    } finally {
      this.uploading = false;
    }
  }

  private pickDate(currentVal: string, onAccept: (ymd: string) => void): void {
    const parsed = currentVal.length > 0 ? (parseBusinessDateTime(`${currentVal}T00:00:00`) ?? now()) : now();
    const options: DatePickerDialogOptions = {
      start: new Date(2000, 0, 1),
      end: new Date(2099, 11, 31),
      selected: parsed,
      showTime: false,
      onDateAccept: (value: Date) => {
        onAccept(formatDate(value));
      }
    };
    this.getUIContext().showDatePickerDialog(options);
  }

  private submit(): void {
    const name = this.title.trim();
    if (name.length === 0) {
      this.errorText = '请填写书名';
      return;
    }
    let totalPages: number | null = null;
    if (this.totalPagesText.trim().length > 0) {
      const pages = Number(this.totalPagesText.trim());
      if (!Number.isInteger(pages) || pages < 1 || pages > 100000) {
        this.errorText = '总页数须为 1–100000 的整数';
        return;
      }
      totalPages = pages;
    }
    const authorTrim = this.author.trim();
    if (this.editingBook === null) {
      const duplicate = this.readingStore.books.some((item: ReadingBook): boolean =>
        item.title === name && item.author === authorTrim);
      if (duplicate) {
        this.getUIContext().showAlertDialog({
          title: '书架上已有这本书',
          message: `书架上已经有《${name}》了，仍要再添加一本？`,
          primaryButton: { value: '取消', action: () => {} },
          secondaryButton: {
            value: '继续添加',
            action: () => {
              this.doSave(name, authorTrim, totalPages).catch(() => {});
            }
          }
        });
        return;
      }
    }
    this.doSave(name, authorTrim, totalPages).catch(() => {});
  }

  private async doSave(name: string, authorTrim: string, totalPages: number | null): Promise<void> {
    this.saving = true;
    this.errorText = '';
    try {
      const startedVal = this.status === 'want' ? null : (this.startedOn.length > 0 ? this.startedOn : null);
      const finishedVal = this.status === 'finished' ? (this.finishedOn.length > 0 ? this.finishedOn : null) : null;
      if (this.editingBook !== null) {
        const patch: BookPatch = {
          title: name,
          author: authorTrim,
          totalPages: totalPages,
          category: this.category,
          status: this.status,
          startedOn: startedVal,
          finishedOn: finishedVal,
          rating: this.rating,
          review: this.review,
          cover: this.cover
        };
        await this.readingStore.updateBook(this.editingBook.id, patch);
        this.appStore.showToast('已保存书籍信息');
      } else {
        const req: BookCreateRequest = {
          id: generateUuidV4(),
          title: name,
          author: authorTrim,
          totalPages: totalPages,
          category: this.category,
          status: this.status,
          startedOn: startedVal,
          finishedOn: finishedVal,
          rating: this.rating,
          review: this.review,
          cover: this.cover
        };
        await this.readingStore.createBook(req);
        this.appStore.showToast(`已把《${name}》加入书架`);
      }
      this.onClose();
    } catch (error) {
      this.errorText = (error as Error).message || '保存失败';
    } finally {
      this.saving = false;
    }
  }

  private confirmDelete(): void {
    const book = this.editingBook;
    if (book === null) {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '删除书',
      message: `从书架删除《${book.title}》？阅读记录会保留书名。`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.semantic_danger'),
        action: () => {
          this.readingStore.deleteBook(book.id)
            .then(() => {
              this.appStore.showToast('已从书架删除');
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
        Text(this.editingBook !== null ? '编辑书' : '加入书架')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .layoutWeight(1)
      }
      .width('100%')
      .constraintSize({ minHeight: 40 })
      .padding({ left: 16, right: 64, top: 16 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 14 }) {
          // 封面 + 基础信息
          Row({ space: 14 }) {
            Column({ space: 6 }) {
              ReadingBookCover({
                readerId: this.readingStore.currentReaderId,
                title: this.title.trim().length > 0 ? this.title.trim() : '新书',
                coverSha: this.cover?.thumb ?? '',
                coverWidth: 82,
                coverHeight: 112,
                cornerRadius: 10
              })
              Row({ space: 6 }) {
                Text(this.uploading ? '上传中' : '相册')
                  .fontSize(11)
                  .fontColor($r('app.color.brand_text'))
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(8)
                  .backgroundColor($r('app.color.brand_soft'))
                  .onClick(() => {
                    this.pickCoverFromGallery().catch(() => {});
                  })
                Text('拍照')
                  .fontSize(11)
                  .fontColor($r('app.color.text_primary'))
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(8)
                  .backgroundColor($r('app.color.bg_muted'))
                  .onClick(() => {
                    this.takeCoverPhoto().catch(() => {});
                  })
              }
              if (this.cover !== null) {
                Text('移除封面')
                  .fontSize(11)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .onClick(() => {
                    this.cover = null;
                  })
              }
            }
            .alignItems(HorizontalAlign.Center)

            Column({ space: 10 }) {
              Column({ space: 4 }) {
                Text('书名 *')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')
                TextInput({ text: this.title, placeholder: '如：小王子' })
                  .width('100%')
                  .height(38)
                  .fontSize(14)
                  .maxLength(60)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .padding({ left: 10, right: 10 })
                  .onChange((val: string) => {
                    this.title = val;
                  })
              }
              .width('100%')

              Column({ space: 4 }) {
                Text('作者')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')
                TextInput({ text: this.author, placeholder: '可不填' })
                  .width('100%')
                  .height(38)
                  .fontSize(13)
                  .maxLength(40)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .padding({ left: 10, right: 10 })
                  .onChange((val: string) => {
                    this.author = val;
                  })
              }
              .width('100%')

              Column({ space: 4 }) {
                Text('总页数')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')
                TextInput({ text: this.totalPagesText, placeholder: '可不填' })
                  .width('100%')
                  .height(38)
                  .fontSize(13)
                  .type(InputType.Number)
                  .maxLength(6)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .padding({ left: 10, right: 10 })
                  .onChange((val: string) => {
                    this.totalPagesText = val;
                  })
              }
              .width('100%')
            }
            .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)

          // 分类
          Column({ space: 8 }) {
            Text('分类')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(READING_CATEGORY_KEYS, (key: BookCategory) => {
                Text(READING_CATEGORY_LABELS[key] ?? key)
                  .fontSize(12)
                  .fontWeight(this.category === key ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor(this.category === key ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                  .backgroundColor(this.category === key ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                  .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                  .borderRadius(999)
                  .margin({ right: 6, bottom: 6 })
                  .onClick(() => {
                    this.category = key;
                  })
              }, (key: BookCategory) => `cat-${key}-${this.category === key}`)
            }
            .width('100%')
          }
          .width('100%')

          // 状态
          Column({ space: 8 }) {
            Text('状态')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            Row({ space: 6 }) {
              ForEach(READING_STATUS_KEYS, (key: 'want' | 'reading' | 'finished' | 'abandoned') => {
                Text(READING_STATUS_LABELS[key] ?? key)
                  .fontSize(13)
                  .fontWeight(this.status === key ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor(this.status === key ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                  .backgroundColor(this.status === key ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                  .layoutWeight(1)
                  .height(34)
                  .textAlign(TextAlign.Center)
                  .borderRadius(10)
                  .onClick(() => {
                    this.status = key;
                  })
              }, (key: string) => `st-${key}-${this.status === key}`)
            }
            .width('100%')
          }
          .width('100%')

          // 日期
          if (this.status !== 'want') {
            Row({ space: 10 }) {
              Column({ space: 6 }) {
                Text('开始日期')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')
                Row() {
                  Text(this.startedOn.length > 0 ? this.startedOn : '自动/不填')
                    .fontSize(13)
                    .fontColor(this.startedOn.length > 0 ? $r('app.color.text_primary') : $r('app.color.text_faint'))
                  Blank()
                  if (this.startedOn.length > 0) {
                    Text('清除')
                      .fontSize(11)
                      .fontColor($r('app.color.text_muted'))
                      .onClick(() => {
                        this.startedOn = '';
                      })
                  }
                }
                .width('100%')
                .height(38)
                .padding({ left: 10, right: 10 })
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onClick(() => {
                  this.pickDate(this.startedOn, (ymd: string) => {
                    this.startedOn = ymd;
                  });
                })
              }
              .layoutWeight(1)

              if (this.status === 'finished') {
                Column({ space: 6 }) {
                  Text('读完日期')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                    .width('100%')
                  Row() {
                    Text(this.finishedOn.length > 0 ? this.finishedOn : '自动/今天')
                      .fontSize(13)
                      .fontColor(this.finishedOn.length > 0 ? $r('app.color.text_primary') : $r('app.color.text_faint'))
                    Blank()
                    if (this.finishedOn.length > 0) {
                      Text('清除')
                        .fontSize(11)
                        .fontColor($r('app.color.text_muted'))
                        .onClick(() => {
                          this.finishedOn = '';
                        })
                    }
                  }
                  .width('100%')
                  .height(38)
                  .padding({ left: 10, right: 10 })
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onClick(() => {
                    this.pickDate(this.finishedOn, (ymd: string) => {
                      this.finishedOn = ymd;
                    });
                  })
                }
                .layoutWeight(1)
              }
            }
            .width('100%')
          }

          // 评分
          if (this.status === 'finished' || this.status === 'reading') {
            Column({ space: 6 }) {
              Text('评分（再点一次可取消）')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
              Row({ space: 10 }) {
                ForEach(STAR_VALUES, (n: number) => {
                  Text((this.rating ?? 0) >= n ? '★' : '☆')
                    .fontSize(26)
                    .fontColor((this.rating ?? 0) >= n
                      ? $r('app.color.semantic_warning')
                      : $r('app.color.text_faint'))
                    .onClick(() => {
                      this.rating = this.rating === n ? null : n;
                    })
                }, (n: number) => `star-${n}-${(this.rating ?? 0) >= n}`)
              }
              .width('100%')
            }
            .width('100%')
          }

          // 短评
          Column({ space: 6 }) {
            Text('短评（可不填）')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            TextArea({ text: this.review, placeholder: '记录读后感或推荐语…' })
              .width('100%')
              .height(74)
              .fontSize(13)
              .maxLength(500)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(10)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .padding(10)
              .onChange((val: string) => {
                this.review = val;
              })
          }
          .width('100%')

          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(12)
              .fontColor($r('app.color.semantic_danger_text'))
              .width('100%')
          }

          Button(this.saving ? '保存中…' : '保存')
            .type(ButtonType.Capsule)
            .width('100%')
            .height(44)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .enabled(!this.saving && !this.uploading)
            .onClick(() => {
              this.submit();
            })

          if (this.editingBook !== null) {
            Button('从书架删除')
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

interface PickedPlanBook {
  bookId: string;
  due: string;
}

interface PendingBookTitle {
  id: string;
  title: string;
}

@ComponentV2
export struct ReadingPlanEditorSheet {
  @Param sourcePlan: ReadingPlan | null = null;
  @Param isNextPeriod: boolean = false;
  @Param sessionKey: number = 0;
  @Event onClose: () => void = () => {};

  @Local readingStore: ReadingStore = ReadingStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local templateKey: string = 'daily';
  @Local period: PlanPeriod = 'month';
  @Local startDate: string = '';
  @Local endDate: string = '';
  @Local title: string = '';
  @Local titleTouched: boolean = false;
  @Local dailyMinutesText: string = '';
  @Local weeklyDays: number | null = null;
  @Local picked: PickedPlanBook[] = [];
  @Local note: string = '';
  @Local quickBookTitle: string = '';
  @Local addingQuickBook: boolean = false;
  @Local pendingBooks: PendingBookTitle[] = [];
  @Local showBookPicker: boolean = false;
  @Local saving: boolean = false;
  @Local errorText: string = '';

  aboutToAppear(): void {
    this.initForm();
  }

  @Monitor('sessionKey')
  onSessionChanged(): void {
    this.initForm();
  }

  private isEditing(): boolean {
    return this.sourcePlan !== null && !this.isNextPeriod;
  }

  private getHeading(): string {
    const reader = this.readingStore.reader;
    const who = reader !== null ? this.readingStore.getReaderLabel(reader) : '';
    if (this.isEditing()) {
      return '编辑计划';
    }
    return this.isNextPeriod ? `开始下一期 · ${who}` : `新建读书计划 · ${who}`;
  }

  private initForm(): void {
    this.errorText = '';
    this.quickBookTitle = '';
    this.pendingBooks = [];
    this.showBookPicker = false;
    this.saving = false;
    const src = this.sourcePlan;
    if (src !== null && !this.isNextPeriod) {
      this.period = src.period;
      this.startDate = src.startDate;
      this.endDate = src.endDate;
      this.title = src.title;
      this.titleTouched = true;
      this.dailyMinutesText = src.dailyMinutes !== null ? `${src.dailyMinutes}` : '';
      this.weeklyDays = src.weeklyDays;
      this.picked = src.books.map<PickedPlanBook>((item: ReadingPlanBook): PickedPlanBook => {
        return { bookId: item.bookId, due: item.due ?? '' };
      });
      this.note = src.note;
    } else if (src !== null) {
      const range = readingNextRange(src.period, src.startDate, src.endDate);
      const shift = readingDiffDays(src.startDate, range.start);
      this.period = src.period;
      this.startDate = range.start;
      this.endDate = range.end;
      this.titleTouched = false;
      this.autoTitle();
      if (src.period === 'custom') {
        this.title = src.title;
        this.titleTouched = true;
      }
      this.dailyMinutesText = src.dailyMinutes !== null ? `${src.dailyMinutes}` : '';
      this.weeklyDays = src.weeklyDays;
      const nextPicked: PickedPlanBook[] = [];
      for (const item of src.books) {
        const book = this.readingStore.getBookById(item.bookId);
        if (book !== null && book.status !== 'finished' && book.status !== 'abandoned') {
          nextPicked.push({
            bookId: item.bookId,
            due: item.due !== null && item.due !== undefined && item.due.length > 0
              ? readingAddDays(item.due, shift)
              : ''
          });
        }
      }
      this.picked = nextPicked;
      this.note = src.note;
    } else {
      this.picked = [];
      this.note = '';
      this.applyTemplate('daily');
    }
  }

  private autoTitle(): void {
    if (!this.titleTouched && this.startDate.length > 0 && this.endDate.length > 0) {
      this.title = readingDefaultPlanTitle(this.period, this.startDate, this.endDate);
    }
  }

  private applyTemplate(key: string): void {
    const item = READING_PLAN_TEMPLATES.find((t: ReadingPlanTemplate): boolean => t.key === key);
    if (item === undefined) {
      return;
    }
    this.templateKey = key;
    this.titleTouched = false;
    this.dailyMinutesText = item.dailyMinutes !== null ? `${item.dailyMinutes}` : '';
    this.weeklyDays = item.weeklyDays;
    this.period = item.period;
    const today = readingTodayYmd();
    if (item.period === 'custom') {
      this.startDate = today;
      this.endDate = readingAddDays(today, (item.days ?? 30) - 1);
    } else {
      const range = readingDefaultRange(item.period, today);
      this.startDate = range.start;
      this.endDate = range.end;
    }
    this.autoTitle();
    if (item.title !== undefined && item.title.length > 0) {
      this.title = item.title;
    }
  }

  private setPeriod(val: PlanPeriod): void {
    this.period = val;
    const base = this.startDate.length > 0 ? this.startDate : readingTodayYmd();
    if (val === 'custom') {
      if (this.endDate.length === 0 || this.endDate < base) {
        this.endDate = readingAddDays(base, 29);
      }
    } else {
      const range = readingDefaultRange(val, base);
      this.startDate = range.start;
      this.endDate = range.end;
    }
    this.autoTitle();
  }

  private pickDate(currentVal: string, onAccept: (ymd: string) => void): void {
    const parsed = currentVal.length > 0 ? (parseBusinessDateTime(`${currentVal}T00:00:00`) ?? now()) : now();
    const options: DatePickerDialogOptions = {
      start: new Date(2020, 0, 1),
      end: new Date(2099, 11, 31),
      selected: parsed,
      showTime: false,
      onDateAccept: (value: Date) => {
        onAccept(formatDate(value));
      }
    };
    this.getUIContext().showDatePickerDialog(options);
  }

  private getBookTitle(bookId: string): string {
    const found = this.readingStore.getBookById(bookId);
    if (found !== null) {
      return found.title;
    }
    const pending = this.pendingBooks.find((item: PendingBookTitle): boolean => item.id === bookId);
    return pending !== undefined ? pending.title : '（已删除）';
  }

  private getAvailableBooks(): ReadingBook[] {
    return this.readingStore.books.filter((book: ReadingBook): boolean =>
      book.status !== 'abandoned' && !this.picked.some((item: PickedPlanBook): boolean => item.bookId === book.id));
  }

  private movePicked(index: number, delta: number): void {
    const target = index + delta;
    if (target < 0 || target >= this.picked.length) {
      return;
    }
    const next = this.picked.slice();
    const item = next.splice(index, 1)[0];
    next.splice(target, 0, item);
    this.picked = next;
  }

  private removePicked(index: number): void {
    const next = this.picked.slice();
    next.splice(index, 1);
    this.picked = next;
  }

  private updatePickedDue(index: number, due: string): void {
    const next = this.picked.slice();
    next[index] = { bookId: next[index].bookId, due: due };
    this.picked = next;
  }

  private async addQuickBook(): Promise<void> {
    const name = this.quickBookTitle.trim();
    if (name.length === 0 || this.addingQuickBook) {
      return;
    }
    this.addingQuickBook = true;
    this.errorText = '';
    try {
      const id = generateUuidV4();
      const req: BookCreateRequest = { id: id, title: name, status: 'want', category: 'children' };
      await this.readingStore.createBook(req);
      this.pendingBooks = this.pendingBooks.concat({ id: id, title: name });
      this.picked = this.picked.concat({ bookId: id, due: '' });
      this.quickBookTitle = '';
    } catch (error) {
      this.errorText = (error as Error).message || '添加书失败';
    } finally {
      this.addingQuickBook = false;
    }
  }

  private async submit(): Promise<void> {
    const name = this.title.trim();
    if (name.length === 0) {
      this.errorText = '请填写计划名称';
      return;
    }
    const rangeErr = validateReadingPlanRange(this.startDate, this.endDate);
    if (rangeErr !== null) {
      this.errorText = rangeErr;
      return;
    }
    let daily: number | null = null;
    if (this.dailyMinutesText.trim().length > 0) {
      const val = Number(this.dailyMinutesText.trim());
      if (!Number.isInteger(val) || val < 1 || val > 600) {
        this.errorText = '每天时长须在 1–600 分钟之间';
        return;
      }
      daily = val;
    }
    const books: ReadingPlanBook[] = this.picked.map<ReadingPlanBook>((item: PickedPlanBook): ReadingPlanBook => {
      return { bookId: item.bookId, due: item.due.length > 0 ? item.due : null };
    });

    this.saving = true;
    this.errorText = '';
    try {
      if (this.isEditing() && this.sourcePlan !== null) {
        const patch: PlanPatch = {
          title: name,
          period: this.period,
          startDate: this.startDate,
          endDate: this.endDate,
          dailyMinutes: daily,
          weeklyDays: this.weeklyDays,
          books: books,
          note: this.note
        };
        await this.readingStore.updatePlan(this.sourcePlan.id, patch);
        this.appStore.showToast('已保存计划');
      } else {
        const req: PlanCreateRequest = {
          id: generateUuidV4(),
          title: name,
          period: this.period,
          startDate: this.startDate,
          endDate: this.endDate,
          dailyMinutes: daily,
          weeklyDays: this.weeklyDays,
          books: books,
          note: this.note
        };
        await this.readingStore.createPlan(req);
        this.appStore.showToast(`已创建「${name}」`);
      }
      this.onClose();
    } catch (error) {
      this.errorText = (error as Error).message || '保存失败';
    } finally {
      this.saving = false;
    }
  }

  private confirmDelete(): void {
    const plan = this.sourcePlan;
    if (plan === null || !this.isEditing()) {
      return;
    }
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
        Text(this.getHeading())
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
          // 模板选择（仅新建时）
          if (this.sourcePlan === null) {
            Column({ space: 8 }) {
              Text('从模板开始')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(READING_PLAN_TEMPLATES, (item: ReadingPlanTemplate) => {
                    Column({ space: 3 }) {
                      Text(item.label)
                        .fontSize(13)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(this.templateKey === item.key
                          ? $r('app.color.brand_text')
                          : $r('app.color.text_title'))
                      Text(item.hint)
                        .fontSize(11)
                        .fontColor($r('app.color.text_muted'))
                        .maxLines(2)
                    }
                    .width(142)
                    .padding(10)
                    .borderRadius(12)
                    .backgroundColor(this.templateKey === item.key
                      ? $r('app.color.brand_soft')
                      : $r('app.color.bg_muted'))
                    .border({
                      width: 1,
                      color: this.templateKey === item.key
                        ? $r('app.color.brand_border')
                        : Color.Transparent
                    })
                    .alignItems(HorizontalAlign.Start)
                    .onClick(() => {
                      this.applyTemplate(item.key);
                    })
                  }, (item: ReadingPlanTemplate) => `tpl-${item.key}-${this.templateKey === item.key}`)
                }
              }
              .width('100%')
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
            }
            .width('100%')
          }

          // 周期与日期
          Column({ space: 8 }) {
            Text('计划周期')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            Row({ space: 6 }) {
              ForEach(READING_PERIOD_KEYS, (key: PlanPeriod) => {
                Text(READING_PERIOD_LABELS[key] ?? key)
                  .fontSize(13)
                  .fontWeight(this.period === key ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor(this.period === key ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                  .backgroundColor(this.period === key ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                  .layoutWeight(1)
                  .height(34)
                  .textAlign(TextAlign.Center)
                  .borderRadius(10)
                  .onClick(() => {
                    this.setPeriod(key);
                  })
              }, (key: PlanPeriod) => `period-${key}-${this.period === key}`)
            }
            .width('100%')

            Row({ space: 10 }) {
              Column({ space: 4 }) {
                Text('开始日期')
                  .fontSize(11)
                  .fontColor($r('app.color.text_faint'))
                  .width('100%')
                Text(this.startDate)
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .width('100%')
                  .height(38)
                  .padding({ left: 10, right: 10 })
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onClick(() => {
                    this.pickDate(this.startDate, (ymd: string) => {
                      if (this.period === 'custom') {
                        this.startDate = ymd;
                        if (this.endDate < ymd) {
                          this.endDate = readingAddDays(ymd, 29);
                        }
                      } else {
                        const range = readingDefaultRange(this.period, ymd);
                        this.startDate = range.start;
                        this.endDate = range.end;
                      }
                      this.autoTitle();
                    });
                  })
              }
              .layoutWeight(1)

              Column({ space: 4 }) {
                Text('结束日期')
                  .fontSize(11)
                  .fontColor($r('app.color.text_faint'))
                  .width('100%')
                Text(this.endDate)
                  .fontSize(13)
                  .fontColor(this.period === 'custom' ? $r('app.color.text_primary') : $r('app.color.text_muted'))
                  .width('100%')
                  .height(38)
                  .padding({ left: 10, right: 10 })
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .opacity(this.period === 'custom' ? 1 : 0.7)
                  .onClick(() => {
                    if (this.period === 'custom') {
                      this.pickDate(this.endDate, (ymd: string) => {
                        this.endDate = ymd;
                        this.autoTitle();
                      });
                    }
                  })
              }
              .layoutWeight(1)
            }
            .width('100%')
          }
          .width('100%')

          // 计划名称
          Column({ space: 6 }) {
            Text('计划名称 *')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            TextInput({ text: this.title, placeholder: '计划名称' })
              .width('100%')
              .height(40)
              .fontSize(14)
              .maxLength(40)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(10)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .padding({ left: 12, right: 12 })
              .onChange((val: string) => {
                if (val !== this.title) {
                  this.title = val;
                  this.titleTouched = true;
                }
              })
          }
          .width('100%')

          // 每日时长 & 每周天数
          Column({ space: 6 }) {
            Text('每天读多久（分钟，留空不设定）')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            TextInput({ text: this.dailyMinutesText, placeholder: '如：20' })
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
                this.dailyMinutesText = val;
              })
          }
          .width('100%')

          Column({ space: 6 }) {
            Text('每周至少读几天')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            Row({ space: 5 }) {
              ForEach(WEEKLY_DAY_OPTIONS, (n: number) => {
                Text(n === 0 ? '不限' : `${n}天`)
                  .fontSize(11)
                  .fontWeight((n === 0 ? this.weeklyDays === null : this.weeklyDays === n)
                    ? FontWeight.Bold
                    : FontWeight.Regular)
                  .fontColor((n === 0 ? this.weeklyDays === null : this.weeklyDays === n)
                    ? $r('app.color.text_on_brand')
                    : $r('app.color.text_primary'))
                  .backgroundColor((n === 0 ? this.weeklyDays === null : this.weeklyDays === n)
                    ? $r('app.color.brand_primary')
                    : $r('app.color.bg_muted'))
                  .layoutWeight(1)
                  .height(32)
                  .textAlign(TextAlign.Center)
                  .borderRadius(8)
                  .onClick(() => {
                    this.weeklyDays = n === 0 ? null : n;
                  })
              }, (n: number) => `wd-${n}-${this.weeklyDays ?? 0}`)
            }
            .width('100%')
          }
          .width('100%')

          // 书目管理
          Column({ space: 8 }) {
            Row() {
              Text(`书目（${this.picked.length} 本）`)
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
              Blank()
              if (this.getAvailableBooks().length > 0) {
                Text(this.showBookPicker ? '收起书架' : '+ 从书架选择')
                  .fontSize(12)
                  .fontColor($r('app.color.brand_text'))
                  .onClick(() => {
                    this.showBookPicker = !this.showBookPicker;
                  })
              }
            }
            .width('100%')

            if (this.showBookPicker && this.getAvailableBooks().length > 0) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.getAvailableBooks(), (book: ReadingBook) => {
                  Text(`+ ${book.title}`)
                    .fontSize(12)
                    .fontColor($r('app.color.brand_text'))
                    .backgroundColor($r('app.color.brand_soft'))
                    .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                    .borderRadius(999)
                    .margin({ right: 6, bottom: 6 })
                    .maxLines(1)
                    .onClick(() => {
                      this.picked = this.picked.concat({ bookId: book.id, due: '' });
                    })
                }, (book: ReadingBook) => `avail-${book.id}`)
              }
              .width('100%')
              .padding(8)
              .borderRadius(10)
              .backgroundColor($r('app.color.bg_muted'))
            }

            if (this.picked.length > 0) {
              Column({ space: 6 }) {
                ForEach(this.picked, (item: PickedPlanBook, idx: number) => {
                  Row({ space: 8 }) {
                    Text(`${idx + 1}.`)
                      .fontSize(12)
                      .fontColor($r('app.color.text_faint'))
                    Column({ space: 2 }) {
                      Text(this.getBookTitle(item.bookId))
                        .fontSize(13)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_title'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(item.due.length > 0 ? `目标：${item.due}（点改）` : '设目标完成日（可选）')
                        .fontSize(11)
                        .fontColor(item.due.length > 0 ? $r('app.color.brand_text') : $r('app.color.text_faint'))
                        .onClick(() => {
                          this.pickDate(item.due.length > 0 ? item.due : this.endDate, (ymd: string) => {
                            this.updatePickedDue(idx, ymd);
                          });
                        })
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    if (idx > 0) {
                      Text('↑')
                        .fontSize(14)
                        .fontColor($r('app.color.text_muted'))
                        .padding(4)
                        .onClick(() => {
                          this.movePicked(idx, -1);
                        })
                    }
                    Text('✕')
                      .fontSize(13)
                      .fontColor($r('app.color.semantic_danger_text'))
                      .padding(4)
                      .onClick(() => {
                        this.removePicked(idx);
                      })
                  }
                  .width('100%')
                  .padding(10)
                  .borderRadius(10)
                  .backgroundColor($r('app.color.bg_muted'))
                  .alignItems(VerticalAlign.Center)
                }, (item: PickedPlanBook, idx: number) => `pk-${idx}-${item.bookId}-${item.due}`)
              }
              .width('100%')
            }

            // 输入新书名快速建书并加入计划
            Row({ space: 8 }) {
              TextInput({ text: this.quickBookTitle, placeholder: '输入新书名，直接加入书架和计划' })
                .layoutWeight(1)
                .height(38)
                .fontSize(13)
                .maxLength(60)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .padding({ left: 10, right: 10 })
                .onChange((val: string) => {
                  this.quickBookTitle = val;
                })
              Button(this.addingQuickBook ? '添加中' : '添加')
                .type(ButtonType.Capsule)
                .height(36)
                .fontSize(12)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .padding({ left: 12, right: 12 })
                .enabled(this.quickBookTitle.trim().length > 0 && !this.addingQuickBook)
                .onClick(() => {
                  this.addQuickBook().catch(() => {});
                })
            }
            .width('100%')
          }
          .width('100%')

          // 备注
          Column({ space: 6 }) {
            Text('备注（可不填）')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            TextArea({ text: this.note, placeholder: '如：读完一本可以去书店挑一本新书' })
              .width('100%')
              .height(68)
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

          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(12)
              .fontColor($r('app.color.semantic_danger_text'))
              .width('100%')
          }

          Button(this.saving ? '保存中…' : (this.isEditing() ? '保存计划' : '创建计划'))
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

          if (this.isEditing()) {
            Button('删除计划')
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
