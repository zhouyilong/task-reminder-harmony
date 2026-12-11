import {
  INVENTORY_INACTIVE_STATUSES,
  inventoryQuantityText,
  inventoryReminderState,
  inventoryTodoKey,
  inventoryTodoTitle,
  sortInventoryItems,
  todayYmd
} from '../../../../common/inventoryLogic';
import { formatChatTimestamp } from '../../../../common/time';
import {
  InventoryActivity,
  InventoryItem,
  InventoryReminderEntry,
  InventoryTodoRequest
} from '../../../../models/inventoryModels';
import { InventoryPhotoThumb } from '../../../../components/InventoryComponents';
import { AppStore } from '../../../../stores/AppStore';
import { InventoryStore } from '../../../../stores/InventoryStore';

@ComponentV2
export struct InventoryOverviewPane {
  @Event onOpenItem: (itemId: string) => void = () => {};
  @Event onJumpTab: (tab: string) => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();
  @Local recentActivities: InventoryActivity[] = [];

  aboutToAppear(): void {
    this.loadRecent();
  }

  @Monitor('invStore.currentSpaceId', 'invStore.dataVersion')
  onDataChange(): void {
    this.loadRecent();
  }

  private loadRecent(): void {
    if (!this.invStore.online || this.invStore.currentSpaceId.length === 0) {
      return;
    }
    const sid = this.invStore.currentSpaceId;
    this.invStore.loadActivities().then((page) => {
      if (this.invStore.currentSpaceId === sid) {
        this.recentActivities = page.items.slice(0, 8);
      }
    }).catch(() => {});
  }

  private activeItemCount(): number {
    return this.invStore.items.filter((it: InventoryItem): boolean =>
      !INVENTORY_INACTIVE_STATUSES.includes(it.status)).length;
  }

  private lentCount(): number {
    return this.invStore.items.filter((it: InventoryItem): boolean => it.status === 'lent').length;
  }

  private topReminders(): InventoryReminderEntry[] {
    const groups = this.invStore.getReminderGroups();
    const merged: InventoryReminderEntry[] = [];
    for (const e of groups.expired) {
      merged.push(e);
    }
    for (const e of groups.soon) {
      merged.push(e);
    }
    for (const e of groups.lent) {
      merged.push(e);
    }
    for (const e of groups.lowStock) {
      merged.push(e);
    }
    for (const e of groups.warranty) {
      merged.push(e);
    }
    return merged.slice(0, 5);
  }

  private recentAddedItems(): InventoryItem[] {
    const active = this.invStore.items.filter((it: InventoryItem): boolean =>
      !INVENTORY_INACTIVE_STATUSES.includes(it.status));
    return sortInventoryItems(active, 'created').slice(0, 8);
  }

