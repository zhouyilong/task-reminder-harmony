import {
  daysBetweenYmd,
  formatInventoryQuantity,
  inventoryQuantityText,
  inventoryStatusLabel,
  inventoryTodoTitle,
  isInventoryLowStock,
  todayYmd
} from '../../../../common/inventoryLogic';
import {
  formatPurchaseMoney,
  itemPurchaseAverageUnitPrice,
  itemPurchaseHistory,
  pendingPurchaseItemIds,
  purchaseUnitPrice,
  restockPurchaseDraft
} from '../../../../common/inventoryPurchaseLogic';
import { formatChatTimestamp, generateUuidV4 } from '../../../../common/time';
import {
  InventoryActivity,
  InventoryItem,
  InventoryItemCreateRequest,
  InventoryPhoto,
  InventoryPurchase,
  InventoryPurchaseCreateRequest,
  InventoryReminderEntry,
  InventorySpace,
  InventoryTodoRequest,
  InventoryTransferItemsRequest
} from '../../../../models/inventoryModels';
import {
  InventoryPhotoThumb,
  InventorySvgIcon,
  INVENTORY_UI_ICON_PATHS
} from '../../../../components/InventoryComponents';
import { AppStore } from '../../../../stores/AppStore';
import { InventoryStore } from '../../../../stores/InventoryStore';
import { InventoryLocationPickerSheet } from './InventoryPickers';

@ComponentV2
export struct InventoryItemDetailSheet {
  @Require @Param itemId: string;
  @Event onClose: () => void = () => {};
  @Event onEdit: (item: InventoryItem) => void = () => {};
  @Event onPreviewPhotos: (photos: InventoryPhoto[], index: number) => void = () => {};
  @Event onJumpLocation: (locationId: string | null) => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();
  @Local activities: InventoryActivity[] = [];
  @Local loadingHistory: boolean = false;
  @Local showMovePicker: boolean = false;
  @Local showTransferPanel: boolean = false;
  @Local busy: boolean = false;

  aboutToAppear(): void {
    this.loadHistory();
  }

  @Monitor('itemId', 'invStore.dataVersion')
  onDataChanged(): void {
    this.loadHistory();
  }

  private getItem(): InventoryItem | null {
    return this.invStore.items.find((it: InventoryItem): boolean => it.id === this.itemId) ?? null;
  }

  private loadHistory(): void {
    if (!this.invStore.online || this.itemId.length === 0) {
      return;
    }
    this.loadingHistory = true;
    const target = this.itemId;
    this.invStore.loadActivities({ targetId: target }).then((page) => {
      if (this.itemId === target) {
        this.activities = page.items;
      }
    }).catch(() => {}).finally(() => {
      if (this.itemId === target) {
        this.loadingHistory = false;
      }
    });
  }

  private async stepQuantity(item: InventoryItem, delta: number): Promise<void> {
    if (this.busy || this.invStore.isReadonly()) {
      return;
    }
    const next = Math.max(0, Math.round((item.quantity + delta) * 100) / 100);
    this.busy = true;
    try {
      await this.invStore.updateItem(item.id, { quantity: next });
    } catch (error) {
      this.appStore.showToast((error as Error).message || '修改数量失败');
    } finally {
      this.busy = false;
    }
  }

