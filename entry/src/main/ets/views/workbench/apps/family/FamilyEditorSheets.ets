// 家庭日历弹窗合集（v3.2.27）：新建/编辑（含重复规则、单次拆改、备注冲突）、详情、家人管理、回收站与动态。

import {
  FAMILY_MAX_GUESTS_PER_SPACE,
  FAMILY_MAX_LOCATION_CHARS,
  FAMILY_MAX_NOTE_CHARS,
  FAMILY_MAX_PERSON_NAME_CHARS,
  FAMILY_MAX_REMINDERS,
  FAMILY_MAX_TITLE_CHARS,
  FAMILY_OCCURRENCE_ONCE,
  FAMILY_PERSON_COLORS
} from '../../../../common/constants';
import {
  FAMILY_FREQ_OPTIONS,
  FAMILY_WEEKDAY_NAMES,
  FamilyFreqOption,
  familyDefaultReminders,
  familyMomentText,
  familyPersonLabel,
  familyReminderLabel,
  familyReminderPresets,
  familyRuleText,
  familyWhenText,
  formatYmd,
  isFamilyPersonActive,
  normalizeFamilyReminders,
  parseHmMinutes,
  parseYmd,
  pickNextPersonColor,
  weekdayOfYmd
} from '../../../../common/familyRules';
import { FamilyQuickEntry } from '../../../../common/familyQuick';
import { generateUuidV4, now } from '../../../../common/time';
import {
  FamilyActivity,
  FamilyBoardData,
  FamilyDeleteScope,
  FamilyEntry,
  FamilyEntryCreateRequest,
  FamilyEntryKind,
  FamilyEntryPatchRequest,
  FamilyPerson,
  FamilyRule
} from '../../../../models/familyModels';
import { AppStore } from '../../../../stores/AppStore';
import { FamilyNoteConflictError, FamilyStore } from '../../../../stores/FamilyStore';
import { entryPeopleSummary, familyColorResource } from './FamilyHelper';

// ---------- 新建 / 编辑弹窗 ----------

@ComponentV2
export struct FamilyEntryEditorSheet {
  @Require @Param board: FamilyBoardData;
  @Param editingEntry: FamilyEntry | null = null;
  @Param occurrenceKey: string = FAMILY_OCCURRENCE_ONCE;
  @Param occurrenceDate: string = '';
  @Param quickDraft: FamilyQuickEntry | null = null;
  @Param defaultDate: string = '';
  @Event onSaved: () => void = () => {};
  @Event onClose: () => void = () => {};

  @Local familyStore: FamilyStore = FamilyStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local kind: FamilyEntryKind = 'todo';
  @Local title: string = '';
  @Local location: string = '';
  @Local note: string = '';
  @Local startDate: string = '';
  @Local startTime: string = '';
  @Local endDate: string = '';
  @Local endTime: string = '';
  @Local repeatFreq: string = '';
  @Local repeatInterval: number = 1;
  @Local repeatWeekdays: number[] = [];
  @Local repeatUntil: string = '';
  @Local selectedPeople: string[] = [];
  @Local reminders: number[] = [];
  @Local editScope: 'all' | 'one' = 'all';
  @Local submitting: boolean = false;
  @Local conflictEntry: FamilyEntry | null = null;
  @Local noteRev: number = 0;

  aboutToAppear(): void {
    const entry = this.editingEntry;
    if (entry !== null) {
      this.kind = entry.kind === 'event' ? 'event' : 'todo';
      this.title = entry.title;
      this.location = entry.location;
      this.note = entry.note;
      this.noteRev = entry.noteRev;
      this.startDate = entry.startDate ?? '';
      this.startTime = entry.startTime ?? '';
      this.endDate = entry.endDate ?? '';
      this.endTime = entry.endTime ?? '';
      this.repeatFreq = entry.rule?.freq ?? '';
      this.repeatInterval = entry.rule?.interval ?? 1;
      this.repeatWeekdays = entry.rule?.weekdays.slice() ?? [];
      this.repeatUntil = entry.rule?.until ?? '';
      this.selectedPeople = entry.people.slice();
      this.reminders = entry.reminders.slice();
      this.editScope = 'all';
    } else if (this.quickDraft !== null) {
      const d = this.quickDraft;
      this.kind = d.kind;
      this.title = d.title;
      this.location = '';
      this.note = '';
      this.startDate = d.startDate ?? '';
      this.startTime = d.startTime ?? '';
      this.endDate = d.endDate ?? '';
      this.endTime = d.endTime ?? '';
      this.repeatFreq = d.rule?.freq ?? '';
      this.repeatInterval = d.rule?.interval ?? 1;
      this.repeatWeekdays = d.rule?.weekdays.slice() ?? [];
      this.repeatUntil = d.rule?.until ?? '';
      this.selectedPeople = d.people.slice();
      this.reminders = d.reminders.slice();
    } else {
      const baseDate = this.defaultDate.length > 0 ? this.defaultDate : formatYmd(now());
      this.kind = 'event';
      this.startDate = baseDate;
      this.reminders = familyDefaultReminders('event', true, true);
    }
  }

  private isRepeatingEdit(): boolean {
    return this.editingEntry !== null && this.editingEntry.rule !== null &&
      this.occurrenceKey !== FAMILY_OCCURRENCE_ONCE && this.occurrenceKey.length > 0;
  }