  private async addTodo(entry: InventoryReminderEntry): Promise<void> {
    const req: InventoryTodoRequest = {
      itemId: entry.item.id,
      kind: entry.kind,
      date: entry.date ?? todayYmd(),
      title: inventoryTodoTitle(entry),
      content: `位置：${this.invStore.getLocationPath(entry.item.locationId)}`
    };
    try {
      const res = await this.invStore.createTodo(req);
      this.appStore.showToast(res.created ? `已加入待办 · 截止 ${res.dueAt.slice(5, 16)}` : '这条之前已经加入过待办');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '加入待办失败');
    }
  }

  @Builder
  private buildStatCard(label: string, value: number, accent: Resource, onTap: () => void) {
    Column({ space: 4 }) {
      Text(`${value}`)
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor(accent)
      Text(label)
        .fontSize(12)
        .fontColor($r('app.color.text_muted'))
    }
    .width('48%')
    .padding(14)
    .backgroundColor($r('app.color.bg_surface'))
    .borderRadius(14)
    .border({ width: 1, color: $r('app.color.border_subtle') })
    .alignItems(HorizontalAlign.Start)
    .margin({ bottom: 10 })
    .onClick(onTap)
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        // 2x2 统计卡片
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          this.buildStatCard('在管物品', this.activeItemCount(), $r('app.color.brand_primary'), () => {
            this.onJumpTab('browse');
          });
          this.buildStatCard('收纳位置', this.invStore.locations.length, $r('app.color.semantic_success'), () => {
            this.onJumpTab('browse');
          });
          this.buildStatCard('需关注提醒', this.invStore.getReminderCount(), $r('app.color.semantic_warning'), () => {
            this.onJumpTab('reminders');
          });
          this.buildStatCard('借出未还', this.lentCount(), $r('app.color.semantic_violet'), () => {
            this.onJumpTab('reminders');
          });
        }
        .width('100%')

        // 需关注
        Column({ space: 8 }) {
          Row() {
            Text('需关注')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Blank()
            if (this.invStore.getReminderCount() > 0) {
              Text('查看全部 ›')
                .fontSize(12)
                .fontColor($r('app.color.brand_text'))
                .onClick(() => {
                  this.onJumpTab('reminders');
                })
            }
          }
          .width('100%')

          if (this.topReminders().length === 0) {
            Text('暂无到期、低库存或借出提醒')
              .fontSize(13)
              .fontColor($r('app.color.text_faint'))
              .width('100%')
              .padding(16)
              .textAlign(TextAlign.Center)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(14)
              .border({ width: 1, color: $r('app.color.border_subtle') })
          } else {
            Column({ space: 8 }) {
              ForEach(this.topReminders(), (entry: InventoryReminderEntry) => {
                Row({ space: 10 }) {
                  InventoryPhotoThumb({
                    spaceId: this.invStore.currentSpaceId,
                    sha256: entry.item.photos.length > 0 ? entry.item.photos[0].thumb : '',
                    fallbackIcon: this.invStore.getCategoryById(entry.item.categoryId)?.icon ?? 'box',
                    thumbWidth: 42,
                    thumbHeight: 42,
                    cornerRadius: 10
                  })
                  Column({ space: 2 }) {
                    Text(entry.item.name)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(`${inventoryReminderState(entry)} · ${this.invStore.getLocationPath(entry.item.locationId)}`)
                      .fontSize(11)
                      .fontColor((entry.days ?? 0) < 0
                        ? $r('app.color.semantic_danger_text')
                        : $r('app.color.semantic_warning_text'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Text(this.invStore.isTodoDone(inventoryTodoKey(entry)) ? '已加待办' : '加待办')
                    .fontSize(11)
                    .fontColor(this.invStore.isTodoDone(inventoryTodoKey(entry))
                      ? $r('app.color.semantic_success_text')
                      : $r('app.color.brand_text'))
                    .backgroundColor(this.invStore.isTodoDone(inventoryTodoKey(entry))
                      ? $r('app.color.semantic_success_soft')
                      : $r('app.color.brand_soft'))
                    .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                    .borderRadius(999)
                    .onClick(() => {
                      this.addTodo(entry);
                    })
                }
                .width('100%')
                .padding(10)
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onClick(() => {
                  this.onOpenItem(entry.item.id);
                })
              }, (entry: InventoryReminderEntry) => `${entry.item.id}-${entry.kind}-${entry.date ?? ''}`)
            }
            .width('100%')
          }
        }
        .width('100%')

        // 最近添加
        if (this.recentAddedItems().length > 0) {
          Column({ space: 8 }) {
            Row() {
              Text('最近添加')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
              Blank()
              Text('全部物品 ›')
                .fontSize(12)
                .fontColor($r('app.color.brand_text'))
                .onClick(() => {
                  this.onJumpTab('browse');
                })
            }
            .width('100%')

            Scroll() {
              Row({ space: 10 }) {
                ForEach(this.recentAddedItems(), (item: InventoryItem) => {
                  Column({ space: 6 }) {
                    InventoryPhotoThumb({
                      spaceId: this.invStore.currentSpaceId,
                      sha256: item.photos.length > 0 ? item.photos[0].thumb : '',
                      fallbackIcon: this.invStore.getCategoryById(item.categoryId)?.icon ?? 'box',
                      thumbWidth: 112,
                      thumbHeight: 86,
                      cornerRadius: 10
                    })
                    Text(item.name)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    Text(`${inventoryQuantityText(item)} · ${this.invStore.getLocationPath(item.locationId)}`)
                      .fontSize(11)
                      .fontColor($r('app.color.text_muted'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                  }
                  .width(124)
                  .padding(6)
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(12)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onClick(() => {
                    this.onOpenItem(item.id);
                  })
                }, (item: InventoryItem) => `${item.id}-${item.seq}`)
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
          }
          .width('100%')
        }

        // 最近动态
        Column({ space: 8 }) {
          Row() {
            Text('最近动态')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Blank()
            Text('更多 ›')
              .fontSize(12)
              .fontColor($r('app.color.brand_text'))
              .onClick(() => {
                this.onJumpTab('activity');
              })
          }
          .width('100%')

          if (this.recentActivities.length === 0) {
            Text('暂无操作动态')
              .fontSize(13)
              .fontColor($r('app.color.text_faint'))
              .width('100%')
              .padding(16)
              .textAlign(TextAlign.Center)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(14)
              .border({ width: 1, color: $r('app.color.border_subtle') })
          } else {
            Column({ space: 8 }) {
              ForEach(this.recentActivities, (act: InventoryActivity) => {
                Column({ space: 3 }) {
                  Row() {
                    Text(`${act.actorName} · ${act.targetName}`)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                    Text(formatChatTimestamp(act.createdAt))
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                  }
                  .width('100%')
                  if (act.summary.length > 0) {
                    Text(act.summary)
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                      .width('100%')
                  }
                }
                .width('100%')
                .padding(11)
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onClick(() => {
                  if (act.targetType === 'item' && act.targetId !== null) {
                    this.onOpenItem(act.targetId);
                  }
                })
              }, (act: InventoryActivity) => `${act.id}`)
            }
            .width('100%')
          }
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 88 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.TopStart)
    .scrollBar(BarState.Off)
  }
}
