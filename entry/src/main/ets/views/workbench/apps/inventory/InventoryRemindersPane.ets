import { INVENTORY_SOON_DAYS } from '../../../../common/constants';
import {
  buildInventoryShoppingList,
  formatInventoryQuantity,
  inventoryReminderState,
  inventoryTodoKey,
  inventoryTodoTitle,
  todayYmd
} from '../../../../common/inventoryLogic';
import {
  pendingPurchaseItemIds,
  restockPurchaseCandidates,
  restockPurchaseDraft
} from '../../../../common/inventoryPurchaseLogic';
import { generateUuidV4 } from '../../../../common/time';
import {
  InventoryItem,
  InventoryPurchaseCreateRequest,
  InventoryReminderEntry,
  InventoryReminderGroups,
  InventoryTodoRequest
} from '../../../../models/inventoryModels';
import { InventoryPhotoThumb } from '../../../../components/InventoryComponents';
import { AppStore } from '../../../../stores/AppStore';
import { InventoryStore } from '../../../../stores/InventoryStore';

interface ReminderFilterTab {
  key: string;
  label: string;
  count: number;
}

@ComponentV2
export struct InventoryRemindersPane {
  @Event onOpenItem: (itemId: string) => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();
  @Local filter: string = 'all';
  @Local uncheckedLowStock: string[] = [];
  @Local busyId: string = '';

  private getGroups(): InventoryReminderGroups {
    return this.invStore.getReminderGroups();
  }

  private getTabs(): ReminderFilterTab[] {
    const g = this.getGroups();
    return [
      { key: 'all', label: '全部', count: this.invStore.getReminderCount() },
      { key: 'expire', label: '到期', count: g.expired.length + g.soon.length },
      { key: 'warranty', label: '保修', count: g.warranty.length },
      { key: 'lowstock', label: '库存不足', count: g.lowStock.length },
      { key: 'lent', label: '借出', count: g.lent.length }
    ];
  }

  private showGroup(kind: string): boolean {
    return this.filter === 'all' || this.filter === kind;
  }

  private selectedShoppingItems(): InventoryItem[] {
    return this.getGroups().lowStock
      .map<InventoryItem>((e: InventoryReminderEntry): InventoryItem => e.item)
      .filter((it: InventoryItem): boolean => !this.uncheckedLowStock.includes(it.id));
  }

  private toggleShoppingItem(id: string): void {
    if (this.uncheckedLowStock.includes(id)) {
      this.uncheckedLowStock = this.uncheckedLowStock.filter((s: string): boolean => s !== id);
    } else {
      this.uncheckedLowStock = this.uncheckedLowStock.concat(id);
    }
  }

  private async stepQty(item: InventoryItem, delta: number): Promise<void> {
    if (this.busyId.length > 0 || this.invStore.isReadonly()) {
      return;
    }
    this.busyId = item.id;
    try {
      const next = Math.max(0, Math.round((item.quantity + delta) * 100) / 100);
      await this.invStore.updateItem(item.id, { quantity: next });
    } catch (error) {
      this.appStore.showToast((error as Error).message || '修改数量失败');
    } finally {
      this.busyId = '';
    }
  }