  private isAllDay(): boolean {
    return this.startTime.trim().length === 0;
  }

  private activePeople(): FamilyPerson[] {
    return this.board.people.filter((p: FamilyPerson): boolean => isFamilyPersonActive(p));
  }

  private togglePerson(personId: string): void {
    const next = this.selectedPeople.slice();
    const idx = next.indexOf(personId);
    if (idx >= 0) {
      next.splice(idx, 1);
    } else {
      next.push(personId);
    }
    this.selectedPeople = next;
  }

  private toggleWeekday(day: number): void {
    const next = this.repeatWeekdays.slice();
    const idx = next.indexOf(day);
    if (idx >= 0) {
      if (next.length > 1) {
        next.splice(idx, 1);
      }
    } else {
      next.push(day);
    }
    next.sort((a: number, b: number): number => a - b);
    this.repeatWeekdays = next;
  }

  private toggleReminderPreset(minutes: number): void {
    const next = this.reminders.slice();
    const idx = next.indexOf(minutes);
    if (idx >= 0) {
      next.splice(idx, 1);
      this.reminders = next;
    } else {
      if (next.length >= FAMILY_MAX_REMINDERS) {
        this.appStore.showToast(`最多设置 ${FAMILY_MAX_REMINDERS} 个提醒`);
        return;
      }
      next.push(minutes);
      this.reminders = normalizeFamilyReminders(next);
    }
  }

  private buildRule(): FamilyRule | null {
    if (this.repeatFreq.length === 0 || this.startDate.trim().length === 0) {
      return null;
    }
    const interval = this.repeatFreq === 'weekly' || this.repeatFreq === 'monthly' ?
      Math.max(1, Math.min(12, Math.trunc(this.repeatInterval))) : 1;
    let weekdays: number[] = [];
    if (this.repeatFreq === 'weekly') {
      weekdays = this.repeatWeekdays.length > 0 ? this.repeatWeekdays.slice() : [weekdayOfYmd(this.startDate.trim())];
    }
    const until = this.repeatUntil.trim();
    return {
      freq: this.repeatFreq,
      interval: interval,
      weekdays: weekdays,
      until: until.length > 0 ? until : null
    };
  }

  private validateInputs(): string | null {
    const title = this.title.trim();
    if (title.length === 0) {
      return '请输入标题';
    }
    if (Array.from(title).length > FAMILY_MAX_TITLE_CHARS) {
      return `标题最多 ${FAMILY_MAX_TITLE_CHARS} 字`;
    }
    if (Array.from(this.location.trim()).length > FAMILY_MAX_LOCATION_CHARS) {
      return `地点最多 ${FAMILY_MAX_LOCATION_CHARS} 字`;
    }
    if (Array.from(this.note).length > FAMILY_MAX_NOTE_CHARS) {
      return `备注最多 ${FAMILY_MAX_NOTE_CHARS} 字`;
    }
    const startDate = this.startDate.trim();
    if (this.kind === 'event' && startDate.length === 0) {
      return '日程必须填写日期';
    }
    if (startDate.length > 0 && parseYmd(startDate) === null) {
      return '开始日期格式须为 YYYY-MM-DD';
    }
    const startTime = this.startTime.trim();
    if (startTime.length > 0 && parseHmMinutes(startTime) === null) {
      return '开始时间格式须为 HH:mm';
    }
    const endDate = this.endDate.trim();
    if (this.kind === 'event' && endDate.length > 0) {
      if (parseYmd(endDate) === null) {
        return '结束日期格式须为 YYYY-MM-DD';
      }
      if (startDate.length > 0 && endDate < startDate) {
        return '结束日期不能早于开始日期';
      }
    }
    const endTime = this.endTime.trim();
    if (this.kind === 'event' && endTime.length > 0) {
      if (parseHmMinutes(endTime) === null) {
        return '结束时间格式须为 HH:mm';
      }
      if (startTime.length === 0) {
        return '填写结束时间前请先填写开始时间';
      }
    }
    const until = this.repeatUntil.trim();
    if (this.repeatFreq.length > 0 && until.length > 0) {
      if (parseYmd(until) === null) {
        return '结束重复日期格式须为 YYYY-MM-DD';
      }
      if (startDate.length > 0 && until < startDate) {
        return '结束重复日期不能早于开始日期';
      }
    }
    return null;
  }

