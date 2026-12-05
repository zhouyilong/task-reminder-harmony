import {
  addDays,
  addMinutes,
  formatDateTime,
  formatRelativeBusinessTime,
  now,
  nowString,
  parseBusinessDateTime
} from '../../common/time';
import { TaskUpdatePatch } from '../../data/rdb/TaskDao';
import { TaskStatus } from '../../models/kinds';
import { SyncTaskRow } from '../../models/syncModels';
import { AppStore, RouteParamId } from '../../stores/AppStore';

@ComponentV2
export struct TaskDetailView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Require @Param taskId: string;
  @Local store: AppStore = AppStore.obtain();

  @Local description: string = '';
  @Local project: string = '';
  @Local tagsText: string = '';
  @Local priority: number = 0;
  @Local urgent: boolean = false;
  @Local reminderTime: string | null = null;
  @Local dueAt: string | null = null;
  @Local completed: boolean = false;
  @Local saving: boolean = false;

  aboutToAppear(): void {
    const row: SyncTaskRow | null = this.store.getTaskById(this.taskId);
    if (row !== null) {
      this.description = row.description;
      this.project = row.project;
      this.tagsText = row.tags;
      this.priority = row.priority;
      this.urgent = row.urgent;
      this.reminderTime = row.reminderTime;
      this.dueAt = row.dueAt;
      this.completed = row.status === TaskStatus.COMPLETED;
    }
  }

  private async handleSave(): Promise<void> {
    if (this.description.trim().length === 0) {
      this.store.showToast('待办标题不能为空');
      return;
    }
    this.saving = true;
    try {
      const patch: TaskUpdatePatch = {
        description: this.description.trim(),
        project: this.project,
        tags: this.tagsText,
        priority: this.priority,
        urgent: this.urgent,
        reminderTime: this.reminderTime,
        dueAt: this.dueAt,
        status: this.completed ? TaskStatus.COMPLETED : TaskStatus.PENDING,
        completedAt: this.completed ? nowString() : null
      };
      await this.store.updateTask(this.taskId, patch);
      this.store.showToast('已保存修改');
      this.navPathStack.pop();
    } finally {
      this.saving = false;
    }
  }

  private setReminderOffset(minutes: number): void {
    const dt = addMinutes(now(), minutes);
    dt.setSeconds(0, 0);
    const ts = formatDateTime(dt);
    this.reminderTime = ts;
    this.dueAt = ts;
  }

  private setReminderDay(dayOffset: number, hour: number): void {
    const dt = addDays(now(), dayOffset);
    dt.setHours(hour, 0, 0, 0);
    const ts = formatDateTime(dt);
    this.reminderTime = ts;
    this.dueAt = ts;
  }

  private openCustomTimePicker(): void {
    const currentText = this.reminderTime ?? this.dueAt;
    const parsed = currentText !== null ? parseBusinessDateTime(currentText) : null;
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
        const ts = formatDateTime(picked);
        this.reminderTime = ts;
        this.dueAt = ts;
      }
    };
    this.getUIContext().showDatePickerDialog(options);
  }

  build() {
    NavDestination() {
      Column() {
        // 顶部栏
        Row() {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .padding({ right: 12, top: 6, bottom: 6 })
            .onClick(() => {
              this.navPathStack.pop();
            })

          Text('待办详情')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)

          Text(this.saving ? '保存中' : '保存')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_primary'))
            .padding({ left: 12, top: 6, bottom: 6 })
            .onClick(() => {
              this.handleSave().catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        Scroll() {
          Column({ space: 14 }) {
            // 标题与状态
            Column({ space: 10 }) {
              Text('待办标题')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
              TextArea({ text: this.description, placeholder: '输入待办内容' })
                .height(84)
                .fontSize(15)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onChange((val: string) => {
                  this.description = val;
                })
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .alignItems(HorizontalAlign.Start)

            // 提醒时间与快捷推迟
            Column({ space: 10 }) {
              Row() {
                Text('提醒时间')
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_title'))
                Blank()
                Row({ space: 4 }) {
                  Text(this.reminderTime !== null ? formatRelativeBusinessTime(this.reminderTime) : '未设置')
                    .fontSize(13)
                    .fontColor(this.reminderTime !== null
                      ? $r('app.color.brand_text')
                      : $r('app.color.text_faint'))
                  Text('›')
                    .fontSize(15)
                    .fontColor($r('app.color.text_faint'))
                }
                .padding({ left: 8, top: 2, bottom: 2 })
                .onClick(() => {
                  this.openCustomTimePicker();
                })
              }
              .width('100%')

              Flex({ wrap: FlexWrap.Wrap }) {
                Button('自定义时间')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.brand_text'))
                  .backgroundColor($r('app.color.brand_soft'))
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => this.openCustomTimePicker())

                Button('15分钟后')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_muted'))
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => this.setReminderOffset(15))

                Button('1小时后')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_muted'))
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => this.setReminderOffset(60))

                Button('今天 18:00')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_muted'))
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => this.setReminderDay(0, 18))

                Button('明天 09:00')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_muted'))
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => this.setReminderDay(1, 9))

                if (this.reminderTime !== null) {
                  Button('清除时间')
                    .type(ButtonType.Capsule)
                    .height(30)
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .backgroundColor($r('app.color.semantic_danger_soft'))
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      this.reminderTime = null;
                      this.dueAt = null;
                    })
                }
              }
              .width('100%')
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })

            // 优先级、加急、项目与标签
            Column({ space: 12 }) {
              Row() {
                Text('已完成')
                  .fontSize(14)
                  .fontColor($r('app.color.text_title'))
                Blank()
                Toggle({ type: ToggleType.Switch, isOn: this.completed })
                  .selectedColor($r('app.color.semantic_success'))
                  .onChange((isOn: boolean) => {
                    this.completed = isOn;
                  })
              }
              .width('100%')

              Row() {
                Text('加急标记')
                  .fontSize(14)
                  .fontColor($r('app.color.text_title'))
                Blank()
                Toggle({ type: ToggleType.Switch, isOn: this.urgent })
                  .selectedColor($r('app.color.semantic_danger'))
                  .onChange((isOn: boolean) => {
                    this.urgent = isOn;
                  })
              }
              .width('100%')

              Row({ space: 8 }) {
                Text('优先级')
                  .fontSize(14)
                  .fontColor($r('app.color.text_title'))
                Blank()
                ForEach([0, 1, 2, 3], (level: number) => {
                  Text(level === 0 ? '无' : (level === 1 ? '低' : (level === 2 ? '中' : '高')))
                    .fontSize(12)
                    .fontColor(this.priority === level
                      ? $r('app.color.text_on_brand')
                      : $r('app.color.text_primary'))
                    .backgroundColor(this.priority === level
                      ? $r('app.color.brand_primary')
                      : $r('app.color.bg_muted'))
                    .padding({ left: 12, right: 12, top: 5, bottom: 5 })
                    .borderRadius(999)
                    .onClick(() => {
                      this.priority = level;
                    })
                }, (level: number) => `${level}`)
              }
              .width('100%')

              TextInput({ placeholder: '项目名（可选，如 鸿蒙版）', text: this.project })
                .height(42)
                .fontSize(14)
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onChange((val: string) => {
                  this.project = val;
                })

              TextInput({ placeholder: '标签（多个用英文逗号分隔，如 评审,后端）', text: this.tagsText })
                .height(42)
                .fontSize(14)
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onChange((val: string) => {
                  this.tagsText = val;
                })
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })

            // 关联便签入口与删除
            Row({ space: 12 }) {
              Button('编辑关联便签')
                .type(ButtonType.Capsule)
                .layoutWeight(1)
                .height(42)
                .fontSize(14)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .onClick(() => {
                  const param: RouteParamId = { id: this.taskId };
                  this.navPathStack.pushPathByName('StickyDetailPage', param);
                })

              Button('移入回收站')
                .type(ButtonType.Capsule)
                .layoutWeight(1)
                .height(42)
                .fontSize(14)
                .fontColor($r('app.color.semantic_danger_text'))
                .backgroundColor($r('app.color.semantic_danger_soft'))
                .onClick(() => {
                  this.store.deleteTask(this.taskId).then(() => {
                    this.navPathStack.pop();
                  }).catch(() => {});
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14, bottom: this.store.bottomAvoidVp + 24 })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
    }
    .hideTitleBar(true)
  }
}