  private async moveItem(locationId: string | null): Promise<void> {
    const item = this.getItem();
    if (item === null || this.invStore.isReadonly()) {
      return;
    }
    try {
      await this.invStore.updateItem(item.id, { locationId: locationId });
      this.appStore.showToast('已更新位置');
      this.loadHistory();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '移动失败');
    }
  }

  private async markReturned(item: InventoryItem): Promise<void> {
    if (this.busy || this.invStore.isReadonly()) {
      return;
    }
    this.busy = true;
    try {
      await this.invStore.updateItem(item.id, { status: 'stored' });
      this.appStore.showToast('已标记为归还');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '操作失败');
    } finally {
      this.busy = false;
    }
  }

  private async duplicateItem(item: InventoryItem): Promise<void> {
    if (this.busy || this.invStore.isReadonly()) {
      return;
    }
    this.busy = true;
    try {
      const req: InventoryItemCreateRequest = {
        id: generateUuidV4(),
        name: `${item.name}（副本）`.slice(0, 40),
        locationId: item.locationId,
        categoryId: item.categoryId,
        quantity: item.quantity,
        unit: item.unit,
        minQuantity: item.minQuantity,
        ownerUserId: item.ownerUserId,
        status: item.status === 'lent' ? 'stored' : item.status,
        tags: item.tags.slice(),
        purchaseDate: item.purchaseDate,
        price: item.price,
        expireDate: item.expireDate,
        warrantyUntil: item.warrantyUntil,
        note: item.note,
        photos: item.photos.slice()
      };
      await this.invStore.createItem(req);
      this.appStore.showToast('已复制一份');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '复制失败');
    } finally {
      this.busy = false;
    }
  }

  private async transferToSpace(targetSpace: InventorySpace): Promise<void> {
    const item = this.getItem();
    if (item === null || this.busy || this.invStore.isReadonly()) {
      return;
    }
    this.busy = true;
    try {
      const req: InventoryTransferItemsRequest = {
        ids: [item.id],
        targetSpaceId: targetSpace.id,
        targetLocationId: null
      };
      await this.invStore.transferItems(req);
      this.appStore.showToast(`已移至「${targetSpace.name}」的未放置区`);
      this.showTransferPanel = false;
      this.onClose();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '跨空间移动失败');
    } finally {
      this.busy = false;
    }
  }

  private async deleteItem(item: InventoryItem): Promise<void> {
    if (this.busy || this.invStore.isReadonly()) {
      return;
    }
    this.busy = true;
    try {
      await this.invStore.deleteItems([item.id]);
      this.appStore.showToast('已移入回收站');
      this.onClose();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '删除失败');
    } finally {
      this.busy = false;
    }
  }

  private buildPrimaryReminder(item: InventoryItem): InventoryReminderEntry | null {
    const today = todayYmd();
    if (item.expireDate !== null) {
      return { item: item, kind: 'expire', date: item.expireDate, days: daysBetweenYmd(today, item.expireDate) };
    }
    if (item.status === 'lent') {
      return {
        item: item,
        kind: 'lent',
        date: item.lentDue,
        days: item.lentDue !== null ? daysBetweenYmd(today, item.lentDue) : null
      };
    }
    if (item.warrantyUntil !== null) {
      return { item: item, kind: 'warranty', date: item.warrantyUntil, days: daysBetweenYmd(today, item.warrantyUntil) };
    }
    if (isInventoryLowStock(item)) {
      return { item: item, kind: 'lowstock', date: null, days: null };
    }
    return null;
  }

  private async addItemTodo(item: InventoryItem): Promise<void> {
    const entry = this.buildPrimaryReminder(item);
    const today = todayYmd();
    const request: InventoryTodoRequest = entry !== null
      ? {
        itemId: item.id,
        kind: entry.kind,
        date: entry.date ?? today,
        title: inventoryTodoTitle(entry),
        content: `位置：${this.invStore.getLocationPath(item.locationId)}`
      }
      : {
        itemId: item.id,
        kind: 'lowstock',
        date: today,
        title: `[物品] ${item.name}`,
        content: `位置：${this.invStore.getLocationPath(item.locationId)}`
      };
    try {
      const result = await this.invStore.createTodo(request);
      this.appStore.showToast(result.created
        ? `已加入待办 · 截止 ${result.dueAt.slice(5, 16)}`
        : '这条之前已经加入过待办');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '加入待办失败');
    }
  }

  private otherSpaces(): InventorySpace[] {
    return this.invStore.spaces.filter((s: InventorySpace): boolean => s.id !== this.invStore.currentSpaceId);
  }

  private isInPurchaseList(itemId: string): boolean {
    return pendingPurchaseItemIds(this.invStore.purchases).has(itemId);
  }

  private getPurchaseHistory(itemId: string): InventoryPurchase[] {
    return itemPurchaseHistory(this.invStore.purchases, itemId);
  }

  private async addToPurchase(item: InventoryItem): Promise<void> {
    if (this.busy || this.invStore.isReadonly()) {
      return;
    }
    this.busy = true;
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
      this.busy = false;
    }
  }

  @Builder
  private buildMetaCell(label: string, value: string, highlight: boolean = false) {
    Column({ space: 3 }) {
      Text(label)
        .fontSize(11)
        .fontColor($r('app.color.text_faint'))
      Text(value)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(highlight ? $r('app.color.semantic_danger_text') : $r('app.color.text_title'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('48%')
    .padding(10)
    .backgroundColor($r('app.color.bg_canvas'))
    .borderRadius(10)
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Stack() {
      Column({ space: 12 }) {
      if (this.getItem() === null) {
        Column({ space: 10 }) {
          Text('物品已不存在')
            .fontSize(15)
            .fontColor($r('app.color.text_muted'))
          Button('关闭')
            .type(ButtonType.Capsule)
            .height(36)
            .onClick(() => {
              this.onClose();
            })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      } else {
        Row() {
          Text('物品详情')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Blank()
          if (!this.invStore.isReadonly()) {
            Button('编辑')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_text'))
              .backgroundColor($r('app.color.brand_soft'))
              .padding({ left: 12, right: 12 })
              .onClick(() => {
                const it = this.getItem();
                if (it !== null) {
                  this.onEdit(it);
                }
              })
          }
        }
        .width('100%')
        .height(32)
        .padding({ right: 44 })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column({ space: 14 }) {
            // 照片画廊
            if (this.getItem()!.photos.length > 0) {
              Scroll() {
                Row({ space: 10 }) {
                  ForEach(this.getItem()!.photos, (photo: InventoryPhoto, index: number) => {
                    InventoryPhotoThumb({
                      spaceId: this.invStore.currentSpaceId,
                      sha256: photo.thumb,
                      fallbackIcon: this.invStore.getCategoryById(this.getItem()!.categoryId)?.icon ?? 'box',
                      thumbWidth: this.getItem()!.photos.length === 1 ? 260 : 140,
                      thumbHeight: 150,
                      cornerRadius: 14
                    })
                      .onClick(() => {
                        this.onPreviewPhotos(this.getItem()!.photos, index);
                      })
                  }, (photo: InventoryPhoto, idx: number) => `${photo.sha256}-${idx}`)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            }

            // 名称与状态
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text(this.getItem()!.name)
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_title'))
                  .layoutWeight(1)
                Text(inventoryStatusLabel(this.getItem()!.status))
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.getItem()!.status === 'lent'
                    ? $r('app.color.semantic_violet_text')
                    : $r('app.color.brand_text'))
                  .backgroundColor(this.getItem()!.status === 'lent'
                    ? $r('app.color.semantic_violet_soft')
                    : $r('app.color.brand_soft'))
                  .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                  .borderRadius(999)
              }
              .width('100%')

              // 位置路径
              Row({ space: 8 }) {
                InventorySvgIcon({
                  path: INVENTORY_UI_ICON_PATHS['pin'],
                  iconSize: 15,
                  strokeColor: $r('app.color.brand_primary')
                })
                Text(this.invStore.getLocationPath(this.getItem()!.locationId))
                  .fontSize(13)
                  .fontColor($r('app.color.brand_text'))
                  .layoutWeight(1)
                  .onClick(() => {
                    this.onJumpLocation(this.getItem()!.locationId);
                    this.onClose();
                  })
                if (!this.invStore.isReadonly()) {
                  Text('移动到…')
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.brand_text'))
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .backgroundColor($r('app.color.brand_soft'))
                    .borderRadius(999)
                    .onClick(() => {
                      this.showMovePicker = true;
                    })
                }
              }
              .width('100%')
              .padding(10)
              .backgroundColor($r('app.color.bg_canvas'))
              .borderRadius(12)
            }
            .width('100%')

            // 数量步进器
            Row({ space: 12 }) {
              Column({ space: 2 }) {
                Text('当前数量')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                Text(inventoryQuantityText(this.getItem()!))
                  .fontSize(18)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(isInventoryLowStock(this.getItem()!)
                    ? $r('app.color.semantic_warning_text')
                    : $r('app.color.text_title'))
              }
              .alignItems(HorizontalAlign.Start)

              Blank()

              Row({ space: 10 }) {
                Button('−')
                  .type(ButtonType.Circle)
                  .width(34)
                  .height(34)
                  .fontSize(18)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_muted'))
                  .enabled(!this.invStore.isReadonly() && !this.busy && this.getItem()!.quantity > 0)
                  .onClick(() => {
                    this.stepQuantity(this.getItem()!, -1);
                  })
                Text(formatInventoryQuantity(this.getItem()!.quantity))
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_title'))
                  .constraintSize({ minWidth: 28 })
                  .textAlign(TextAlign.Center)
                Button('+')
                  .type(ButtonType.Circle)
                  .width(34)
                  .height(34)
                  .fontSize(18)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.brand_primary'))
                  .enabled(!this.invStore.isReadonly() && !this.busy)
                  .onClick(() => {
                    this.stepQuantity(this.getItem()!, 1);
                  })
              }
            }
            .width('100%')
            .padding(12)
            .backgroundColor($r('app.color.bg_canvas'))
            .borderRadius(12)

            // 借出提示卡片
            if (this.getItem()!.status === 'lent') {
              Row({ space: 10 }) {
                Column({ space: 2 }) {
                  Text(`已借给 ${this.getItem()!.lentTo ?? '未填写'}`)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.semantic_violet_text'))
                  if (this.getItem()!.lentDue !== null) {
                    Text(`应还日期：${this.getItem()!.lentDue}`)
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (!this.invStore.isReadonly()) {
                  Button('已归还')
                    .type(ButtonType.Capsule)
                    .height(32)
                    .fontSize(12)
                    .fontColor($r('app.color.text_on_brand'))
                    .backgroundColor($r('app.color.semantic_violet'))
                    .onClick(() => {
                      this.markReturned(this.getItem()!);
                    })
                }
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.semantic_violet_soft'))
              .borderRadius(12)
            }

            // 属性网格
            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
              this.buildMetaCell('分类', this.invStore.getCategoryName(this.getItem()!.categoryId));
              if (this.invStore.isFamilySpace()) {
                this.buildMetaCell('归属', this.invStore.getOwnerName(this.getItem()!.ownerUserId));
              }
              if (this.getItem()!.expireDate !== null) {
                this.buildMetaCell(
                  '到期日',
                  this.getItem()!.expireDate!,
                  daysBetweenYmd(todayYmd(), this.getItem()!.expireDate!) < 0
                );
              }
              if (this.getItem()!.warrantyUntil !== null) {
                this.buildMetaCell('保修截止', this.getItem()!.warrantyUntil!);
              }
              if (this.getItem()!.minQuantity !== null) {
                this.buildMetaCell('低库存提醒', `≤ ${formatInventoryQuantity(this.getItem()!.minQuantity!)}`);
              }
              if (this.getItem()!.purchaseDate !== null) {
                this.buildMetaCell('购买日期', this.getItem()!.purchaseDate!);
              }
              if (this.getItem()!.price !== null) {
                this.buildMetaCell('价格', `¥${this.getItem()!.price!.toFixed(2)}`);
              }
            }
            .width('100%')

            // 标签
            if (this.getItem()!.tags.length > 0) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.getItem()!.tags, (tag: string) => {
                  Text(`#${tag}`)
                    .fontSize(12)
                    .fontColor($r('app.color.brand_text'))
                    .backgroundColor($r('app.color.brand_soft'))
                    .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                    .borderRadius(999)
                    .margin({ right: 6, bottom: 6 })
                }, (tag: string) => tag)
              }
              .width('100%')
            }

            // 备注
            if (this.getItem()!.note.length > 0) {
              Column({ space: 4 }) {
                Text('备注')
                  .fontSize(12)
                  .fontColor($r('app.color.text_faint'))
                Text(this.getItem()!.note)
                  .fontSize(13)
                  .lineHeight(20)
                  .fontColor($r('app.color.text_primary'))
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.bg_canvas'))
              .borderRadius(12)
              .alignItems(HorizontalAlign.Start)
            }

            // 快捷动作按钮组
            Flex({ wrap: FlexWrap.Wrap }) {
              if (this.appStore.canUseInventoryPurchase && !this.invStore.isReadonly()) {
                Button(this.isInPurchaseList(this.getItem()!.id) ? '已在采购清单' : '加入采购')
                  .type(ButtonType.Capsule)
                  .height(34)
                  .fontSize(12)
                  .fontColor(this.isInPurchaseList(this.getItem()!.id)
                    ? $r('app.color.semantic_success_text')
                    : $r('app.color.text_on_brand'))
                  .backgroundColor(this.isInPurchaseList(this.getItem()!.id)
                    ? $r('app.color.semantic_success_soft')
                    : $r('app.color.brand_primary'))
                  .margin({ right: 8, bottom: 8 })
                  .enabled(!this.busy && !this.isInPurchaseList(this.getItem()!.id))
                  .onClick(() => {
                    this.addToPurchase(this.getItem()!).catch(() => {});
                  })
              }

              Button('加入待办')
                .type(ButtonType.Capsule)
                .height(34)
                .fontSize(12)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .margin({ right: 8, bottom: 8 })
                .onClick(() => {
                  this.addItemTodo(this.getItem()!);
                })

              if (!this.invStore.isReadonly()) {
                Button('复制一份')
                  .type(ButtonType.Capsule)
                  .height(34)
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_muted'))
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => {
                    this.duplicateItem(this.getItem()!);
                  })

                if (this.otherSpaces().length > 0) {
                  Button('移到其他空间')
                    .type(ButtonType.Capsule)
                    .height(34)
                    .fontSize(12)
                    .fontColor($r('app.color.text_primary'))
                    .backgroundColor($r('app.color.bg_muted'))
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      this.showTransferPanel = !this.showTransferPanel;
                    })
                }

                Button('删除')
                  .type(ButtonType.Capsule)
                  .height(34)
                  .fontSize(12)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .backgroundColor($r('app.color.semantic_danger_soft'))
                  .margin({ bottom: 8 })
                  .onClick(() => {
                    this.deleteItem(this.getItem()!);
                  })
              }
            }
            .width('100%')

            // 跨空间移出选择区
            if (this.showTransferPanel && this.otherSpaces().length > 0) {
              Column({ space: 8 }) {
                Text('选择目标空间（照片随行，物品放入目标空间未放置区）')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')
                ForEach(this.otherSpaces(), (sp: InventorySpace) => {
                  Row() {
                    Text(sp.name)
                      .fontSize(14)
                      .fontColor($r('app.color.text_title'))
                      .layoutWeight(1)
                    Text(sp.kind === 'family' ? '家庭' : '个人')
                      .fontSize(11)
                      .fontColor($r('app.color.text_muted'))
                  }
                  .width('100%')
                  .padding(10)
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(10)
                  .onClick(() => {
                    this.transferToSpace(sp);
                  })
                }, (sp: InventorySpace) => sp.id)
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.bg_canvas'))
              .borderRadius(12)
            }

            // 采购记录与平均单价（v3.2.24）
            if (this.appStore.canUseInventoryPurchase && this.getPurchaseHistory(this.getItem()!.id).length > 0) {
              Column({ space: 8 }) {
                Row() {
                  Text(`采购记录（${this.getPurchaseHistory(this.getItem()!.id).length}）`)
                    .fontSize(13)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_title'))
                  Blank()
                  if (itemPurchaseAverageUnitPrice(this.invStore.purchases, this.getItem()!.id) !== null) {
                    Text(`均价 ${formatPurchaseMoney(itemPurchaseAverageUnitPrice(this.invStore.purchases, this.getItem()!.id)!)}`)
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.brand_text'))
                  }
                }
                .width('100%')

                ForEach(this.getPurchaseHistory(this.getItem()!.id).slice(0, 8), (p: InventoryPurchase) => {
                  Row({ space: 8 }) {
                    Column({ space: 2 }) {
                      Text(`${p.purchaseDate ?? '日期未知'} · ×${formatInventoryQuantity(p.receivedQuantity ?? p.quantity)}${p.unit}`)
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_title'))
                      if (p.channel.trim().length > 0) {
                        Text(p.channel.trim())
                          .fontSize(11)
                          .fontColor($r('app.color.text_faint'))
                      }
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    Column({ space: 2 }) {
                      if (p.paidAmount !== null) {
                        Text(formatPurchaseMoney(p.paidAmount))
                          .fontSize(12)
                          .fontWeight(FontWeight.Bold)
                          .fontColor($r('app.color.text_title'))
                        if (purchaseUnitPrice(p.paidAmount, p.receivedQuantity ?? p.quantity) !== null) {
                          Text(`单价 ${formatPurchaseMoney(purchaseUnitPrice(p.paidAmount, p.receivedQuantity ?? p.quantity)!)}`)
                            .fontSize(10)
                            .fontColor($r('app.color.text_faint'))
                        }
                      } else {
                        Text('未填金额')
                          .fontSize(11)
                          .fontColor($r('app.color.text_faint'))
                      }
                    }
                    .alignItems(HorizontalAlign.End)
                  }
                  .width('100%')
                  .padding(10)
                  .backgroundColor($r('app.color.bg_canvas'))
                  .borderRadius(10)
                }, (p: InventoryPurchase) => `ph_${p.id}_${p.seq}`)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }

            // 位置与操作历史
            Column({ space: 8 }) {
              Text('位置与操作记录')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
                .width('100%')

              if (this.loadingHistory && this.activities.length === 0) {
                Text('加载记录中…')
                  .fontSize(12)
                  .fontColor($r('app.color.text_faint'))
              } else if (this.activities.length === 0) {
                Text('暂无历史记录')
                  .fontSize(12)
                  .fontColor($r('app.color.text_faint'))
              } else {
                ForEach(this.activities.slice(0, 12), (act: InventoryActivity) => {
                  Column({ space: 2 }) {
                    Row() {
                      Text(act.actorName)
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_title'))
                      Blank()
                      Text(formatChatTimestamp(act.createdAt))
                        .fontSize(11)
                        .fontColor($r('app.color.text_faint'))
                    }
                    .width('100%')
                    Text(act.summary || act.action)
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                      .width('100%')
                  }
                  .width('100%')
                  .padding(10)
                  .backgroundColor($r('app.color.bg_canvas'))
                  .borderRadius(10)
                }, (act: InventoryActivity) => `${act.id}`)
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .padding({ bottom: 24 })
        }
        .layoutWeight(1)
        .align(Alignment.TopStart)
        .scrollBar(BarState.Off)
      }
    }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 16 })
      .visibility(this.showMovePicker ? Visibility.None : Visibility.Visible)

      if (this.showMovePicker) {
        InventoryLocationPickerSheet({
          title: '移动到位置',
          selectedId: this.getItem()?.locationId ?? null,
          allowUnplaced: true,
          unplacedLabel: '未放置',
          showBackButton: true,
          onSelect: (id: string | null) => {
            this.moveItem(id);
          },
          onClose: () => {
            this.showMovePicker = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