  private async markReturned(item: InventoryItem): Promise<void> {
    if (this.busyId.length > 0 || this.invStore.isReadonly()) {
      return;
    }
    this.busyId = item.id;
    try {
      await this.invStore.updateItem(item.id, { status: 'stored' });
      this.appStore.showToast('已标记为归还');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '操作失败');
    } finally {
      this.busyId = '';
    }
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
      const result = await this.invStore.createTodo(req);
      this.appStore.showToast(result.created
        ? `已加入待办 · 截止 ${result.dueAt.slice(5, 16)}`
        : '这条之前已经加入过待办');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '加入待办失败');
    }
  }

  private async createShoppingListTodo(): Promise<void> {
    const listItems = this.selectedShoppingItems();
    if (listItems.length === 0) {
      return;
    }
    const today = todayYmd();
    const shopping = buildInventoryShoppingList(listItems, today);
    const idKey = listItems.map<string>((it: InventoryItem): string => it.id).sort().join(',').slice(0, 400);
    const req: InventoryTodoRequest = {
      itemId: idKey,
      kind: 'shopping',
      date: today,
      title: shopping.title,
      content: shopping.content
    };
    try {
      const result = await this.invStore.createTodo(req);
      this.appStore.showToast(result.created
        ? `已生成购物清单便签（${listItems.length} 项）`
        : '今天已经生成过同样的购物清单');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '生成购物清单失败');
    }
  }

  private async addItemToPurchase(item: InventoryItem): Promise<void> {
    if (this.busyId.length > 0 || this.invStore.isReadonly()) {
      return;
    }
    this.busyId = item.id;
    try {
      const draft = restockPurchaseDraft(item);
      const req: InventoryPurchaseCreateRequest = {
        id: generateUuidV4(),
        name: draft.name,
        itemId: draft.itemId ?? null,
        categoryId: draft.categoryId ?? null,
        quantity: draft.quantity,
        unit: draft.unit,
        estPrice: draft.estPrice ?? null,
        locationId: draft.locationId ?? null
      };
      await this.invStore.createPurchase(req);
      this.appStore.showToast(`已将「${item.name}」加入采购清单`);
    } catch (error) {
      this.appStore.showToast((error as Error).message || '加入采购清单失败');
    } finally {
      this.busyId = '';
    }
  }

  private async addAllMissingToPurchase(): Promise<void> {
    if (this.busyId.length > 0 || this.invStore.isReadonly()) {
      return;
    }
    const candidates = restockPurchaseCandidates(this.invStore.items, this.invStore.purchases);
    if (candidates.length === 0) {
      return;
    }
    this.busyId = '__batch__';
    let added = 0;
    try {
      for (const item of candidates) {
        const draft = restockPurchaseDraft(item);
        const req: InventoryPurchaseCreateRequest = {
          id: generateUuidV4(),
          name: draft.name,
          itemId: draft.itemId ?? null,
          categoryId: draft.categoryId ?? null,
          quantity: draft.quantity,
          unit: draft.unit,
          estPrice: draft.estPrice ?? null,
          locationId: draft.locationId ?? null
        };
        await this.invStore.createPurchase(req);
        added++;
      }
      this.appStore.showToast(`已将 ${added} 项加入采购清单`);
    } catch (error) {
      this.appStore.showToast((error as Error).message || '加入采购清单失败');
    } finally {
      this.busyId = '';
    }
  }

  private isInPurchaseList(itemId: string): boolean {
    return pendingPurchaseItemIds(this.invStore.purchases).has(itemId);
  }

  private getRestockCandidateCount(): number {
    return restockPurchaseCandidates(this.invStore.items, this.invStore.purchases).length;
  }

  private entrySubtitle(entry: InventoryReminderEntry): string {
    if (entry.kind === 'lent') {
      return `借给 ${entry.item.lentTo ?? ''}${entry.item.lentDue ? ` · 应还 ${entry.item.lentDue}` : ''}`;
    }
    if (entry.kind === 'lowstock') {
      return `${this.invStore.getLocationPath(entry.item.locationId)} · ≤ ${entry.item.minQuantity ?? 0} 提醒`;
    }
    return `${this.invStore.getCategoryName(entry.item.categoryId)} · ${this.invStore.getLocationPath(entry.item.locationId)}`;
  }

  @Builder
  private buildStandardRow(entry: InventoryReminderEntry, showReturn: boolean) {
    Row({ space: 10 }) {
      InventoryPhotoThumb({
        spaceId: this.invStore.currentSpaceId,
        sha256: entry.item.photos.length > 0 ? entry.item.photos[0].thumb : '',
        fallbackIcon: this.invStore.getCategoryById(entry.item.categoryId)?.icon ?? 'box',
        thumbWidth: 44,
        thumbHeight: 44,
        cornerRadius: 10
      })

      Column({ space: 3 }) {
        Text(entry.item.name)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.entrySubtitle(entry))
          .fontSize(11)
          .fontColor($r('app.color.text_muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(inventoryReminderState(entry))
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor((entry.days ?? 0) < 0
            ? $r('app.color.semantic_danger_text')
            : (entry.kind === 'lent' ? $r('app.color.semantic_violet_text') : $r('app.color.semantic_warning_text')))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Column({ space: 6 }) {
        if (showReturn && !this.invStore.isReadonly()) {
          Text('已归还')
            .fontSize(11)
            .fontColor($r('app.color.semantic_violet_text'))
            .backgroundColor($r('app.color.semantic_violet_soft'))
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .borderRadius(999)
            .onClick(() => {
              this.markReturned(entry.item);
            })
        }
        Text(this.invStore.isTodoDone(inventoryTodoKey(entry)) ? '已在待办' : '加入待办')
          .fontSize(11)
          .fontColor(this.invStore.isTodoDone(inventoryTodoKey(entry))
            ? $r('app.color.semantic_success_text')
            : $r('app.color.brand_text'))
          .backgroundColor(this.invStore.isTodoDone(inventoryTodoKey(entry))
            ? $r('app.color.semantic_success_soft')
            : $r('app.color.brand_soft'))
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(999)
          .onClick(() => {
            this.addTodo(entry);
          })
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .padding(10)
    .backgroundColor($r('app.color.bg_surface'))
    .borderRadius(12)
    .border({ width: 1, color: $r('app.color.border_subtle') })
    .onClick(() => {
      this.onOpenItem(entry.item.id);
    })
  }

  build() {
    Column() {
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.getTabs(), (tab: ReminderFilterTab) => {
            Text(`${tab.label} ${tab.count}`)
              .fontSize(12)
              .fontWeight(this.filter === tab.key ? FontWeight.Medium : FontWeight.Regular)
              .fontColor(this.filter === tab.key ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
              .backgroundColor(this.filter === tab.key ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
              .padding({ left: 11, right: 11, top: 6, bottom: 6 })
              .borderRadius(999)
              .border({
                width: 1,
                color: this.filter === tab.key ? $r('app.color.brand_primary') : $r('app.color.border_subtle')
              })
              .onClick(() => {
                this.filter = tab.key;
              })
          }, (tab: ReminderFilterTab) => `${tab.key}-${tab.count}`)
        }
        .padding({ left: 16, right: 16 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .padding({ top: 6, bottom: 10 })

      Scroll() {
        Column({ space: 14 }) {
          if (this.invStore.getReminderCount() === 0) {
            Column({ space: 6 }) {
              Text('没有需要处理的物品')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title'))
              Text('给物品填上到期日、保修、借出或库存提醒后，会集中显示在这里')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding({ top: 44, bottom: 44, left: 20, right: 20 })
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .alignItems(HorizontalAlign.Center)
          } else {
            // 已过期
            if (this.showGroup('expire') && this.getGroups().expired.length > 0) {
              Column({ space: 8 }) {
                Text(`已过期（${this.getGroups().expired.length}）`)
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .width('100%')
                ForEach(this.getGroups().expired, (entry: InventoryReminderEntry) => {
                  this.buildStandardRow(entry, false);
                }, (entry: InventoryReminderEntry) => `exp-${entry.item.id}-${entry.date ?? ''}-${this.invStore.todoDoneKeys.length}`)
              }
              .width('100%')
            }

            // 30 天内到期
            if (this.showGroup('expire') && this.getGroups().soon.length > 0) {
              Column({ space: 8 }) {
                Text(`${INVENTORY_SOON_DAYS} 天内到期（${this.getGroups().soon.length}）`)
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.semantic_warning_text'))
                  .width('100%')
                ForEach(this.getGroups().soon, (entry: InventoryReminderEntry) => {
                  this.buildStandardRow(entry, false);
                }, (entry: InventoryReminderEntry) => `soon-${entry.item.id}-${entry.date ?? ''}-${this.invStore.todoDoneKeys.length}`)
              }
              .width('100%')
            }

            // 保修将到期
            if (this.showGroup('warranty') && this.getGroups().warranty.length > 0) {
              Column({ space: 8 }) {
                Text(`保修将到期（${this.getGroups().warranty.length}）`)
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.brand_text'))
                  .width('100%')
                ForEach(this.getGroups().warranty, (entry: InventoryReminderEntry) => {
                  this.buildStandardRow(entry, false);
                }, (entry: InventoryReminderEntry) => `war-${entry.item.id}-${entry.date ?? ''}-${this.invStore.todoDoneKeys.length}`)
              }
              .width('100%')
            }

            // 库存不足
            if (this.showGroup('lowstock') && this.getGroups().lowStock.length > 0) {
              Column({ space: 8 }) {
                Row() {
                  Text(`库存不足（${this.getGroups().lowStock.length}）`)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.semantic_warning_text'))
                  Blank()
                  if (this.appStore.canUseInventoryPurchase) {
                    if (!this.invStore.isReadonly() && this.getRestockCandidateCount() > 0) {
                      Button(`全部加入采购（${this.getRestockCandidateCount()}）`)
                        .type(ButtonType.Capsule)
                        .height(30)
                        .fontSize(11)
                        .fontColor($r('app.color.text_on_brand'))
                        .backgroundColor($r('app.color.brand_primary'))
                        .enabled(this.busyId.length === 0)
                        .onClick(() => {
                          this.addAllMissingToPurchase().catch(() => {});
                        })
                    }
                  } else {
                    Button(`生成购物清单（${this.selectedShoppingItems().length}）`)
                      .type(ButtonType.Capsule)
                      .height(30)
                      .fontSize(11)
                      .fontColor($r('app.color.text_on_brand'))
                      .backgroundColor($r('app.color.brand_primary'))
                      .enabled(this.selectedShoppingItems().length > 0)
                      .onClick(() => {
                        this.createShoppingListTodo();
                      })
                  }
                }
                .width('100%')

                ForEach(this.getGroups().lowStock, (entry: InventoryReminderEntry) => {
                  Row({ space: 8 }) {
                    if (!this.appStore.canUseInventoryPurchase) {
                      Checkbox()
                        .select(!this.uncheckedLowStock.includes(entry.item.id))
                        .selectedColor($r('app.color.brand_primary'))
                        .width(18)
                        .height(18)
                        .onChange(() => {
                          this.toggleShoppingItem(entry.item.id);
                        })
                    }

                    Column({ space: 2 }) {
                      Text(entry.item.name)
                        .fontSize(14)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_title'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(this.entrySubtitle(entry))
                        .fontSize(11)
                        .fontColor($r('app.color.text_muted'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)
                    .onClick(() => {
                      this.onOpenItem(entry.item.id);
                    })

                    if (this.appStore.canUseInventoryPurchase) {
                      if (this.isInPurchaseList(entry.item.id)) {
                        Text('已在采购清单')
                          .fontSize(11)
                          .fontColor($r('app.color.semantic_success_text'))
                          .backgroundColor($r('app.color.semantic_success_soft'))
                          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                          .borderRadius(999)
                      } else if (!this.invStore.isReadonly()) {
                        Button('加入采购')
                          .type(ButtonType.Capsule)
                          .height(28)
                          .fontSize(11)
                          .fontColor($r('app.color.brand_text'))
                          .backgroundColor($r('app.color.brand_soft'))
                          .enabled(this.busyId.length === 0)
                          .onClick(() => {
                            this.addItemToPurchase(entry.item).catch(() => {});
                          })
                      }
                    }

                    Row({ space: 6 }) {
                      Button('−')
                        .type(ButtonType.Circle)
                        .width(28)
                        .height(28)
                        .fontSize(15)
                        .fontColor($r('app.color.text_primary'))
                        .backgroundColor($r('app.color.bg_muted'))
                        .enabled(!this.invStore.isReadonly() && entry.item.quantity > 0)
                        .onClick(() => {
                          this.stepQty(entry.item, -1);
                        })
                      Text(formatInventoryQuantity(entry.item.quantity))
                        .fontSize(13)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.semantic_warning_text'))
                      Button('+')
                        .type(ButtonType.Circle)
                        .width(28)
                        .height(28)
                        .fontSize(15)
                        .fontColor($r('app.color.text_on_brand'))
                        .backgroundColor($r('app.color.brand_primary'))
                        .enabled(!this.invStore.isReadonly())
                        .onClick(() => {
                          this.stepQty(entry.item, 1);
                        })
                    }
                  }
                  .width('100%')
                  .padding(10)
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(12)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                }, (entry: InventoryReminderEntry) => `low-${entry.item.id}-${entry.item.quantity}-${this.invStore.dataVersion}-${!this.uncheckedLowStock.includes(entry.item.id)}`)
              }
              .width('100%')
            }

            // 借出未还
            if (this.showGroup('lent') && this.getGroups().lent.length > 0) {
              Column({ space: 8 }) {
                Text(`借出未还（${this.getGroups().lent.length}）`)
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.semantic_violet_text'))
                  .width('100%')
                ForEach(this.getGroups().lent, (entry: InventoryReminderEntry) => {
                  this.buildStandardRow(entry, true);
                }, (entry: InventoryReminderEntry) => `lent-${entry.item.id}-${entry.date ?? ''}-${this.invStore.todoDoneKeys.length}`)
              }
              .width('100%')
            }

            Text('“加入待办”会写入你的个人待办（标签：物品，截止为当天 17:30），同一物品同一日期多端不会重复生成。')
              .fontSize(11)
              .lineHeight(16)
              .fontColor($r('app.color.text_faint'))
              .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 88 })
      }
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }
}