  private async submit(forceNoteRev?: number): Promise<void> {
    if (this.submitting) {
      return;
    }
    const validation = this.validateInputs();
    if (validation !== null) {
      this.appStore.showToast(validation);
      return;
    }
    this.submitting = true;
    try {
      const startDate = this.startDate.trim().length > 0 ? this.startDate.trim() : null;
      const startTime = startDate !== null && this.startTime.trim().length > 0 ? this.startTime.trim() : null;
      const endDate = this.kind === 'event' && startDate !== null && this.endDate.trim().length > 0 &&
        this.endDate.trim() !== startDate ? this.endDate.trim() : null;
      const endTime = this.kind === 'event' && startTime !== null && this.endTime.trim().length > 0 ?
        this.endTime.trim() : null;
      const rule = this.buildRule();
      const reminders = startDate !== null ? normalizeFamilyReminders(this.reminders) : [];

      if (this.editingEntry === null) {
        const req: FamilyEntryCreateRequest = {
          id: generateUuidV4(),
          kind: this.kind,
          title: this.title.trim(),
          location: this.kind === 'event' ? this.location.trim() : '',
          note: this.note,
          startDate: startDate,
          startTime: startTime,
          endDate: endDate,
          endTime: endTime,
          rule: rule,
          people: this.selectedPeople.slice(),
          reminders: reminders
        };
        await this.familyStore.createEntry(this.board.spaceId, req);
        this.appStore.showToast(this.kind === 'event' ? '已添加日程' : '已添加待办');
      } else if (this.isRepeatingEdit() && this.editScope === 'one') {
        const splitDate = this.occurrenceDate.length > 0 ? this.occurrenceDate : this.occurrenceKey;
        const patch: FamilyEntryPatchRequest = {
          kind: this.kind,
          title: this.title.trim(),
          location: this.kind === 'event' ? this.location.trim() : '',
          note: this.note,
          startDate: startDate ?? splitDate,
          startTime: startTime,
          endDate: endDate,
          endTime: endTime,
          people: this.selectedPeople.slice(),
          reminders: reminders
        };
        await this.familyStore.splitEntry(this.board.spaceId, this.editingEntry.id, this.occurrenceKey, patch);
        this.appStore.showToast('已更新这一次');
      } else {
        const patch: FamilyEntryPatchRequest = {
          kind: this.kind,
          title: this.title.trim(),
          location: this.kind === 'event' ? this.location.trim() : '',
          startDate: startDate,
          startTime: startTime,
          endDate: endDate,
          endTime: endTime,
          rule: rule,
          people: this.selectedPeople.slice(),
          reminders: reminders
        };
        if (this.note !== this.editingEntry.note || forceNoteRev !== undefined) {
          patch.note = this.note;
          patch.noteRev = forceNoteRev ?? this.noteRev;
        }
        await this.familyStore.updateEntry(this.board.spaceId, this.editingEntry.id, patch);
        this.appStore.showToast('已保存修改');
      }
      this.conflictEntry = null;
      this.onSaved();
      this.onClose();
    } catch (error) {
      if (error instanceof FamilyNoteConflictError) {
        this.conflictEntry = error.serverEntry;
        this.noteRev = error.serverEntry.noteRev;
        this.appStore.showToast('备注已被他人修改，请选择保留版本');
      } else {
        this.appStore.showToast((error as Error).message || '保存失败');
      }
    } finally {
      this.submitting = false;
    }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text('取消')
          .fontSize(14)
          .fontColor($r('app.color.text_muted'))
          .padding({ top: 6, bottom: 6, right: 8 })
          .onClick(() => this.onClose())
        Text(this.editingEntry === null ? '新建家庭安排' : '编辑家庭安排')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Button(this.submitting ? '保存中…' : '保存')
          .type(ButtonType.Capsule)
          .height(32)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .enabled(!this.submitting)
          .onClick(() => {
            this.submit().catch(() => {});
          })
      }
      .width('100%')

