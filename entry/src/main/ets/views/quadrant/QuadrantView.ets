import { tagsFromDb } from '../../common/normalize';
import {
  filterTasksForQuadrant, groupTasksByQuadrant, QuadrantDef, QuadrantKey, QUADRANTS
} from '../../common/quadrant';
import { TaskItemCard } from '../../components/TaskItemCard';
import { TaskStatus } from '../../models/kinds';
import { isTodoTask, SyncTaskRow } from '../../models/syncModels';
import { AppStore, RouteParamId } from '../../stores/AppStore';

interface QuadrantTheme {
  accent: Resource;
  soft: Resource;
  border: Resource;
  text: Resource;
}

@ComponentV2
export struct QuadrantView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();

  @Local keyword: string = '';
  @Local selectedProject: string = '';
  @Local selectedTag: string = '';
  @Local focusQuadrant: QuadrantKey | '' = '';
  @Local addingQuadrant: QuadrantKey | '' = '';
  @Local draftTitle: string = '';
  @Local submitting: boolean = false;
  @Local movingTask: SyncTaskRow | null = null;

  private getQuadrantTheme(key: QuadrantKey): QuadrantTheme {
    if (key === 'do') {
      return {
        accent: $r('app.color.semantic_danger'),
        soft: $r('app.color.semantic_danger_soft'),
        border: $r('app.color.semantic_danger_border'),
        text: $r('app.color.semantic_danger_text')
      };
    }
    if (key === 'plan') {
      return {
        accent: $r('app.color.brand_primary'),
        soft: $r('app.color.brand_soft'),
        border: $r('app.color.brand_border'),
        text: $r('app.color.brand_text')
      };
    }
    if (key === 'delegate') {
      return {
        accent: $r('app.color.semantic_warning'),
        soft: $r('app.color.semantic_warning_soft'),
        border: $r('app.color.semantic_warning_border'),
        text: $r('app.color.semantic_warning_text')
      };
    }
    return {
      accent: $r('app.color.text_faint'),
      soft: $r('app.color.bg_muted'),
      border: $r('app.color.border_strong'),
      text: $r('app.color.text_muted')
    };
  }

  private getAvailableProjects(): string[] {
    const projects = new Set<string>();
    for (let i = 0; i < this.store.tasks.length; i++) {
      const task = this.store.tasks[i];
      if (task.project.length > 0 && task.deletedAt === null && task.status !== TaskStatus.COMPLETED && isTodoTask(task)) {
        projects.add(task.project);
      }
    }
    return Array.from(projects).slice(0, 8);
  }

  private getAvailableTags(): string[] {
    const tags = new Set<string>();
    for (let i = 0; i < this.store.tasks.length; i++) {
      const task = this.store.tasks[i];
      if (task.deletedAt !== null || task.status === TaskStatus.COMPLETED || !isTodoTask(task)) {
        continue;
      }
      const parsed = tagsFromDb(task.tags);
      for (let j = 0; j < parsed.length; j++) {
        tags.add(parsed[j]);
      }
    }
    return Array.from(tags).slice(0, 10);
  }

  private getFilteredTasks(): SyncTaskRow[] {
    return filterTasksForQuadrant(this.store.tasks, this.keyword, this.selectedTag, this.selectedProject);
  }

  private getGroupedTasks(): Map<QuadrantKey, SyncTaskRow[]> {
    return groupTasksByQuadrant(this.getFilteredTasks());
  }

  private getAllQuadrants(): QuadrantDef[] {
    return QUADRANTS.slice();
  }

  private getVisibleQuadrants(): QuadrantDef[] {
    const result: QuadrantDef[] = [];
    for (let i = 0; i < QUADRANTS.length; i++) {
      const def = QUADRANTS[i];
      if (this.focusQuadrant === '' || this.focusQuadrant === def.key) {
        result.push(def);
      }
    }
    return result;
  }

  private getCountFor(groups: Map<QuadrantKey, SyncTaskRow[]>, key: QuadrantKey): number {
    const items = groups.get(key);
    return items !== undefined ? items.length : 0;
  }

  private getItemsFor(groups: Map<QuadrantKey, SyncTaskRow[]>, key: QuadrantKey): SyncTaskRow[] {
    const items = groups.get(key);
    return items !== undefined ? items : [];
  }

  private toggleFocusQuadrant(key: QuadrantKey): void {
    this.focusQuadrant = this.focusQuadrant === key ? '' : key;
  }

  private async submitQuickAdd(key: QuadrantKey): Promise<void> {
    const text = this.draftTitle.trim();
    if (text.length === 0 || this.submitting) {
      return;
    }
    this.submitting = true;
    try {
      await this.store.createQuadrantTask(key, text);
      this.draftTitle = '';
      this.addingQuadrant = '';
      this.store.showToast('已添加到象限');
    } catch (error) {
      this.store.showToast((error as Error).message.length > 0 ? (error as Error).message : '添加失败');
    } finally {
      this.submitting = false;
    }
  }

  private async handleMoveTo(target: QuadrantKey): Promise<void> {
    const task = this.movingTask;
    this.movingTask = null;
    if (task === null) {
      return;
    }
    try {
      const moved = await this.store.moveTaskQuadrant(task, target);
      if (moved) {
        const def = QUADRANTS.find((item: QuadrantDef): boolean => item.key === target);
        this.store.showToast(def !== undefined ? `已移至「${def.title}」` : '已移动象限');
      }
    } catch (error) {
      this.store.showToast('移动失败');
    }
  }

  @Builder
  private buildOverviewCell(def: QuadrantDef, count: number) {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        Circle()
          .width(8)
          .height(8)
          .fill(this.getQuadrantTheme(def.key).accent)
        Text(def.title)
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.focusQuadrant === def.key
            ? this.getQuadrantTheme(def.key).text
            : $r('app.color.text_title'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${count}`)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.getQuadrantTheme(def.key).text)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(def.hint)
        .fontSize(11)
        .fontColor($r('app.color.text_muted'))
        .width('100%')
    }
    .layoutWeight(1)
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor(this.focusQuadrant === def.key
      ? this.getQuadrantTheme(def.key).soft
      : $r('app.color.bg_surface'))
    .borderRadius(14)
    .border({
      width: this.focusQuadrant === def.key ? 1.5 : 1,
      color: this.focusQuadrant === def.key
        ? this.getQuadrantTheme(def.key).border
        : $r('app.color.border_subtle')
    })
    .onClick(() => {
      this.toggleFocusQuadrant(def.key);
    })
  }

  @Builder
  private buildFilterPill(label: string, active: boolean, onTap: () => void) {
    Text(label)
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor(active ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
      .backgroundColor(active ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
      .padding({ left: 11, right: 11, top: 5, bottom: 5 })
      .borderRadius(999)
      .border({
        width: 1,
        color: active ? $r('app.color.brand_primary') : $r('app.color.border_subtle')
      })
      .onClick(() => {
        onTap();
      })
  }

  @Builder
  private buildMoveOverlay() {
    if (this.movingTask !== null) {
      Stack({ alignContent: Alignment.Bottom }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.overlay_scrim'))
          .onClick(() => {
            this.movingTask = null;
          })

        Column({ space: 10 }) {
          Row() {
            Column({ space: 2 }) {
              Text('移动到象限')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
              Text(this.movingTask.description.length > 0 ? this.movingTask.description : '未命名待办')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            Text('取消')
              .fontSize(14)
              .fontColor($r('app.color.text_muted'))
              .padding({ left: 10, top: 6, bottom: 6 })
              .onClick(() => {
                this.movingTask = null;
              })
          }
          .width('100%')

          ForEach(this.getAllQuadrants(), (def: QuadrantDef) => {
            Row({ space: 10 }) {
              Circle()
                .width(10)
                .height(10)
                .fill(this.getQuadrantTheme(def.key).accent)

              Column({ space: 2 }) {
                Text(def.title)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_title'))
                Text(`${def.hint} · ${def.important ? '重要' : '不重要'} / ${def.urgent ? '加急' : '不加急'}`)
                  .fontSize(11)
                  .fontColor($r('app.color.text_muted'))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Text('移入')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.getQuadrantTheme(def.key).text)
                .backgroundColor(this.getQuadrantTheme(def.key).soft)
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(999)
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 12, bottom: 12 })
            .backgroundColor($r('app.color.bg_muted'))
            .borderRadius(14)
            .onClick(() => {
              this.handleMoveTo(def.key).catch(() => {});
            })
          }, (def: QuadrantDef) => def.key)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 18, bottom: this.store.bottomAvoidVp + 18 })
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius({ topLeft: 22, topRight: 22 })
        .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
      }
      .width('100%')
      .height('100%')
    }
  }

  build() {
    NavDestination() {
      Stack() {
        Column() {
          // 顶部导航栏
          Row({ space: 8 }) {
            Text('‹ 返回')
              .fontSize(15)
              .fontColor($r('app.color.brand_primary'))
              .padding({ right: 8, top: 6, bottom: 6 })
              .onClick(() => {
                this.navPathStack.pop();
              })

            Text('四象限')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
              .layoutWeight(1)
              .textAlign(TextAlign.Center)

            Text(this.focusQuadrant === '' ? `${this.getFilteredTasks().length} 项` : '查看全部')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.focusQuadrant === '' ? $r('app.color.text_muted') : $r('app.color.brand_primary'))
              .padding({ left: 8, top: 6, bottom: 6 })
              .onClick(() => {
                this.focusQuadrant = '';
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })
          .backgroundColor($r('app.color.bg_base'))
          .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

          Scroll() {
            Column({ space: 14 }) {
              // 搜索与筛选
              Column({ space: 8 }) {
                TextInput({ text: this.keyword, placeholder: '搜索待办、#标签 或 @项目…' })
                  .height(38)
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                  .placeholderColor($r('app.color.text_faint'))
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(12)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onChange((val: string) => {
                    this.keyword = val;
                  })

                if (this.getAvailableProjects().length > 0 || this.getAvailableTags().length > 0) {
                  Scroll() {
                    Row({ space: 6 }) {
                      if (this.selectedProject.length > 0 || this.selectedTag.length > 0) {
                        this.buildFilterPill('清除筛选', false, () => {
                          this.selectedProject = '';
                          this.selectedTag = '';
                        });
                      }
                      ForEach(this.getAvailableProjects(), (proj: string) => {
                        this.buildFilterPill(`@${proj}`, this.selectedProject === proj, () => {
                          this.selectedProject = this.selectedProject === proj ? '' : proj;
                        });
                      }, (proj: string) => `p:${proj}`)
                      ForEach(this.getAvailableTags(), (tag: string) => {
                        this.buildFilterPill(`#${tag}`, this.selectedTag === tag, () => {
                          this.selectedTag = this.selectedTag === tag ? '' : tag;
                        });
                      }, (tag: string) => `t:${tag}`)
                    }
                  }
                  .scrollable(ScrollDirection.Horizontal)
                  .scrollBar(BarState.Off)
                  .width('100%')
                }
              }
              .width('100%')

              // 2x2 象限概览切换卡
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  this.buildOverviewCell(QUADRANTS[0], this.getCountFor(this.getGroupedTasks(), 'do'));
                  this.buildOverviewCell(QUADRANTS[1], this.getCountFor(this.getGroupedTasks(), 'plan'));
                }
                .width('100%')

                Row({ space: 8 }) {
                  this.buildOverviewCell(QUADRANTS[2], this.getCountFor(this.getGroupedTasks(), 'delegate'));
                  this.buildOverviewCell(QUADRANTS[3], this.getCountFor(this.getGroupedTasks(), 'later'));
                }
                .width('100%')
              }
              .width('100%')

              // 四象限分组清单
              ForEach(this.getVisibleQuadrants(), (def: QuadrantDef) => {
                Column({ space: 10 }) {
                  Row({ space: 8 }) {
                    Circle()
                      .width(9)
                      .height(9)
                      .fill(this.getQuadrantTheme(def.key).accent)

                    Text(def.title)
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.text_title'))

                    Text(`${this.getCountFor(this.getGroupedTasks(), def.key)}`)
                      .fontSize(12)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.getQuadrantTheme(def.key).text)
                      .backgroundColor(this.getQuadrantTheme(def.key).soft)
                      .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                      .borderRadius(999)

                    Text(def.hint)
                      .fontSize(12)
                      .fontColor($r('app.color.text_faint'))

                    Blank()

                    Text(this.addingQuadrant === def.key ? '收起' : '+ 添加')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.brand_text'))
                      .backgroundColor($r('app.color.brand_soft'))
                      .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                      .borderRadius(999)
                      .onClick(() => {
                        if (this.addingQuadrant === def.key) {
                          this.addingQuadrant = '';
                          this.draftTitle = '';
                        } else {
                          this.addingQuadrant = def.key;
                          this.draftTitle = '';
                        }
                      })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  if (this.addingQuadrant === def.key) {
                    Row({ space: 8 }) {
                      TextInput({ text: this.draftTitle, placeholder: `添加到「${def.title}」…` })
                        .layoutWeight(1)
                        .height(38)
                        .fontSize(14)
                        .fontColor($r('app.color.text_primary'))
                        .placeholderColor($r('app.color.text_faint'))
                        .backgroundColor($r('app.color.bg_input'))
                        .borderRadius(10)
                        .border({ width: 1, color: $r('app.color.border_subtle') })
                        .onChange((val: string) => {
                          this.draftTitle = val;
                        })
                        .onSubmit(() => {
                          this.submitQuickAdd(def.key).catch(() => {});
                        })

                      Button(this.submitting ? '保存中' : '确定')
                        .type(ButtonType.Capsule)
                        .height(36)
                        .fontSize(13)
                        .fontColor($r('app.color.text_on_brand'))
                        .backgroundColor($r('app.color.brand_primary'))
                        .onClick(() => {
                          this.submitQuickAdd(def.key).catch(() => {});
                        })
                    }
                    .width('100%')
                  }

                  if (this.getCountFor(this.getGroupedTasks(), def.key) === 0) {
                    Text('该象限暂无待办')
                      .fontSize(12)
                      .fontColor($r('app.color.text_faint'))
                      .width('100%')
                      .padding({ top: 8, bottom: 6 })
                      .textAlign(TextAlign.Center)
                  } else {
                    Column({ space: 8 }) {
                      ForEach(this.getItemsFor(this.getGroupedTasks(), def.key), (task: SyncTaskRow) => {
                        Column({ space: 6 }) {
                          TaskItemCard({
                            task: task,
                            focusSeconds: this.store.getTaskFocusSeconds(task.id),
                            onToggleComplete: (t: SyncTaskRow) => {
                              this.store.toggleTaskComplete(t).catch(() => {});
                            },
                            onOpenDetail: (t: SyncTaskRow) => {
                              const param: RouteParamId = { id: t.id };
                              this.navPathStack.pushPathByName('TaskDetailPage', param);
                            }
                          })

                          Row() {
                            Blank()
                            Text('移动象限 ›')
                              .fontSize(11)
                              .fontWeight(FontWeight.Medium)
                              .fontColor($r('app.color.text_muted'))
                              .backgroundColor($r('app.color.bg_surface'))
                              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                              .borderRadius(999)
                              .border({ width: 1, color: $r('app.color.border_subtle') })
                              .onClick(() => {
                                this.movingTask = task;
                              })
                          }
                          .width('100%')
                          .padding({ right: 4 })
                        }
                        .width('100%')
                      }, (task: SyncTaskRow) =>
                        `${task.id}:${task.updatedAt ?? ''}:${task.priority}:${task.urgent}:${this.store.getTaskFocusSeconds(task.id)}`)
                    }
                    .width('100%')
                  }
                }
                .width('100%')
                .padding(14)
                .backgroundColor($r('app.color.bg_base'))
                .borderRadius(16)
                .border({ width: 1, color: $r('app.color.border_subtle') })
              }, (def: QuadrantDef) => `${def.key}:${this.focusQuadrant}`)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 12, bottom: this.store.bottomAvoidVp + 24 })
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.bg_canvas'))

        this.buildMoveOverlay()
      }
      .width('100%')
      .height('100%')
    }
    .hideTitleBar(true)
  }
}
