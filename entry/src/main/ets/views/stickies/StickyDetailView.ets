import { common, Want } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import {
  applyMarkdownFormat,
  applySmartNewline,
  MarkdownEditResult,
  MarkdownFormatAction,
  markdownToCopyText
} from '../../common/markdown';
import {
  ChecklistProgress,
  extractChecklistProgress,
  resolveDisplayStickyColor,
  toggleChecklistItemAt
} from '../../common/normalize';
import { formatDateTime, formatRelativeBusinessTime, isOverdue, now, parseBusinessDateTime } from '../../common/time';
import { MarkdownRenderer } from '../../components/MarkdownRenderer';
import { MarkdownToolbar } from '../../components/MarkdownToolbar';
import { getStickyColorTheme, STICKY_COLOR_THEMES, StickyColorTheme } from '../../components/StickyColorPalette';
import { TaskStatus } from '../../models/kinds';
import { isNoteTask, SyncTaskRow } from '../../models/syncModels';
import { AppStore } from '../../stores/AppStore';

export interface StickyRouteParam {
  id: string;
  isNote?: boolean;
}

interface StickyPriorityOption {
  value: number;
  label: string;
}

const STICKY_PRIORITY_OPTIONS: StickyPriorityOption[] = [
  { value: 3, label: '高' },
  { value: 2, label: '中' },
  { value: 1, label: '低' },
  { value: 0, label: '无' }
];