      Scroll() {
        Column({ space: 14 }) {
          // 备注冲突提示框
          if (this.conflictEntry !== null) {
            Column({ space: 8 }) {
              Text('备注冲突：其他家人刚修改了备注')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.semantic_warning_text'))
              Text(`服务端版本：${this.conflictEntry.note.length > 0 ? this.conflictEntry.note : '（空）'}`)
                .fontSize(12)
                .fontColor($r('app.color.text_primary'))
                .maxLines(4)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Row({ space: 8 }) {
                Button('采用服务端')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_surface'))
                  .onClick(() => {
                    if (this.conflictEntry !== null) {
                      this.note = this.conflictEntry.note;
                      this.noteRev = this.conflictEntry.noteRev;
                      this.conflictEntry = null;
                    }
                  })
                Button('仍保留我的并覆盖')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.semantic_warning'))
                  .onClick(() => {
                    if (this.conflictEntry !== null) {
                      const latestRev = this.conflictEntry.noteRev;
                      this.conflictEntry = null;
                      this.submit(latestRev).catch(() => {});
                    }
                  })
              }
            }
            .width('100%')
            .padding(12)
            .backgroundColor($r('app.color.semantic_warning_soft'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }

          // 类型切换
          Row({ space: 8 }) {
            this.buildKindButton('event', '日程')
            this.buildKindButton('todo', '共同待办')
          }
          .width('100%')

          // 重复条目编辑范围
          if (this.isRepeatingEdit()) {
            Row({ space: 8 }) {
              Text('应用范围')
                .fontSize(13)
                .fontColor($r('app.color.text_muted'))
              Blank()
              this.buildScopePill('all', '全部重复')
              this.buildScopePill('one', '仅这一次')
            }
            .width('100%')
          }

          // 标题
          Column({ space: 6 }) {
            Text('标题')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            TextInput({ placeholder: this.kind === 'event' ? '如：带小明看牙' : '如：买牛奶和鸡蛋', text: this.title })
              .height(42)
              .fontSize(15)
              .maxLength(FAMILY_MAX_TITLE_CHARS)
              .fontColor($r('app.color.text_title'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(12)
              .onChange((val: string) => {
                this.title = val;
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          // 地点（仅日程）
          if (this.kind === 'event') {
            Column({ space: 6 }) {
              Text('地点（可选）')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              TextInput({ placeholder: '如：市儿童医院口腔科', text: this.location })
                .height(40)
                .fontSize(14)
                .maxLength(FAMILY_MAX_LOCATION_CHARS)
                .fontColor($r('app.color.text_title'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(12)
                .onChange((val: string) => {
                  this.location = val;
                })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          // 日期与时间
          Column({ space: 8 }) {
            Text(this.kind === 'event' ? '时间安排（留空时间表示全天）' : '截止日期与时间（均可留空）')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Row({ space: 8 }) {
              TextInput({ placeholder: '开始 YYYY-MM-DD', text: this.startDate })
                .layoutWeight(1)
                .height(40)
                .fontSize(13)
                .fontColor($r('app.color.text_title'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .onChange((val: string) => {
                  const hadDate = this.startDate.trim().length > 0;
                  this.startDate = val;
                  if (!hadDate && val.trim().length > 0 && this.reminders.length === 0) {
                    this.reminders = familyDefaultReminders(this.kind, true, this.isAllDay());
                  }
                })
              TextInput({ placeholder: '时间 HH:mm', text: this.startTime })
                .width(116)
                .height(40)
                .fontSize(13)
                .fontColor($r('app.color.text_title'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .onChange((val: string) => {
                  const wasAllDay = this.isAllDay();
                  this.startTime = val;
                  const nowAllDay = val.trim().length === 0;
                  if (wasAllDay !== nowAllDay && this.startDate.trim().length > 0) {
                    this.reminders = familyDefaultReminders(this.kind, true, nowAllDay);
                  }
                })
            }
            .width('100%')

            if (this.kind === 'event') {
              Row({ space: 8 }) {
                TextInput({ placeholder: '结束日期（跨天选填）', text: this.endDate })
                  .layoutWeight(1)
                  .height(40)
                  .fontSize(13)
                  .fontColor($r('app.color.text_title'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .onChange((val: string) => {
                    this.endDate = val;
                  })
                TextInput({ placeholder: '结束 HH:mm', text: this.endTime })
                  .width(116)
                  .height(40)
                  .fontSize(13)
                  .fontColor($r('app.color.text_title'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .onChange((val: string) => {
                    this.endTime = val;
                  })
              }
              .width('100%')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          // 重复规则（非仅改这一次且有日期时）
          if (this.startDate.trim().length > 0 && !(this.isRepeatingEdit() && this.editScope === 'one')) {
            Column({ space: 8 }) {
              Text('重复')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(Array.from(FAMILY_FREQ_OPTIONS), (opt: FamilyFreqOption) => {
                  Text(opt.label)
                    .fontSize(12)
                    .fontColor(this.repeatFreq === opt.value
                      ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                    .backgroundColor(this.repeatFreq === opt.value
                      ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                    .borderRadius(999)
                    .margin({ right: 6, bottom: 6 })
                    .onClick(() => {
                      this.repeatFreq = opt.value;
                      if (opt.value === 'weekly' && this.repeatWeekdays.length === 0 &&
                        parseYmd(this.startDate.trim()) !== null) {
                        this.repeatWeekdays = [weekdayOfYmd(this.startDate.trim())];
                      }
                    })
                }, (opt: FamilyFreqOption) => opt.value || 'none')
              }
              .width('100%')

              if (this.repeatFreq === 'weekly') {
                Row({ space: 6 }) {
                  ForEach([1, 2, 3, 4, 5, 6, 7], (day: number) => {
                    Text(`周${FAMILY_WEEKDAY_NAMES[day - 1]}`)
                      .fontSize(12)
                      .fontColor(this.repeatWeekdays.includes(day)
                        ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
                      .backgroundColor(this.repeatWeekdays.includes(day)
                        ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                      .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                      .borderRadius(8)
                      .onClick(() => this.toggleWeekday(day))
                  }, (day: number) => day.toString())
                }
                .width('100%')
              }

              if (this.repeatFreq === 'weekly' || this.repeatFreq === 'monthly') {
                Row({ space: 8 }) {
                  Text(this.repeatFreq === 'weekly' ? '间隔周数' : '间隔月数')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                  Button('-')
                    .type(ButtonType.Circle)
                    .width(28)
                    .height(28)
                    .fontSize(14)
                    .fontColor($r('app.color.text_primary'))
                    .backgroundColor($r('app.color.bg_muted'))
                    .onClick(() => {
                      if (this.repeatInterval > 1) {
                        this.repeatInterval--;
                      }
                    })
                  Text(`每 ${this.repeatInterval} ${this.repeatFreq === 'weekly' ? '周' : '个月'}`)
                    .fontSize(13)
                    .fontColor($r('app.color.text_title'))
                  Button('+')
                    .type(ButtonType.Circle)
                    .width(28)
                    .height(28)
                    .fontSize(14)
                    .fontColor($r('app.color.text_primary'))
                    .backgroundColor($r('app.color.bg_muted'))
                    .onClick(() => {
                      if (this.repeatInterval < 12) {
                        this.repeatInterval++;
                      }
                    })
                }
              }

              if (this.repeatFreq.length > 0) {
                TextInput({ placeholder: '结束日期（可选 YYYY-MM-DD）', text: this.repeatUntil })
                  .height(38)
                  .fontSize(13)
                  .fontColor($r('app.color.text_title'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .onChange((val: string) => {
                    this.repeatUntil = val;
                  })
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          // 相关家人
          Column({ space: 8 }) {
            Text('相关家人（不选表示全家，第一位决定日历色点）')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.activePeople(), (person: FamilyPerson) => {
                Row({ space: 6 }) {
                  Circle()
                    .width(8)
                    .height(8)
                    .fill(familyColorResource(person.color))
                  Text(person.name)
                    .fontSize(12)
                    .fontColor(this.selectedPeople.includes(person.id)
                      ? $r('app.color.brand_text') : $r('app.color.text_primary'))
                }
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(999)
                .backgroundColor(this.selectedPeople.includes(person.id)
                  ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                .border({
                  width: 1,
                  color: this.selectedPeople.includes(person.id)
                    ? $r('app.color.brand_border') : Color.Transparent
                })
                .margin({ right: 6, bottom: 6 })
                .onClick(() => this.togglePerson(person.id))
              }, (person: FamilyPerson) => person.id)
            }
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          // 提醒时间
          if (this.startDate.trim().length > 0) {
            Column({ space: 8 }) {
              Text(`提醒（最多 ${FAMILY_MAX_REMINDERS} 个，不选则不提醒）`)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(familyReminderPresets(this.isAllDay()), (minutes: number) => {
                  Text(familyReminderLabel(minutes, this.isAllDay()))
                    .fontSize(12)
                    .fontColor(this.reminders.includes(minutes)
                      ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                    .backgroundColor(this.reminders.includes(minutes)
                      ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                    .borderRadius(999)
                    .margin({ right: 6, bottom: 6 })
                    .onClick(() => this.toggleReminderPreset(minutes))
                }, (minutes: number) => `${this.isAllDay() ? 'a' : 't'}:${minutes}`)
              }
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          // 备注
          Column({ space: 6 }) {
            Text('备注（支持 Markdown）')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            TextArea({ placeholder: '补充细节、清单或注意事项…', text: this.note })
              .height(96)
              .fontSize(14)
              .maxLength(FAMILY_MAX_NOTE_CHARS)
              .fontColor($r('app.color.text_title'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(12)
              .onChange((val: string) => {
                this.note = val;
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .padding({ bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .backgroundColor($r('app.color.bg_surface'))
  }

  @Builder
  private buildKindButton(value: FamilyEntryKind, label: string) {
    Text(label)
      .layoutWeight(1)
      .height(36)
      .textAlign(TextAlign.Center)
      .fontSize(14)
      .fontWeight(this.kind === value ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.kind === value ? $r('app.color.brand_text') : $r('app.color.text_muted'))
      .backgroundColor(this.kind === value ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
      .borderRadius(10)
      .border({
        width: 1,
        color: this.kind === value ? $r('app.color.brand_border') : Color.Transparent
      })
      .onClick(() => {
        if (this.kind !== value) {
          this.kind = value;
          if (value === 'event' && this.startDate.trim().length === 0) {
            this.startDate = formatYmd(now());
          }
          if (this.startDate.trim().length > 0 && this.editingEntry === null) {
            this.reminders = familyDefaultReminders(value, true, this.isAllDay());
          }
        }
      })
  }

  @Builder
  private buildScopePill(value: 'all' | 'one', label: string) {
    Text(label)
      .fontSize(12)
      .fontColor(this.editScope === value ? $r('app.color.brand_text') : $r('app.color.text_muted'))
      .backgroundColor(this.editScope === value ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .borderRadius(999)
      .onClick(() => {
        this.editScope = value;
      })
  }
}

// ---------- 详情与删除弹窗 ----------

@ComponentV2
export struct FamilyEntryDetailSheet {
  @Require @Param board: FamilyBoardData;
  @Require @Param entry: FamilyEntry;
  @Param occurrenceKey: string = FAMILY_OCCURRENCE_ONCE;
  @Param occurrenceDate: string = '';
  @Param done: boolean = false;
  @Event onEdit: (entry: FamilyEntry, occurrenceKey: string, occurrenceDate: string) => void = () => {};
  @Event onClose: () => void = () => {};

  @Local familyStore: FamilyStore = FamilyStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();
  @Local busy: boolean = false;
  @Local confirmingDelete: boolean = false;

  private isRepeating(): boolean {
    return this.entry.rule !== null && this.occurrenceKey !== FAMILY_OCCURRENCE_ONCE;
  }

  private async toggleComplete(): Promise<void> {
    if (this.busy || this.familyStore.isReadonly()) {
      return;
    }
    this.busy = true;
    try {
      await this.familyStore.completeEntry(this.board.spaceId, this.entry.id, this.occurrenceKey, !this.done);
      this.appStore.showToast(this.done ? '已恢复为未完成' : '已完成');
      this.onClose();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '操作失败');
    } finally {
      this.busy = false;
    }
  }

  private async handleDelete(scope: FamilyDeleteScope): Promise<void> {
    if (this.busy || this.familyStore.isReadonly()) {
      return;
    }
    this.busy = true;
    try {
      const occ = scope === 'all' ? undefined : this.occurrenceKey;
      await this.familyStore.deleteEntry(this.board.spaceId, this.entry.id, scope, occ);
      this.appStore.showToast(scope === 'one' ? '已删除这一次' : '已删除，可在最近删除中恢复');
      this.onClose();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '删除失败');
    } finally {
      this.busy = false;
    }
  }

  build() {
    Column({ space: 14 }) {
      Row({ space: 8 }) {
        Text(this.entry.kind === 'todo' ? '家庭待办' : '家庭日程')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.brand_text'))
          .backgroundColor($r('app.color.brand_soft'))
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(999)
        Blank()
        if (!this.familyStore.isReadonly()) {
          Button('编辑')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.brand_text'))
            .backgroundColor($r('app.color.brand_soft'))
            .onClick(() => {
              this.onEdit(this.entry, this.occurrenceKey, this.occurrenceDate);
            })
        }
        Button('关闭')
          .type(ButtonType.Capsule)
          .height(30)
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => this.onClose())
      }
      .width('100%')

      Scroll() {
        Column({ space: 12 }) {
          Text(this.entry.title)
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .width('100%')

          if (this.entry.startDate !== null) {
            this.buildInfoRow('时间', familyWhenText(
              this.entry.startTime,
              this.entry.endTime,
              this.occurrenceDate.length > 0 ? this.occurrenceDate : this.entry.startDate,
              this.entry.rule !== null ? null : this.entry.endDate,
              formatYmd(now())
            ))
          }
          if (this.entry.location.trim().length > 0) {
            this.buildInfoRow('地点', this.entry.location)
          }
          if (this.entry.rule !== null) {
            this.buildInfoRow('重复', familyRuleText(this.entry.rule, this.entry.startDate))
          }
          this.buildInfoRow('相关人', entryPeopleSummary(this.entry, this.board.people))
          if (this.entry.reminders.length > 0) {
            this.buildInfoRow('提醒', this.entry.reminders
              .map<string>((m: number): string => familyReminderLabel(m, this.entry.startTime === null))
              .join('、'))
          }

          if (this.entry.note.trim().length > 0) {
            Column({ space: 6 }) {
              Text('备注')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
              Text(this.entry.note)
                .fontSize(14)
                .fontColor($r('app.color.text_primary'))
                .lineHeight(21)
                .width('100%')
            }
            .width('100%')
            .padding(12)
            .backgroundColor($r('app.color.bg_muted'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }

          if (!this.familyStore.isReadonly()) {
            if (this.entry.kind === 'todo') {
              Button(this.done ? '标记为未完成' : '标记为已完成')
                .width('100%')
                .height(40)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.done ? $r('app.color.text_primary') : $r('app.color.text_on_brand'))
                .backgroundColor(this.done ? $r('app.color.bg_muted') : $r('app.color.semantic_success'))
                .borderRadius(12)
                .enabled(!this.busy)
                .onClick(() => {
                  this.toggleComplete().catch(() => {});
                })
            }

            if (!this.confirmingDelete) {
              Button('删除')
                .width('100%')
                .height(38)
                .fontSize(13)
                .fontColor($r('app.color.semantic_danger_text'))
                .backgroundColor($r('app.color.semantic_danger_soft'))
                .borderRadius(12)
                .enabled(!this.busy)
                .onClick(() => {
                  if (this.isRepeating()) {
                    this.confirmingDelete = true;
                  } else {
                    this.handleDelete('all').catch(() => {});
                  }
                })
            } else {
              Column({ space: 8 }) {
                Text('选择删除范围')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.semantic_danger_text'))
                Row({ space: 8 }) {
                  Button('仅这一次')
                    .layoutWeight(1)
                    .height(34)
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .backgroundColor($r('app.color.semantic_danger_soft'))
                    .onClick(() => {
                      this.handleDelete('one').catch(() => {});
                    })
                  Button('这次及以后')
                    .layoutWeight(1)
                    .height(34)
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .backgroundColor($r('app.color.semantic_danger_soft'))
                    .onClick(() => {
                      this.handleDelete('after').catch(() => {});
                    })
                  Button('全部')
                    .layoutWeight(1)
                    .height(34)
                    .fontSize(12)
                    .fontColor($r('app.color.text_on_brand'))
                    .backgroundColor($r('app.color.semantic_danger'))
                    .onClick(() => {
                      this.handleDelete('all').catch(() => {});
                    })
                }
                .width('100%')
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.bg_muted'))
              .borderRadius(12)
              .alignItems(HorizontalAlign.Start)
            }
          }
        }
        .width('100%')
        .padding({ bottom: 20 })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .backgroundColor($r('app.color.bg_surface'))
  }

  @Builder
  private buildInfoRow(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(13)
        .fontColor($r('app.color.text_muted'))
        .width(52)
      Text(value)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }
}

// ---------- 家人管理弹窗 ----------

@ComponentV2
export struct FamilyPeopleSheet {
  @Require @Param board: FamilyBoardData;
  @Event onClose: () => void = () => {};

  @Local familyStore: FamilyStore = FamilyStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();
  @Local newGuestName: string = '';
  @Local newGuestColor: string = 'blue';
  @Local busy: boolean = false;

  aboutToAppear(): void {
    this.newGuestColor = pickNextPersonColor(this.board.people);
  }

  private activePeople(): FamilyPerson[] {
    return this.board.people.filter((p: FamilyPerson): boolean => isFamilyPersonActive(p));
  }

  private guestCount(): number {
    return this.activePeople().filter((p: FamilyPerson): boolean => p.userId === null).length;
  }

  private async addGuest(): Promise<void> {
    const name = this.newGuestName.trim();
    if (name.length === 0 || this.busy) {
      return;
    }
    if (Array.from(name).length > FAMILY_MAX_PERSON_NAME_CHARS) {
      this.appStore.showToast(`名称最多 ${FAMILY_MAX_PERSON_NAME_CHARS} 字`);
      return;
    }
    this.busy = true;
    try {
      await this.familyStore.createPerson(this.board.spaceId, name, this.newGuestColor);
      this.newGuestName = '';
      this.newGuestColor = pickNextPersonColor(this.familyStore.getBoardById(this.board.spaceId)?.people ?? []);
      this.appStore.showToast('已添加家人');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '添加失败');
    } finally {
      this.busy = false;
    }
  }

  private async cycleColor(person: FamilyPerson): Promise<void> {
    if (this.busy || this.familyStore.isReadonly()) {
      return;
    }
    const idx = FAMILY_PERSON_COLORS.indexOf(person.color);
    const nextColor = FAMILY_PERSON_COLORS[(idx + 1) % FAMILY_PERSON_COLORS.length];
    this.busy = true;
    try {
      await this.familyStore.updatePerson(this.board.spaceId, person.id, { color: nextColor });
    } catch (error) {
      this.appStore.showToast((error as Error).message || '更新颜色失败');
    } finally {
      this.busy = false;
    }
  }

  private async removeGuest(person: FamilyPerson): Promise<void> {
    if (this.busy || this.familyStore.isReadonly() || person.userId !== null) {
      return;
    }
    this.busy = true;
    try {
      await this.familyStore.deletePerson(this.board.spaceId, person.id);
      this.appStore.showToast(`已移除 ${person.name}`);
    } catch (error) {
      this.appStore.showToast((error as Error).message || '移除失败');
    } finally {
      this.busy = false;
    }
  }

  build() {
    Column({ space: 12 }) {
      Row() {
        Column({ space: 2 }) {
          Text('家人与颜色')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Text('点击色点可切换该家人在日历上的标识颜色')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Button('完成')
          .type(ButtonType.Capsule)
          .height(30)
          .fontSize(12)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .onClick(() => this.onClose())
      }
      .width('100%')

      Scroll() {
        Column({ space: 10 }) {
          ForEach(this.activePeople(), (person: FamilyPerson) => {
            Row({ space: 10 }) {
              Stack({ alignContent: Alignment.Center }) {
                Circle()
                  .width(24)
                  .height(24)
                  .fill(familyColorResource(person.color))
              }
              .onClick(() => {
                this.cycleColor(person).catch(() => {});
              })

              Column({ space: 2 }) {
                Text(familyPersonLabel(person))
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_title'))
                Text(person.userId !== null ? '家庭成员（可收提醒）' : '无账号家人（如孩子/老人）')
                  .fontSize(11)
                  .fontColor($r('app.color.text_muted'))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              if (person.userId === null && !this.familyStore.isReadonly()) {
                Text('移除')
                  .fontSize(12)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .padding(6)
                  .onClick(() => {
                    this.removeGuest(person).catch(() => {});
                  })
              }
            }
            .width('100%')
            .padding(12)
            .backgroundColor($r('app.color.bg_muted'))
            .borderRadius(12)
          }, (person: FamilyPerson) => `${person.id}:${person.color}:${person.name}`)

          if (!this.familyStore.isReadonly() && this.guestCount() < FAMILY_MAX_GUESTS_PER_SPACE) {
            Column({ space: 8 }) {
              Text(`添加没有账号的家人（${this.guestCount()}/${FAMILY_MAX_GUESTS_PER_SPACE}）`)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Row({ space: 8 }) {
                TextInput({ placeholder: '如：小明、爷爷', text: this.newGuestName })
                  .layoutWeight(1)
                  .height(40)
                  .fontSize(14)
                  .maxLength(FAMILY_MAX_PERSON_NAME_CHARS)
                  .fontColor($r('app.color.text_title'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .onChange((val: string) => {
                    this.newGuestName = val;
                  })
                Button('添加')
                  .type(ButtonType.Capsule)
                  .height(36)
                  .fontSize(13)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.brand_primary'))
                  .enabled(!this.busy && this.newGuestName.trim().length > 0)
                  .onClick(() => {
                    this.addGuest().catch(() => {});
                  })
              }
              .width('100%')

              Row({ space: 8 }) {
                ForEach(Array.from(FAMILY_PERSON_COLORS), (c: string) => {
                  Circle()
                    .width(22)
                    .height(22)
                    .fill(familyColorResource(c))
                    .border({
                      width: this.newGuestColor === c ? 2.5 : 0,
                      color: $r('app.color.text_title')
                    })
                    .onClick(() => {
                      this.newGuestColor = c;
                    })
                }, (c: string) => c)
              }
            }
            .width('100%')
            .padding(12)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .alignItems(HorizontalAlign.Start)
          }
        }
        .width('100%')
        .padding({ bottom: 20 })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .backgroundColor($r('app.color.bg_surface'))
  }
}

// ---------- 最近删除 & 动态弹窗 ----------

@ComponentV2
export struct FamilyHistorySheet {
  @Require @Param spaceId: string;
  @Param initialMode: 'activity' | 'trash' = 'activity';
  @Event onClose: () => void = () => {};

  @Local familyStore: FamilyStore = FamilyStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();
  @Local mode: 'activity' | 'trash' = 'activity';
  @Local loading: boolean = false;
  @Local activities: FamilyActivity[] = [];
  @Local hasMoreActivities: boolean = false;
  @Local trashEntries: FamilyEntry[] = [];

  aboutToAppear(): void {
    this.mode = this.initialMode;
    this.loadCurrent().catch(() => {});
  }

  private async loadCurrent(): Promise<void> {
    this.loading = true;
    try {
      if (this.mode === 'activity') {
        const page = await this.familyStore.loadActivities(this.spaceId);
        this.activities = page.activities;
        this.hasMoreActivities = page.hasMore;
      } else {
        const trash = await this.familyStore.loadTrash(this.spaceId);
        this.trashEntries = trash.entries;
      }
    } catch (error) {
      this.appStore.showToast((error as Error).message || '加载失败');
    } finally {
      this.loading = false;
    }
  }

  private async loadMoreActivities(): Promise<void> {
    if (!this.hasMoreActivities || this.activities.length === 0 || this.loading) {
      return;
    }
    this.loading = true;
    try {
      const lastId = this.activities[this.activities.length - 1].id;
      const page = await this.familyStore.loadActivities(this.spaceId, lastId);
      this.activities = this.activities.concat(page.activities);
      this.hasMoreActivities = page.hasMore;
    } catch (error) {
      this.appStore.showToast((error as Error).message || '加载失败');
    } finally {
      this.loading = false;
    }
  }

  private async restoreTrashEntry(entry: FamilyEntry): Promise<void> {
    try {
      await this.familyStore.restoreEntry(this.spaceId, entry.id);
      this.trashEntries = this.trashEntries.filter((e: FamilyEntry): boolean => e.id !== entry.id);
      this.appStore.showToast('已恢复');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '恢复失败');
    }
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text('动态')
          .fontSize(14)
          .fontWeight(this.mode === 'activity' ? FontWeight.Bold : FontWeight.Normal)
          .fontColor(this.mode === 'activity' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
          .backgroundColor(this.mode === 'activity' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(999)
          .onClick(() => {
            if (this.mode !== 'activity') {
              this.mode = 'activity';
              this.loadCurrent().catch(() => {});
            }
          })
        Text('最近删除')
          .fontSize(14)
          .fontWeight(this.mode === 'trash' ? FontWeight.Bold : FontWeight.Normal)
          .fontColor(this.mode === 'trash' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
          .backgroundColor(this.mode === 'trash' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(999)
          .onClick(() => {
            if (this.mode !== 'trash') {
              this.mode = 'trash';
              this.loadCurrent().catch(() => {});
            }
          })
        Blank()
        Button('关闭')
          .type(ButtonType.Capsule)
          .height(30)
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => this.onClose())
      }
      .width('100%')

      if (this.loading && this.activities.length === 0 && this.trashEntries.length === 0) {
        Text('加载中…')
          .fontSize(13)
          .fontColor($r('app.color.text_muted'))
          .margin({ top: 40 })
      } else if (this.mode === 'activity') {
        if (this.activities.length === 0) {
          Text('暂无家庭动态')
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
            .margin({ top: 40 })
        } else {
          List({ space: 8 }) {
            ForEach(this.activities, (act: FamilyActivity) => {
              ListItem() {
                Column({ space: 4 }) {
                  Text(act.summary)
                    .fontSize(14)
                    .fontColor($r('app.color.text_primary'))
                    .width('100%')
                  Text(`${act.actorName} · ${familyMomentText(act.createdAt, formatYmd(now()))}`)
                    .fontSize(11)
                    .fontColor($r('app.color.text_muted'))
                    .width('100%')
                }
                .width('100%')
                .padding(12)
                .backgroundColor($r('app.color.bg_muted'))
                .borderRadius(12)
                .alignItems(HorizontalAlign.Start)
              }
            }, (act: FamilyActivity) => act.id.toString())

            if (this.hasMoreActivities) {
              ListItem() {
                Button(this.loading ? '加载中…' : '加载更多')
                  .width('100%')
                  .height(36)
                  .fontSize(13)
                  .fontColor($r('app.color.brand_text'))
                  .backgroundColor($r('app.color.brand_soft'))
                  .onClick(() => {
                    this.loadMoreActivities().catch(() => {});
                  })
              }
            }
          }
          .layoutWeight(1)
          .width('100%')
        }
      } else {
        if (this.trashEntries.length === 0) {
          Text('最近 30 天内没有已删除的日程或待办')
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
            .margin({ top: 40 })
        } else {
          List({ space: 8 }) {
            ForEach(this.trashEntries, (entry: FamilyEntry) => {
              ListItem() {
                Row({ space: 10 }) {
                  Column({ space: 4 }) {
                    Text(entry.title)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                    Text(entry.kind === 'todo' ? '家庭待办' : '家庭日程')
                      .fontSize(11)
                      .fontColor($r('app.color.text_muted'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Button('恢复')
                    .type(ButtonType.Capsule)
                    .height(30)
                    .fontSize(12)
                    .fontColor($r('app.color.brand_text'))
                    .backgroundColor($r('app.color.brand_soft'))
                    .onClick(() => {
                      this.restoreTrashEntry(entry).catch(() => {});
                    })
                }
                .width('100%')
                .padding(12)
                .backgroundColor($r('app.color.bg_muted'))
                .borderRadius(12)
              }
            }, (entry: FamilyEntry) => entry.id)
          }
          .layoutWeight(1)
          .width('100%')
        }
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .backgroundColor($r('app.color.bg_surface'))
  }
}