@ComponentV2
export struct StickyDetailView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Require @Param taskId: string;
  @Param initialIsNote: boolean = false;
  @Local store: AppStore = AppStore.obtain();

  @Local titleInput: string = '';
  @Local contentInput: string = '';
  @Local colorValue: string = '';
  @Local isNoteValue: boolean = false;
  @Local priorityValue: number = 0;
  @Local urgentValue: boolean = false;
  @Local showPriorityPicker: boolean = false;
  @Local dueAtValue: string | null = null;
  @Local reminderTimeValue: string | null = null;
  @Local completedValue: boolean = false;
  @Local dirty: boolean = false;
  @Local isEditing: boolean = false;
  @Local selectionStart: number = 0;
  @Local selectionEnd: number = 0;

  private isNewSticky: boolean = false;
  private currentTaskId: string = '';
  private contentController: TextAreaController = new TextAreaController();

  aboutToAppear(): void {
    this.currentTaskId = this.taskId;
    if (this.taskId.length === 0) {
      this.isNewSticky = true;
      this.titleInput = '';
      this.contentInput = '';
      this.colorValue = 'green';
      this.isNoteValue = this.initialIsNote;
      this.priorityValue = 0;
      this.urgentValue = false;
      this.showPriorityPicker = false;
      this.dueAtValue = null;
      this.reminderTimeValue = null;
      this.completedValue = false;
      this.isEditing = true;
    } else {
      const row: SyncTaskRow | null = this.store.getTaskById(this.taskId);
      if (row !== null) {
        this.titleInput = row.description;
        this.contentInput = row.stickyContent;
        this.colorValue = row.stickyColor;
        this.isNoteValue = isNoteTask(row);
        this.priorityValue = row.priority;
        this.urgentValue = row.urgent;
        this.showPriorityPicker = false;
        this.dueAtValue = row.dueAt;
        this.reminderTimeValue = row.reminderTime;
        this.completedValue = row.status === TaskStatus.COMPLETED;
        this.isEditing = row.stickyContent.trim().length === 0;
      } else {
        this.isEditing = true;
      }
    }
    this.selectionStart = this.contentInput.length;
    this.selectionEnd = this.contentInput.length;
  }

  aboutToDisappear(): void {
    if (this.dirty) {
      this.saveNow(true).catch(() => {});
    }
  }

  private getTheme(): StickyColorTheme {
    return getStickyColorTheme(this.colorValue);
  }

  private getChecklist(): ChecklistProgress | null {
    return extractChecklistProgress(this.contentInput);
  }

  private getChecklistPercent(): string {
    const progress = this.getChecklist();
    if (progress === null || progress.total <= 0) {
      return '0%';
    }
    return `${Math.round((progress.completed / progress.total) * 100)}%`;
  }

  private async saveNow(silent: boolean = false): Promise<void> {
    if (this.isNewSticky) {
      if (this.titleInput.trim().length === 0 && this.contentInput.trim().length === 0) {
        return;
      }
      const created = await this.store.createSticky(this.titleInput, this.contentInput, this.colorValue,
        this.isNoteValue);
      this.currentTaskId = created.id;
      this.isNewSticky = false;
      if (this.dueAtValue !== null) {
        await this.store.updateStickyDue(created.id, this.dueAtValue);
      }
      if (!this.isNoteValue) {
        if (this.priorityValue > 0) {
          await this.store.setTaskPriority(created.id, this.priorityValue);
        }
        if (this.urgentValue) {
          await this.store.setTaskUrgent(created.id, true);
        }
      }
      this.dirty = false;
      if (!silent) {
        this.store.showToast(this.isNoteValue ? '已保存新建记事' : '已保存新建便签');
      }
      return;
    }
    if (this.currentTaskId.length > 0) {
      await this.store.saveSticky(this.currentTaskId, this.titleInput, this.contentInput, this.colorValue);
      this.dirty = false;
      if (!silent) {
        this.store.showToast(this.isNoteValue ? '记事已保存并同步' : '便签已保存并同步');
      }
    }
  }

  private async toggleNoteKind(): Promise<void> {
    const nextIsNote = !this.isNoteValue;
    this.isNoteValue = nextIsNote;
    if (nextIsNote) {
      this.showPriorityPicker = false;
    }
    if (this.isNewSticky || this.currentTaskId.length === 0) {
      this.dirty = true;
      this.store.showToast(nextIsNote ? '将保存为记事（不进入待办）' : '将保存为待办便签');
      return;
    }
    try {
      await this.store.setTaskNote(this.currentTaskId, nextIsNote);
      const localOnlyHint = !this.store.supportsTaskNote() ? '（服务端未升级，仅本机生效）' : '';
      this.store.showToast((nextIsNote ? '已转为记事，不再进入待办' : '已转为待办') + localOnlyHint);
    } catch (error) {
      this.isNoteValue = !nextIsNote;
      this.store.showToast('切换类型失败');
    }
  }

  private getPriorityPillLabel(): string {
    if (this.priorityValue >= 3) {
      return '高优先级';
    }
    if (this.priorityValue === 2) {
      return '中优先级';
    }
    if (this.priorityValue === 1) {
      return '低优先级';
    }
    return '优先级';
  }

  private getPriorityTextColor(priority: number): Resource {
    if (priority >= 3) {
      return $r('app.color.semantic_danger_text');
    }
    if (priority === 2) {
      return $r('app.color.semantic_warning_text');
    }
    if (priority === 1) {
      return $r('app.color.brand_text');
    }
    return $r('app.color.text_muted');
  }

  private getPriorityBgColor(priority: number): Resource {
    if (priority >= 3) {
      return $r('app.color.semantic_danger_soft');
    }
    if (priority === 2) {
      return $r('app.color.semantic_warning_soft');
    }
    if (priority === 1) {
      return $r('app.color.brand_soft');
    }
    return $r('app.color.bg_surface');
  }

  private getPriorityBorderColor(priority: number): Resource {
    if (priority >= 3) {
      return $r('app.color.semantic_danger_border');
    }
    if (priority === 2) {
      return $r('app.color.semantic_warning_border');
    }
    if (priority === 1) {
      return $r('app.color.brand_border');
    }
    return $r('app.color.border_subtle');
  }

  private async applyPriorityChange(nextPriority: number): Promise<void> {
    this.showPriorityPicker = false;
    const previous = this.priorityValue;
    if (previous === nextPriority || this.isNoteValue) {
      return;
    }
    this.priorityValue = nextPriority;
    if (this.isNewSticky || this.currentTaskId.length === 0) {
      this.dirty = true;
      return;
    }
    try {
      const updated = await this.store.setTaskPriority(this.currentTaskId, nextPriority);
      if (updated === null) {
        this.priorityValue = previous;
        this.store.showToast('更新优先级失败');
        return;
      }
      this.priorityValue = updated.priority;
      this.store.showToast(nextPriority === 0 ? '已清除优先级' : `已设为${this.getPriorityPillLabel()}`);
    } catch (error) {
      this.priorityValue = previous;
      this.store.showToast('更新优先级失败');
    }
  }

  private async toggleUrgentFlag(): Promise<void> {
    if (this.isNoteValue) {
      return;
    }
    const previous = this.urgentValue;
    const nextUrgent = !previous;
    this.urgentValue = nextUrgent;
    if (this.isNewSticky || this.currentTaskId.length === 0) {
      this.dirty = true;
      return;
    }
    try {
      const updated = await this.store.setTaskUrgent(this.currentTaskId, nextUrgent);
      if (updated === null) {
        this.urgentValue = previous;
        this.store.showToast('更新加急状态失败');
        return;
      }
      this.urgentValue = updated.urgent;
      this.store.showToast(nextUrgent ? '已标记为加急' : '已取消加急');
    } catch (error) {
      this.urgentValue = previous;
      this.store.showToast('更新加急状态失败');
    }
  }

  private openDuePicker(): void {
    const parsed = this.dueAtValue !== null ? parseBusinessDateTime(this.dueAtValue) : null;
    const initialDate = parsed !== null ? parsed : now();
    const options: DatePickerDialogOptions = {
      start: new Date(2020, 0, 1),
      end: new Date(2099, 11, 31),
      selected: initialDate,
      showTime: true,
      useMilitaryTime: true,
      onDateAccept: (value: Date) => {
        const picked = new Date(value.getTime());
        picked.setSeconds(0, 0);
        this.applyDueChange(formatDateTime(picked)).catch(() => {});
      }
    };
    this.getUIContext().showDatePickerDialog(options);
  }

  private async applyDueChange(nextDue: string | null): Promise<void> {
    const previous = this.dueAtValue;
    if (previous === nextDue) {
      return;
    }
    this.dueAtValue = nextDue;
    if (this.isNewSticky || this.currentTaskId.length === 0) {
      this.dirty = true;
      return;
    }
    try {
      await this.store.updateStickyDue(this.currentTaskId, nextDue);
      const refreshed = this.store.getTaskById(this.currentTaskId);
      if (refreshed !== null) {
        this.dueAtValue = refreshed.dueAt;
        this.reminderTimeValue = refreshed.reminderTime;
      }
      this.store.showToast(nextDue === null ? '已清除截止时间' : '已更新截止时间');
    } catch (error) {
      this.dueAtValue = previous;
      this.store.showToast('更新截止时间失败');
    }
  }

  private async handleCompleteSticky(): Promise<void> {
    if (this.isNewSticky || this.currentTaskId.length === 0) {
      return;
    }
    if (this.dirty) {
      await this.saveNow(true);
    }
    const row = this.store.getTaskById(this.currentTaskId);
    if (row === null) {
      return;
    }
    await this.store.toggleTaskComplete(row);
    const nowDone = row.status !== TaskStatus.COMPLETED;
    this.completedValue = nowDone;
    this.store.showToast(nowDone ? '已完成，已移入已办归档' : '已恢复为未完成');
    if (nowDone) {
      this.navPathStack.pop();
    }
  }

  private isDueOverdue(): boolean {
    return !this.completedValue && this.dueAtValue !== null && isOverdue(this.dueAtValue);
  }

  private copyNoteText(): void {
    const title = this.titleInput.trim();
    const body = markdownToCopyText(this.contentInput);
    const full = title.length > 0 && body.length > 0
      ? `${title}\n${body}`
      : (title.length > 0 ? title : body);
    if (full.length === 0) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, full);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.store.showToast('已复制便签内容');
      }).catch(() => {});
    } catch (error) {
      this.store.showToast('复制失败');
    }
  }

  private openSafeExternalLink(url: string): void {
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    const abilityContext = hostContext as common.UIAbilityContext;
    const want: Want = {
      action: 'ohos.want.action.viewData',
      uri: url
    };
    abilityContext.startAbility(want).catch(() => {
      this.store.showToast('无法拉起系统浏览器');
    });
  }

  private switchMode(editing: boolean): void {
    if (this.isEditing === editing) {
      return;
    }
    if (!editing) {
      this.contentController.stopEditing();
      if (this.dirty) {
        this.saveNow(true).catch(() => {});
      }
    } else {
      this.selectionStart = this.contentInput.length;
      this.selectionEnd = this.contentInput.length;
    }
    this.isEditing = editing;
  }

  private handleToggleChecklist(checklistIndex: number): void {
    const updated = toggleChecklistItemAt(this.contentInput, checklistIndex);
    if (updated === this.contentInput) {
      return;
    }
    this.contentInput = updated;
    this.dirty = true;
    this.saveNow(true).catch(() => {
      this.store.showToast('保存清单状态失败');
    });
  }

  private applyEditResult(result: MarkdownEditResult): void {
    this.contentInput = result.text;
    this.selectionStart = result.selectionStart;
    this.selectionEnd = result.selectionEnd;
    this.dirty = true;
    const targetStart = result.selectionStart;
    const targetEnd = result.selectionEnd;
    setTimeout(() => {
      try {
        if (targetStart === targetEnd) {
          this.contentController.caretPosition(targetStart);
        } else {
          this.contentController.setTextSelection(targetStart, targetEnd);
        }
      } catch (err) {
        // 忽略组件卸载或未聚焦时的选区更新异常
      }
    }, 20);
  }

  private handleFormatAction(action: MarkdownFormatAction): void {
    const result = applyMarkdownFormat(this.contentInput, this.selectionStart, this.selectionEnd, action);
    this.applyEditResult(result);
  }

  private handleWillInsert(info: InsertValue): boolean {
    if (info.insertValue === '\n' && this.selectionStart === this.selectionEnd) {
      const smart = applySmartNewline(this.contentInput, info.insertOffset);
      if (smart !== null) {
        this.applyEditResult(smart);
        return false;
      }
    }
    return true;
  }

  build() {
    NavDestination() {
      Column() {
        // 顶部强调条
        Row()
          .width('100%')
          .height(3)
          .backgroundColor(this.getTheme().accent)

        // 顶部导航栏
        Row({ space: 8 }) {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .padding({ right: 6, top: 6, bottom: 6 })
            .onClick(() => {
              if (this.dirty) {
                this.saveNow(true).finally(() => {
                  this.navPathStack.pop();
                });
              } else {
                this.navPathStack.pop();
              }
            })

          Blank()

          // 预览 / 编辑模式切换器
          Row({ space: 2 }) {
            Text('预览')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(!this.isEditing ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
              .backgroundColor(!this.isEditing ? $r('app.color.brand_primary') : Color.Transparent)
              .padding({ left: 11, right: 11, top: 5, bottom: 5 })
              .borderRadius(999)
              .onClick(() => {
                this.switchMode(false);
              })

            Text('编辑')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.isEditing ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
              .backgroundColor(this.isEditing ? $r('app.color.brand_primary') : Color.Transparent)
              .padding({ left: 11, right: 11, top: 5, bottom: 5 })
              .borderRadius(999)
              .onClick(() => {
                this.switchMode(true);
              })
          }
          .padding(2)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(999)
          .border({ width: 1, color: $r('app.color.border_subtle') })

          Blank()

          Text('复制')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
            .padding({ left: 6, right: 6, top: 6, bottom: 6 })
            .onClick(() => {
              this.copyNoteText();
            })

          Text('保存')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.dirty ? $r('app.color.brand_primary') : $r('app.color.text_muted'))
            .padding({ left: 6, top: 6, bottom: 6 })
            .onClick(() => {
              this.saveNow(false).catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })
        .alignItems(VerticalAlign.Center)

        // 6 色切换条与清单进度摘要
        Row({ space: 12 }) {
          Row({ space: 10 }) {
            ForEach(STICKY_COLOR_THEMES, (theme: StickyColorTheme) => {
              Stack({ alignContent: Alignment.Center }) {
                Circle()
                  .width(24)
                  .height(24)
                  .fill(theme.accent)
                if (resolveDisplayStickyColor(this.colorValue) === theme.key) {
                  Text('✓')
                    .fontSize(12)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_on_brand'))
                }
              }
              .onClick(() => {
                this.colorValue = theme.key;
                this.dirty = true;
                if (!this.isEditing) {
                  this.saveNow(true).catch(() => {});
                }
              })
            }, (theme: StickyColorTheme) => theme.key)
          }

          Blank()

          if (this.getChecklist() !== null) {
            Text(`清单 ${this.getChecklist()?.completed ?? 0}/${this.getChecklist()?.total ?? 0}`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_muted'))
              .backgroundColor($r('app.color.bg_surface'))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(999)
              .border({ width: 1, color: $r('app.color.border_subtle') })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 8 })
        .alignItems(VerticalAlign.Center)

        // 记事/待办切换 + 优先级/加急（v3.2.7）+ 截止时间 + 完成操作条
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
          Row({ space: 4 }) {
            Text(this.isNoteValue ? '记事' : '待办')
              .fontSize(11)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.isNoteValue ? $r('app.color.semantic_violet_text') : $r('app.color.brand_text'))
            Text(this.isNoteValue ? '· 转为待办' : '· 转为记事')
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
          }
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .backgroundColor(this.isNoteValue ? $r('app.color.semantic_violet_soft') : $r('app.color.bg_surface'))
          .borderRadius(999)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .margin({ right: 8, bottom: 6 })
          .onClick(() => {
            this.toggleNoteKind().catch(() => {});
          })

          if (!this.isNoteValue) {
            Text(`${this.getPriorityPillLabel()} ▾`)
              .fontSize(11)
              .fontWeight(this.priorityValue > 0 ? FontWeight.Medium : FontWeight.Regular)
              .fontColor(this.getPriorityTextColor(this.priorityValue))
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .backgroundColor(this.getPriorityBgColor(this.priorityValue))
              .borderRadius(999)
              .border({ width: 1, color: this.getPriorityBorderColor(this.priorityValue) })
              .margin({ right: 8, bottom: 6 })
              .onClick(() => {
                this.showPriorityPicker = !this.showPriorityPicker;
              })

            Text(this.urgentValue ? '急 · 已加急' : '+ 加急')
              .fontSize(11)
              .fontWeight(this.urgentValue ? FontWeight.Bold : FontWeight.Regular)
              .fontColor(this.urgentValue ? $r('app.color.semantic_danger_text') : $r('app.color.text_muted'))
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .backgroundColor(this.urgentValue ? $r('app.color.semantic_danger_soft') : $r('app.color.bg_surface'))
              .borderRadius(999)
              .border({
                width: 1,
                color: this.urgentValue ? $r('app.color.semantic_danger_border') : $r('app.color.border_subtle')
              })
              .margin({ right: 8, bottom: 6 })
              .onClick(() => {
                this.toggleUrgentFlag().catch(() => {});
              })
          }

          if (this.dueAtValue !== null) {
            Row({ space: 6 }) {
              Text(`截止 ${formatRelativeBusinessTime(this.dueAtValue)}`)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.isDueOverdue()
                  ? $r('app.color.semantic_danger_text')
                  : $r('app.color.brand_text'))
                .onClick(() => {
                  this.openDuePicker();
                })
              Text('×')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.isDueOverdue()
                  ? $r('app.color.semantic_danger_text')
                  : $r('app.color.text_muted'))
                .padding({ left: 2, right: 2 })
                .onClick(() => {
                  this.applyDueChange(null).catch(() => {});
                })
            }
            .padding({ left: 10, right: 8, top: 5, bottom: 5 })
            .backgroundColor(this.isDueOverdue()
              ? $r('app.color.semantic_danger_soft')
              : $r('app.color.brand_soft'))
            .borderRadius(999)
            .border({
              width: 1,
              color: this.isDueOverdue()
                ? $r('app.color.semantic_danger_border')
                : $r('app.color.brand_border')
            })
            .margin({ right: 8, bottom: 6 })
          } else {
            Text('+ 截止时间')
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(999)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .margin({ right: 8, bottom: 6 })
              .onClick(() => {
                this.openDuePicker();
              })
          }

          if (this.reminderTimeValue !== null && this.reminderTimeValue !== this.dueAtValue) {
            Text(`提醒 ${formatRelativeBusinessTime(this.reminderTimeValue)}`)
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(999)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .margin({ right: 8, bottom: 6 })
          }

          if (!this.isNewSticky && this.currentTaskId.length > 0) {
            Text(this.completedValue ? '已办 · 恢复' : '✓ 完成')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.completedValue
                ? $r('app.color.text_muted')
                : $r('app.color.semantic_success_text'))
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .backgroundColor(this.completedValue
                ? $r('app.color.bg_surface')
                : $r('app.color.semantic_success_soft'))
              .borderRadius(999)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .margin({ bottom: 6 })
              .onClick(() => {
                this.handleCompleteSticky().catch(() => {});
              })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 4 })

        if (!this.isNoteValue && this.showPriorityPicker) {
          Row({ space: 8 }) {
            Text('优先级')
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))

            ForEach(STICKY_PRIORITY_OPTIONS, (option: StickyPriorityOption) => {
              Text(this.priorityValue === option.value ? `${option.label} ✓` : option.label)
                .fontSize(11)
                .fontWeight(this.priorityValue === option.value ? FontWeight.Bold : FontWeight.Medium)
                .fontColor(option.value === 0
                  ? (this.priorityValue === 0 ? $r('app.color.text_title') : $r('app.color.text_muted'))
                  : this.getPriorityTextColor(option.value))
                .padding({ left: 11, right: 11, top: 5, bottom: 5 })
                .backgroundColor(option.value === 0
                  ? (this.priorityValue === 0 ? $r('app.color.bg_muted') : $r('app.color.bg_surface'))
                  : this.getPriorityBgColor(option.value))
                .borderRadius(999)
                .border({
                  width: this.priorityValue === option.value ? 1.5 : 1,
                  color: option.value === 0
                    ? (this.priorityValue === 0 ? $r('app.color.border_strong') : $r('app.color.border_subtle'))
                    : this.getPriorityBorderColor(option.value)
                })
                .onClick(() => {
                  this.applyPriorityChange(option.value).catch(() => {});
                })
            }, (option: StickyPriorityOption) => `${option.value}`)
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 8 })
          .alignItems(VerticalAlign.Center)
        }

        // 清单完成进度细条
        if (this.getChecklist() !== null) {
          Row() {
            Row()
              .width(this.getChecklistPercent())
              .height(3)
              .borderRadius(2)
              .backgroundColor(this.getTheme().accent)
          }
          .width('100%')
          .height(3)
          .backgroundColor($r('app.color.md_code_bg'))
          .margin({ bottom: 6 })
        }

        if (this.isEditing) {
          // 编辑态：标题输入 + Markdown 源码编辑 + 底部格式工具栏
          TextInput({ placeholder: '便签标题', text: this.titleInput })
            .width('100%')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .placeholderColor($r('app.color.text_faint'))
            .backgroundColor(Color.Transparent)
            .padding({ left: 16, right: 16, top: 4, bottom: 8 })
            .onChange((val: string) => {
              this.titleInput = val;
              this.dirty = true;
            })

          Divider()
            .color(this.getTheme().border)
            .margin({ left: 16, right: 16, bottom: 8 })

          TextArea({
            placeholder: '支持 Markdown：# 标题、**加粗**、- [ ] 清单、代码块与文字颜色…',
            text: this.contentInput,
            controller: this.contentController
          })
            .layoutWeight(1)
            .width('100%')
            .fontSize(15)
            .lineHeight(24)
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_faint'))
            .backgroundColor(Color.Transparent)
            .padding({ left: 16, right: 16, top: 4, bottom: 16 })
            .onTextSelectionChange((start: number, end: number) => {
              this.selectionStart = start;
              this.selectionEnd = end;
            })
            .onWillInsert((info: InsertValue): boolean => this.handleWillInsert(info))
            .onChange((val: string) => {
              if (val !== this.contentInput) {
                this.contentInput = val;
                this.dirty = true;
              }
            })

          MarkdownToolbar({
            bottomPadding: this.store.bottomAvoidVp,
            onAction: (action: MarkdownFormatAction) => {
              this.handleFormatAction(action);
            }
          })
        } else {
          // 预览/阅读态：完整 Markdown 渲染 + 可交互清单勾选 + 安全外链
          Scroll() {
            Column({ space: 12 }) {
              Text(this.titleInput.trim().length > 0 ? this.titleInput.trim() : '未命名便签')
                .fontSize(21)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
                .width('100%')
                .onClick(() => {
                  this.switchMode(true);
                })

              Divider()
                .color(this.getTheme().border)

              MarkdownRenderer({
                content: this.contentInput,
                compact: false,
                interactiveChecklist: true,
                accentColor: this.getTheme().accent,
                emptyPlaceholder: '点击上方「编辑」记录 Markdown 内容…',
                onToggleChecklist: (checklistIndex: number) => {
                  this.handleToggleChecklist(checklistIndex);
                },
                onOpenLink: (url: string) => {
                  this.openSafeExternalLink(url);
                }
              })

              // 底部空白点击区域，点击可快速进入编辑
              Row() {
                Text('点击此处或顶部「编辑」继续修改')
                  .fontSize(12)
                  .fontColor($r('app.color.text_faint'))
              }
              .width('100%')
              .padding({ top: 24, bottom: this.store.bottomAvoidVp + 32 })
              .justifyContent(FlexAlign.Center)
              .onClick(() => {
                this.switchMode(true);
              })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 6 })
            .alignItems(HorizontalAlign.Start)
            .justifyContent(FlexAlign.Start)
          }
          .layoutWeight(1)
          .width('100%')
          .align(Alignment.TopStart)
          .scrollBar(BarState.Off)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.getTheme().bg)
      .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
    .hideTitleBar(true)
  }
}
