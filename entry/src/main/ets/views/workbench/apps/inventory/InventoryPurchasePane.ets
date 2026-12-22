import { common, Want } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { formatInventoryQuantity, inventoryMemberName, todayYmd } from '../../../../common/inventoryLogic';
import {
  computePurchaseStats, defaultPurchaseReceiveLocation, estimatedPurchaseTotal, formatPurchaseMoney,
  groupPendingPurchases, groupReceivedByMonth, pendingPurchasesOf, purchaseNeedByHint, purchaseReceiveTarget,
  purchaseUnitPrice, quickPurchaseDraft, receivedPurchasesOf
} from '../../../../common/inventoryPurchaseLogic';
import { generateUuidV4 } from '../../../../common/time';
import {
  InventoryCategory, InventoryItem, InventoryMember, InventoryPurchase, InventoryPurchaseCreateRequest,
  InventoryPurchasePatch, InventoryReceiveEntry, InventoryReceiveRequest, PurchaseGroup, PurchaseGroupBy,
  PurchaseMonthGroup
} from '../../../../models/inventoryModels';
import { AppStore } from '../../../../stores/AppStore';
import { InventoryStore } from '../../../../stores/InventoryStore';
import { InventoryLocationPickerSheet } from './InventoryPickers';

interface ReceiveDraftRow {
  purchase: InventoryPurchase;
  quantityText: string;
  paidText: string;
  expireDate: string;
  locationId: string | null;
}

function parseOptionalPositive(raw: string): number | null {
  const trimmed = raw.trim();
  if (trimmed.length === 0) {
    return null;
  }
  const num = Number(trimmed);
  if (!Number.isFinite(num) || num <= 0) {
    return null;
  }
  return num;
}

function parseOptionalNonNegative(raw: string): number | null {
  const trimmed = raw.trim();
  if (trimmed.length === 0) {
    return null;
  }
  const num = Number(trimmed);
  if (!Number.isFinite(num) || num < 0) {
    return null;
  }
  return num;
}

function validYmdOrEmpty(raw: string): boolean {
  const trimmed = raw.trim();
  return trimmed.length === 0 || /^\d{4}-\d{2}-\d{2}$/.test(trimmed);
}

@ComponentV2
export struct InventoryPurchaseEditorSheet {
  @Param editingPurchase: InventoryPurchase | null = null;
  @Event onClose: () => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local name: string = '';
  @Local quantityText: string = '1';
  @Local unit: string = '';
  @Local categoryId: string | null = null;
  @Local estPriceText: string = '';
  @Local channel: string = '';
  @Local link: string = '';
  @Local needBy: string = '';
  @Local locationId: string | null = null;
  @Local assigneeUserId: string | null = null;
  @Local note: string = '';
  // 已入库更正字段
  @Local paidAmountText: string = '';
  @Local purchaseDate: string = '';

  @Local showLocationPicker: boolean = false;
  @Local submitting: boolean = false;
  @Local errorText: string = '';

  aboutToAppear(): void {
    const p = this.editingPurchase;
    if (p !== null) {
      this.name = p.name;
      this.quantityText = formatInventoryQuantity(p.quantity);
      this.unit = p.unit;
      this.categoryId = p.categoryId;
      this.estPriceText = p.estPrice !== null ? String(p.estPrice) : '';
      this.channel = p.channel;
      this.link = p.link;
      this.needBy = p.needBy ?? '';
      this.locationId = p.locationId;
      this.assigneeUserId = p.assigneeUserId;
      this.note = p.note;
      this.paidAmountText = p.paidAmount !== null ? String(p.paidAmount) : '';
      this.purchaseDate = p.purchaseDate ?? '';
    }
  }

  private isReceived(): boolean {
    return this.editingPurchase !== null && this.editingPurchase.status === 'received';
  }

  private async submit(): Promise<void> {
    if (this.submitting) {
      return;
    }
    this.errorText = '';
    if (this.isReceived() && this.editingPurchase !== null) {
      if (!validYmdOrEmpty(this.purchaseDate)) {
        this.errorText = '购买日期请按 YYYY-MM-DD 格式填写';
        return;
      }
      if (this.paidAmountText.trim().length > 0 && parseOptionalNonNegative(this.paidAmountText) === null) {
        this.errorText = '实付金额必须为非负数字';
        return;
      }
      const patch: InventoryPurchasePatch = {
        paidAmount: this.paidAmountText.trim().length > 0 ? parseOptionalNonNegative(this.paidAmountText) : null,
        purchaseDate: this.purchaseDate.trim().length > 0 ? this.purchaseDate.trim() : null,
        channel: this.channel.trim(),
        note: this.note.trim()
      };
      this.submitting = true;
      try {
        await this.invStore.updatePurchase(this.editingPurchase.id, patch);
        this.appStore.showToast('已更新采购记录');
        this.onClose();
      } catch (error) {
        this.errorText = (error as Error).message || '更新失败';
      } finally {
        this.submitting = false;
      }
      return;
    }

    const cleanName = this.name.trim();
    if (cleanName.length === 0) {
      this.errorText = '请填写要购买的物品名称';
      return;
    }
    const qty = parseOptionalPositive(this.quantityText);
    if (qty === null) {
      this.errorText = '数量必须大于 0';
      return;
    }
    if (this.estPriceText.trim().length > 0 && parseOptionalNonNegative(this.estPriceText) === null) {
      this.errorText = '预计单价必须为非负数字';
      return;
    }
    const cleanLink = this.link.trim();
    if (cleanLink.length > 0 && !cleanLink.startsWith('http://') && !cleanLink.startsWith('https://')) {
      this.errorText = '商品链接须以 http:// 或 https:// 开头';
      return;
    }
    if (!validYmdOrEmpty(this.needBy)) {
      this.errorText = '希望买到日期请按 YYYY-MM-DD 格式填写';
      return;
    }

    this.submitting = true;
    try {
      if (this.editingPurchase === null) {
        const req: InventoryPurchaseCreateRequest = {
          id: generateUuidV4(),
          name: cleanName,
          categoryId: this.categoryId,
          quantity: qty,
          unit: this.unit.trim(),
          estPrice: this.estPriceText.trim().length > 0 ? parseOptionalNonNegative(this.estPriceText) : null,
          channel: this.channel.trim(),
          link: cleanLink,
          locationId: this.locationId,
          assigneeUserId: this.invStore.isFamilySpace() ? this.assigneeUserId : null,
          needBy: this.needBy.trim().length > 0 ? this.needBy.trim() : null,
          note: this.note.trim()
        };
        await this.invStore.createPurchase(req);
        this.appStore.showToast('已加入采购清单');
      } else {
        const patch: InventoryPurchasePatch = {
          name: cleanName,
          categoryId: this.categoryId,
          quantity: qty,
          unit: this.unit.trim(),
          estPrice: this.estPriceText.trim().length > 0 ? parseOptionalNonNegative(this.estPriceText) : null,
          channel: this.channel.trim(),
          link: cleanLink,
          locationId: this.locationId,
          assigneeUserId: this.invStore.isFamilySpace() ? this.assigneeUserId : null,
          needBy: this.needBy.trim().length > 0 ? this.needBy.trim() : null,
          note: this.note.trim()
        };
        await this.invStore.updatePurchase(this.editingPurchase.id, patch);
        this.appStore.showToast('已保存修改');
      }
      this.onClose();
    } catch (error) {
      this.errorText = (error as Error).message || '保存失败';
    } finally {
      this.submitting = false;
    }
  }

  private confirmDelete(): void {
    const p = this.editingPurchase;
    if (p === null) {
      return;
    }
    this.getUIContext().getPromptAction().showDialog({
      title: '删除采购项',
      message: p.status === 'received'
        ? `确定删除「${p.name}」的采购记录吗？已入库的物品不受影响。`
        : `确定从采购清单删除「${p.name}」吗？`,
      buttons: [
        { text: '取消', color: $r('app.color.text_muted') },
        { text: '删除', color: $r('app.color.semantic_danger_text') }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse) => {
      if (res.index === 1) {
        this.invStore.deletePurchases([p.id]).then(() => {
          this.appStore.showToast('已删除');
          this.onClose();
        }).catch((error: Error) => {
          this.appStore.showToast(error.message || '删除失败');
        });
      }
    }).catch(() => {});
  }

  build() {
    Stack() {
      Column() {
        Row({ space: 10 }) {
          Text(this.editingPurchase === null ? '添加采购项' : (this.isReceived() ? '更正采购记录' : '编辑采购项'))
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Blank()
          Text('关闭')
            .fontSize(14)
            .fontColor($r('app.color.brand_text'))
            .onClick(() => {
              this.onClose();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 14, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        Scroll() {
          Column({ space: 12 }) {
            if (this.isReceived() && this.editingPurchase !== null) {
              Column({ space: 4 }) {
                Text(this.editingPurchase.name)
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_title'))
                Text(`入库数量：${formatInventoryQuantity(this.editingPurchase.receivedQuantity ?? this.editingPurchase.quantity)}${this.editingPurchase.unit}`)
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(12)
              .alignItems(HorizontalAlign.Start)

              Column({ space: 6 }) {
                Text('实付合计（元）')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                TextInput({ placeholder: '如 29.9', text: this.paidAmountText })
                  .type(InputType.NUMBER_DECIMAL)
                  .height(40)
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .padding({ left: 12, right: 12 })
                  .onChange((val: string) => {
                    this.paidAmountText = val;
                  })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)

              Column({ space: 6 }) {
                Text('购买日期（YYYY-MM-DD）')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                TextInput({ placeholder: todayYmd(), text: this.purchaseDate })
                  .height(40)
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .padding({ left: 12, right: 12 })
                  .onChange((val: string) => {
                    this.purchaseDate = val;
                  })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            } else {
              Column({ space: 6 }) {
                Text('物品名称 *')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                TextInput({ placeholder: '如 牛奶、抽纸', text: this.name })
                  .height(40)
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .padding({ left: 12, right: 12 })
                  .onChange((val: string) => {
                    this.name = val;
                  })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)

              Row({ space: 10 }) {
                Column({ space: 6 }) {
                  Text('数量 *')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                  TextInput({ placeholder: '1', text: this.quantityText })
                    .type(InputType.NUMBER_DECIMAL)
                    .height(40)
                    .fontSize(14)
                    .fontColor($r('app.color.text_primary'))
                    .backgroundColor($r('app.color.bg_surface'))
                    .borderRadius(10)
                    .border({ width: 1, color: $r('app.color.border_subtle') })
                    .padding({ left: 12, right: 12 })
                    .onChange((val: string) => {
                      this.quantityText = val;
                    })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Column({ space: 6 }) {
                  Text('单位')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                  TextInput({ placeholder: '箱 / 瓶 / 包', text: this.unit })
                    .height(40)
                    .fontSize(14)
                    .fontColor($r('app.color.text_primary'))
                    .backgroundColor($r('app.color.bg_surface'))
                    .borderRadius(10)
                    .border({ width: 1, color: $r('app.color.border_subtle') })
                    .padding({ left: 12, right: 12 })
                    .onChange((val: string) => {
                      this.unit = val;
                    })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Column({ space: 6 }) {
                  Text('预计单价')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                  TextInput({ placeholder: '元', text: this.estPriceText })
                    .type(InputType.NUMBER_DECIMAL)
                    .height(40)
                    .fontSize(14)
                    .fontColor($r('app.color.text_primary'))
                    .backgroundColor($r('app.color.bg_surface'))
                    .borderRadius(10)
                    .border({ width: 1, color: $r('app.color.border_subtle') })
                    .padding({ left: 12, right: 12 })
                    .onChange((val: string) => {
                      this.estPriceText = val;
                    })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')

              // 分类选择
              Column({ space: 6 }) {
                Text('分类')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                Scroll() {
                  Row({ space: 6 }) {
                    Text('未分类')
                      .fontSize(12)
                      .fontColor(this.categoryId === null ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                      .backgroundColor(this.categoryId === null ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
                      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                      .borderRadius(999)
                      .border({ width: 1, color: this.categoryId === null ? $r('app.color.brand_primary') : $r('app.color.border_subtle') })
                      .onClick(() => {
                        this.categoryId = null;
                      })
                    ForEach(this.invStore.categories, (cat: InventoryCategory) => {
                      Text(cat.name)
                        .fontSize(12)
                        .fontColor(this.categoryId === cat.id ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                        .backgroundColor(this.categoryId === cat.id ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
                        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                        .borderRadius(999)
                        .border({ width: 1, color: this.categoryId === cat.id ? $r('app.color.brand_primary') : $r('app.color.border_subtle') })
                        .onClick(() => {
                          this.categoryId = cat.id;
                        })
                    }, (cat: InventoryCategory) => `${cat.id}-${this.categoryId === cat.id}`)
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width('100%')
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)

              // 计划放到的位置
              Row() {
                Text('买回来放到')
                  .fontSize(13)
                  .fontColor($r('app.color.text_muted'))
                Blank()
                Text(`${this.invStore.getLocationPath(this.locationId)} ›`)
                  .fontSize(13)
                  .fontColor($r('app.color.brand_text'))
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 11, bottom: 11 })
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(10)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onClick(() => {
                this.showLocationPicker = true;
              })

              // 家庭空间负责人
              if (this.invStore.isFamilySpace() && this.invStore.members.length > 0) {
                Column({ space: 6 }) {
                  Text('谁去买')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                  Scroll() {
                    Row({ space: 6 }) {
                      Text('未指定')
                        .fontSize(12)
                        .fontColor(this.assigneeUserId === null ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                        .backgroundColor(this.assigneeUserId === null ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
                        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                        .borderRadius(999)
                        .border({ width: 1, color: this.assigneeUserId === null ? $r('app.color.brand_primary') : $r('app.color.border_subtle') })
                        .onClick(() => {
                          this.assigneeUserId = null;
                        })
                      ForEach(this.invStore.members, (m: InventoryMember) => {
                        Text(inventoryMemberName(m))
                          .fontSize(12)
                          .fontColor(this.assigneeUserId === m.userId ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                          .backgroundColor(this.assigneeUserId === m.userId ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
                          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                          .borderRadius(999)
                          .border({ width: 1, color: this.assigneeUserId === m.userId ? $r('app.color.brand_primary') : $r('app.color.border_subtle') })
                          .onClick(() => {
                            this.assigneeUserId = m.userId;
                          })
                      }, (m: InventoryMember) => `${m.userId}-${this.assigneeUserId === m.userId}`)
                    }
                  }
                  .scrollable(ScrollDirection.Horizontal)
                  .scrollBar(BarState.Off)
                  .width('100%')
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }

              Column({ space: 6 }) {
                Text('希望在哪天前买到（YYYY-MM-DD）')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                TextInput({ placeholder: '可选，如 ' + todayYmd(), text: this.needBy })
                  .height(40)
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .padding({ left: 12, right: 12 })
                  .onChange((val: string) => {
                    this.needBy = val;
                  })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)

              Column({ space: 6 }) {
                Text('商品链接')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                TextInput({ placeholder: '可选，https://…', text: this.link })
                  .height(40)
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .padding({ left: 12, right: 12 })
                  .onChange((val: string) => {
                    this.link = val;
                  })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }

            // 购买渠道与备注（待买和已入库均支持）
            Column({ space: 6 }) {
              Text('购买渠道')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
              TextInput({ placeholder: '如 超市 / 京东 / 山姆', text: this.channel })
                .height(40)
                .fontSize(14)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .padding({ left: 12, right: 12 })
                .onChange((val: string) => {
                  this.channel = val;
                })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            Column({ space: 6 }) {
              Text('备注')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
              TextArea({ placeholder: '品牌、规格等说明', text: this.note })
                .height(72)
                .fontSize(14)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .padding(10)
                .onChange((val: string) => {
                  this.note = val;
                })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            if (this.errorText.length > 0) {
              Text(this.errorText)
                .fontSize(12)
                .fontColor($r('app.color.semantic_danger_text'))
                .width('100%')
            }

            Row({ space: 10 }) {
              if (this.editingPurchase !== null) {
                Button('删除')
                  .type(ButtonType.Capsule)
                  .height(42)
                  .padding({ left: 18, right: 18 })
                  .fontSize(14)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .backgroundColor($r('app.color.semantic_danger_soft'))
                  .enabled(!this.submitting)
                  .onClick(() => {
                    this.confirmDelete();
                  })
              }
              Button(this.submitting ? '正在保存…' : '保存')
                .type(ButtonType.Capsule)
                .layoutWeight(1)
                .height(42)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.brand_primary'))
                .enabled(!this.submitting)
                .onClick(() => {
                  this.submit().catch(() => {});
                })
            }
            .width('100%')
          }
          .padding({ left: 16, right: 16, top: 14, bottom: Math.max(24, this.appStore.bottomAvoidVp + 12) })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
      .visibility(this.showLocationPicker ? Visibility.None : Visibility.Visible)

      if (this.showLocationPicker) {
        InventoryLocationPickerSheet({
          title: '选择计划位置',
          selectedId: this.locationId,
          allowUnplaced: true,
          unplacedLabel: '暂不指定（入库后放置）',
          showBackButton: true,
          onSelect: (id: string | null) => {
            this.locationId = id;
            this.showLocationPicker = false;
          },
          onClose: () => {
            this.showLocationPicker = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}

@ComponentV2
export struct InventoryPurchaseReceiveSheet {
  @Require @Param purchases: InventoryPurchase[];
  @Event onClose: () => void = () => {};
  @Event onReceived: (unplacedItemIds: string[]) => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local purchaseDate: string = todayYmd();
  @Local rows: ReceiveDraftRow[] = [];
  @Local pickingLocationIndex: number = -1;
  @Local submitting: boolean = false;
  @Local errorText: string = '';

  aboutToAppear(): void {
    const itemsMap = this.invStore.getItemsMap();
    this.rows = this.purchases.map<ReceiveDraftRow>((p: InventoryPurchase): ReceiveDraftRow => {
      const est = estimatedPurchaseTotal(p);
      return {
        purchase: p,
        quantityText: formatInventoryQuantity(p.quantity),
        paidText: est !== null ? String(est) : '',
        expireDate: '',
        locationId: defaultPurchaseReceiveLocation(p, itemsMap)
      };
    });
  }

  private updateRow(index: number, next: ReceiveDraftRow): void {
    const copy = this.rows.slice();
    copy[index] = next;
    this.rows = copy;
  }

  private async submit(): Promise<void> {
    if (this.submitting || this.rows.length === 0) {
      return;
    }
    this.errorText = '';
    if (!validYmdOrEmpty(this.purchaseDate)) {
      this.errorText = '购买日期请按 YYYY-MM-DD 格式填写';
      return;
    }
    const entries: InventoryReceiveEntry[] = [];
    for (const row of this.rows) {
      const qty = parseOptionalPositive(row.quantityText);
      if (qty === null) {
        this.errorText = `「${row.purchase.name}」的入库数量必须大于 0`;
        return;
      }
      if (row.paidText.trim().length > 0 && parseOptionalNonNegative(row.paidText) === null) {
        this.errorText = `「${row.purchase.name}」的实付金额无效`;
        return;
      }
      if (!validYmdOrEmpty(row.expireDate)) {
        this.errorText = `「${row.purchase.name}」的保质期请按 YYYY-MM-DD 格式填写`;
        return;
      }
      entries.push({
        id: row.purchase.id,
        quantity: qty,
        paidAmount: row.paidText.trim().length > 0 ? parseOptionalNonNegative(row.paidText) : null,
        expireDate: row.expireDate.trim().length > 0 ? row.expireDate.trim() : null,
        locationId: row.locationId
      });
    }
    const req: InventoryReceiveRequest = {
      purchaseDate: this.purchaseDate.trim().length > 0 ? this.purchaseDate.trim() : null,
      entries: entries
    };
    this.submitting = true;
    try {
      const mutation = await this.invStore.receivePurchases(req);
      const unplaced = (mutation.items ?? [])
        .filter((item: InventoryItem): boolean => item.deletedAt === null && item.locationId === null)
        .map<string>((item: InventoryItem): string => item.id);
      this.appStore.showToast(`已入库 ${entries.length} 项`);
      this.onReceived(unplaced);
      this.onClose();
    } catch (error) {
      this.errorText = (error as Error).message || '入库失败';
    } finally {
      this.submitting = false;
    }
  }

  build() {
    Stack() {
      Column() {
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(this.rows.length > 1 ? `批量入库（${this.rows.length} 项）` : '买到了 · 入库')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Text('补货会自动叠加原物品数量，新品会自动建档')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          Text('关闭')
            .fontSize(14)
            .fontColor($r('app.color.brand_text'))
            .onClick(() => {
              this.onClose();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 14, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        Scroll() {
          Column({ space: 12 }) {
            Row({ space: 10 }) {
              Text('购买日期')
                .fontSize(13)
                .fontColor($r('app.color.text_muted'))
              TextInput({ placeholder: todayYmd(), text: this.purchaseDate })
                .layoutWeight(1)
                .height(38)
                .fontSize(13)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .padding({ left: 12, right: 12 })
                .onChange((val: string) => {
                  this.purchaseDate = val;
                })
            }
            .width('100%')

            ForEach(this.rows, (row: ReceiveDraftRow, index: number) => {
              Column({ space: 8 }) {
                Row({ space: 6 }) {
                  Text(row.purchase.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_title'))
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(purchaseReceiveTarget(row.purchase, this.invStore.getItemsMap()).merge ? '补货到原物品' : '新建物品')
                    .fontSize(11)
                    .fontColor(purchaseReceiveTarget(row.purchase, this.invStore.getItemsMap()).merge
                      ? $r('app.color.semantic_success_text')
                      : $r('app.color.brand_text'))
                    .backgroundColor(purchaseReceiveTarget(row.purchase, this.invStore.getItemsMap()).merge
                      ? $r('app.color.semantic_success_soft')
                      : $r('app.color.brand_soft'))
                    .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                    .borderRadius(999)
                }
                .width('100%')

                Row({ space: 8 }) {
                  Column({ space: 4 }) {
                    Text(`数量${row.purchase.unit ? `（${row.purchase.unit}）` : ''}`)
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                    TextInput({ text: row.quantityText })
                      .type(InputType.NUMBER_DECIMAL)
                      .height(36)
                      .fontSize(13)
                      .fontColor($r('app.color.text_primary'))
                      .backgroundColor($r('app.color.bg_canvas'))
                      .borderRadius(8)
                      .padding({ left: 10, right: 10 })
                      .onChange((val: string) => {
                        this.updateRow(index, {
                          purchase: row.purchase,
                          quantityText: val,
                          paidText: row.paidText,
                          expireDate: row.expireDate,
                          locationId: row.locationId
                        });
                      })
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Column({ space: 4 }) {
                    Text('实付合计（元）')
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                    TextInput({ placeholder: '可选', text: row.paidText })
                      .type(InputType.NUMBER_DECIMAL)
                      .height(36)
                      .fontSize(13)
                      .fontColor($r('app.color.text_primary'))
                      .backgroundColor($r('app.color.bg_canvas'))
                      .borderRadius(8)
                      .padding({ left: 10, right: 10 })
                      .onChange((val: string) => {
                        this.updateRow(index, {
                          purchase: row.purchase,
                          quantityText: row.quantityText,
                          paidText: val,
                          expireDate: row.expireDate,
                          locationId: row.locationId
                        });
                      })
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')

                Row({ space: 8 }) {
                  Column({ space: 4 }) {
                    Text('保质期（可选）')
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                    TextInput({ placeholder: 'YYYY-MM-DD', text: row.expireDate })
                      .height(36)
                      .fontSize(13)
                      .fontColor($r('app.color.text_primary'))
                      .backgroundColor($r('app.color.bg_canvas'))
                      .borderRadius(8)
                      .padding({ left: 10, right: 10 })
                      .onChange((val: string) => {
                        this.updateRow(index, {
                          purchase: row.purchase,
                          quantityText: row.quantityText,
                          paidText: row.paidText,
                          expireDate: val,
                          locationId: row.locationId
                        });
                      })
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Column({ space: 4 }) {
                    Text('放到哪里')
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                    Row() {
                      Text(this.invStore.getLocationPath(row.locationId))
                        .fontSize(12)
                        .fontColor($r('app.color.brand_text'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      Text('›')
                        .fontSize(13)
                        .fontColor($r('app.color.text_faint'))
                    }
                    .width('100%')
                    .height(36)
                    .padding({ left: 10, right: 8 })
                    .backgroundColor($r('app.color.bg_canvas'))
                    .borderRadius(8)
                    .onClick(() => {
                      this.pickingLocationIndex = index;
                    })
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_subtle') })
            }, (row: ReceiveDraftRow, idx: number): string => `${row.purchase.id}_${idx}_${row.locationId ?? 'none'}`)

            if (this.errorText.length > 0) {
              Text(this.errorText)
                .fontSize(12)
                .fontColor($r('app.color.semantic_danger_text'))
                .width('100%')
            }

            Button(this.submitting ? '正在入库…' : '确认入库')
              .type(ButtonType.Capsule)
              .width('100%')
              .height(42)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .enabled(!this.submitting)
              .onClick(() => {
                this.submit().catch(() => {});
              })
          }
          .padding({ left: 16, right: 16, top: 12, bottom: Math.max(24, this.appStore.bottomAvoidVp + 12) })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
      .visibility(this.pickingLocationIndex >= 0 ? Visibility.None : Visibility.Visible)

      if (this.pickingLocationIndex >= 0 && this.pickingLocationIndex < this.rows.length) {
        InventoryLocationPickerSheet({
          title: '选择入库位置',
          selectedId: this.rows[this.pickingLocationIndex].locationId,
          allowUnplaced: true,
          unplacedLabel: '未放置（入库后再放）',
          showBackButton: true,
          onSelect: (id: string | null) => {
            const idx = this.pickingLocationIndex;
            const cur = this.rows[idx];
            this.updateRow(idx, {
              purchase: cur.purchase,
              quantityText: cur.quantityText,
              paidText: cur.paidText,
              expireDate: cur.expireDate,
              locationId: id
            });
            this.pickingLocationIndex = -1;
          },
          onClose: () => {
            this.pickingLocationIndex = -1;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}

type PurchaseSubTab = 'pending' | 'received';
type PurchaseSheetKind = 'none' | 'editor' | 'receive' | 'placeItems';

@ComponentV2
export struct InventoryPurchasePane {
  @Event onOpenItem: (itemId: string) => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local subTab: PurchaseSubTab = 'pending';
  @Local groupBy: PurchaseGroupBy = 'category';
  @Local quickText: string = '';
  @Local addingQuick: boolean = false;
  @Local selectMode: boolean = false;
  @Local selectedIds: string[] = [];

  @Local unplacedItemIds: string[] = [];

  @Local sheetOpen: boolean = false;
  @Local activeSheet: PurchaseSheetKind = 'none';
  @Local editingPurchase: InventoryPurchase | null = null;
  @Local receiveTargets: InventoryPurchase[] = [];

  private getPending(): InventoryPurchase[] {
    const _v = this.invStore.dataVersion;
    if (_v < 0) {
      return [];
    }
    return pendingPurchasesOf(this.invStore.purchases);
  }

  private getReceived(): InventoryPurchase[] {
    const _v = this.invStore.dataVersion;
    if (_v < 0) {
      return [];
    }
    return receivedPurchasesOf(this.invStore.purchases);
  }

  private getPendingGroups(): PurchaseGroup[] {
    return groupPendingPurchases(
      this.getPending(),
      this.groupBy,
      (id: string | null): string => this.invStore.getCategoryName(id),
      (id: string | null): number => this.invStore.getCategoryOrder(id)
    );
  }

  private getMonthGroups(): PurchaseMonthGroup[] {
    return groupReceivedByMonth(this.invStore.purchases);
  }

  private toggleSelected(id: string): void {
    if (this.selectedIds.includes(id)) {
      this.selectedIds = this.selectedIds.filter((item: string): boolean => item !== id);
    } else {
      this.selectedIds = this.selectedIds.concat(id);
    }
  }

  private getSelectedPending(): InventoryPurchase[] {
    const pending = this.getPending();
    return pending.filter((p: InventoryPurchase): boolean => this.selectedIds.includes(p.id));
  }

  private async submitQuickAdd(): Promise<void> {
    if (this.addingQuick || this.invStore.isReadonly()) {
      return;
    }
    const draft = quickPurchaseDraft(this.quickText, this.invStore.items);
    if (draft === null) {
      return;
    }
    this.addingQuick = true;
    try {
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
      this.quickText = '';
      this.appStore.showToast(draft.itemId ? `已加入补货：${draft.name}` : `已加入采购：${draft.name}`);
    } catch (error) {
      this.appStore.showToast((error as Error).message || '添加失败');
    } finally {
      this.addingQuick = false;
    }
  }

  private openEditor(purchase: InventoryPurchase | null): void {
    if (this.invStore.isReadonly()) {
      this.appStore.showToast('离线状态仅可查看');
      return;
    }
    this.editingPurchase = purchase;
    this.activeSheet = 'editor';
    this.sheetOpen = true;
  }

  private openReceive(targets: InventoryPurchase[]): void {
    if (this.invStore.isReadonly() || targets.length === 0) {
      return;
    }
    this.receiveTargets = targets;
    this.activeSheet = 'receive';
    this.sheetOpen = true;
  }

  private openPlaceItems(): void {
    if (this.unplacedItemIds.length === 0 || this.invStore.isReadonly()) {
      return;
    }
    this.activeSheet = 'placeItems';
    this.sheetOpen = true;
  }

  private async placeUnplacedItems(locationId: string | null): Promise<void> {
    const ids = this.unplacedItemIds.slice();
    this.sheetOpen = false;
    if (ids.length === 0 || locationId === null) {
      return;
    }
    try {
      await this.invStore.batchUpdateItems({ ids: ids, locationId: locationId });
      this.unplacedItemIds = [];
      this.appStore.showToast(`已放到「${this.invStore.getLocationPath(locationId)}」`);
    } catch (error) {
      this.appStore.showToast((error as Error).message || '放置失败');
    }
  }

  private async sendToStickyNote(): Promise<void> {
    const targets = this.selectMode && this.selectedIds.length > 0 ? this.getSelectedPending() : this.getPending();
    if (targets.length === 0) {
      this.appStore.showToast('采购清单是空的');
      return;
    }
    try {
      const result = await this.invStore.createPurchaseListNote(targets);
      this.selectMode = false;
      this.selectedIds = [];
      this.appStore.showToast(result.created
        ? `已生成采购清单便签（${targets.length} 项）`
        : '今天已经生成过同样的采购清单');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '生成采购清单失败');
    }
  }

  private confirmBatchDelete(): void {
    const targets = this.getSelectedPending();
    if (targets.length === 0) {
      return;
    }
    this.getUIContext().getPromptAction().showDialog({
      title: '删除采购项',
      message: `确定删除选中的 ${targets.length} 项待购买记录吗？`,
      buttons: [
        { text: '取消', color: $r('app.color.text_muted') },
        { text: '删除', color: $r('app.color.semantic_danger_text') }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse) => {
      if (res.index === 1) {
        const ids = targets.map<string>((p: InventoryPurchase): string => p.id);
        this.invStore.deletePurchases(ids).then(() => {
          this.selectMode = false;
          this.selectedIds = [];
          this.appStore.showToast(`已删除 ${ids.length} 项`);
        }).catch((error: Error) => {
          this.appStore.showToast(error.message || '删除失败');
        });
      }
    }).catch(() => {});
  }

  private openExternalLink(url: string): void {
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    const abilityContext = hostContext as common.UIAbilityContext;
    const want: Want = { action: 'ohos.want.action.viewData', uri: url };
    abilityContext.startAbility(want).catch(() => {
      this.appStore.showToast('无法打开商品链接');
    });
  }

  @Builder
  private buildSheet() {
    if (this.activeSheet === 'editor') {
      InventoryPurchaseEditorSheet({
        editingPurchase: this.editingPurchase,
        onClose: () => {
          this.sheetOpen = false;
        }
      })
    } else if (this.activeSheet === 'receive') {
      InventoryPurchaseReceiveSheet({
        purchases: this.receiveTargets,
        onClose: () => {
          this.sheetOpen = false;
        },
        onReceived: (unplaced: string[]) => {
          this.selectMode = false;
          this.selectedIds = [];
          this.unplacedItemIds = unplaced;
        }
      })
    } else if (this.activeSheet === 'placeItems') {
      InventoryLocationPickerSheet({
        title: `为刚入库的 ${this.unplacedItemIds.length} 件物品选择位置`,
        selectedId: null,
        allowUnplaced: false,
        showBackButton: false,
        onSelect: (id: string | null) => {
          this.placeUnplacedItems(id).catch(() => {});
        },
        onClose: () => {
          this.sheetOpen = false;
        }
      })
    }
  }

  build() {
    Column() {
      // 顶部统计卡
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('待购买')
            .fontSize(11)
            .fontColor($r('app.color.text_muted'))
          Text(`${computePurchaseStats(this.invStore.purchases).pending}`)
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
        }
        .layoutWeight(1)
        .padding({ top: 10, bottom: 10, left: 10, right: 10 })
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(12)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .alignItems(HorizontalAlign.Start)

        Column({ space: 2 }) {
          Text('预计花费')
            .fontSize(11)
            .fontColor($r('app.color.text_muted'))
          Text(formatPurchaseMoney(computePurchaseStats(this.invStore.purchases).estimated))
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.brand_text'))
            .maxLines(1)
        }
        .layoutWeight(1)
        .padding({ top: 10, bottom: 10, left: 10, right: 10 })
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(12)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .alignItems(HorizontalAlign.Start)

        Column({ space: 2 }) {
          Text('本月已花')
            .fontSize(11)
            .fontColor($r('app.color.text_muted'))
          Text(formatPurchaseMoney(computePurchaseStats(this.invStore.purchases).monthSpent))
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.semantic_success_text'))
            .maxLines(1)
        }
        .layoutWeight(1)
        .padding({ top: 10, bottom: 10, left: 10, right: 10 })
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(12)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 6, bottom: 8 })

      // 未放置物品引导条
      if (this.unplacedItemIds.length > 0 && !this.invStore.isReadonly()) {
        Row({ space: 8 }) {
          Text(`刚入库的 ${this.unplacedItemIds.length} 件物品还没放位置`)
            .fontSize(12)
            .fontColor($r('app.color.brand_text'))
            .layoutWeight(1)
          Button('去放置')
            .type(ButtonType.Capsule)
            .height(26)
            .fontSize(11)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .onClick(() => {
              this.openPlaceItems();
            })
          Text('忽略')
            .fontSize(11)
            .fontColor($r('app.color.text_muted'))
            .onClick(() => {
              this.unplacedItemIds = [];
            })
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .margin({ left: 16, right: 16, bottom: 8 })
        .backgroundColor($r('app.color.brand_soft'))
        .borderRadius(10)
      }

      // 快速添加条
      if (!this.invStore.isReadonly()) {
        Row({ space: 8 }) {
          TextInput({ placeholder: '快速添加，如“牛奶 ×2”', text: this.quickText })
            .layoutWeight(1)
            .height(38)
            .fontSize(13)
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_faint'))
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(999)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .padding({ left: 14, right: 14 })
            .onChange((val: string) => {
              this.quickText = val;
            })
            .onSubmit(() => {
              this.submitQuickAdd().catch(() => {});
            })

          Button(this.addingQuick ? '…' : '添加')
            .type(ButtonType.Capsule)
            .height(36)
            .fontSize(12)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .enabled(!this.addingQuick && this.quickText.trim().length > 0)
            .onClick(() => {
              this.submitQuickAdd().catch(() => {});
            })

          Button('详细')
            .type(ButtonType.Capsule)
            .height(36)
            .fontSize(12)
            .fontColor($r('app.color.brand_text'))
            .backgroundColor($r('app.color.brand_soft'))
            .onClick(() => {
              this.openEditor(null);
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 8 })
      }

      // 子切换 + 操作栏
      Row({ space: 8 }) {
        Text(`待购买 (${this.getPending().length})`)
          .fontSize(12)
          .fontWeight(this.subTab === 'pending' ? FontWeight.Bold : FontWeight.Normal)
          .fontColor(this.subTab === 'pending' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
          .backgroundColor(this.subTab === 'pending' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .borderRadius(999)
          .onClick(() => {
            this.subTab = 'pending';
          })

        Text(`已入库 (${this.getReceived().length})`)
          .fontSize(12)
          .fontWeight(this.subTab === 'received' ? FontWeight.Bold : FontWeight.Normal)
          .fontColor(this.subTab === 'received' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
          .backgroundColor(this.subTab === 'received' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .borderRadius(999)
          .onClick(() => {
            this.subTab = 'received';
            this.selectMode = false;
            this.selectedIds = [];
          })

        Blank()

        if (this.subTab === 'pending') {
          Text(this.groupBy === 'category' ? '按分类 ▾' : '按渠道 ▾')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .padding({ left: 8, right: 8, top: 5, bottom: 5 })
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(999)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .onClick(() => {
              this.groupBy = this.groupBy === 'category' ? 'channel' : 'category';
            })

          if (this.getPending().length > 0) {
            Text(this.selectMode ? '取消' : '批量')
              .fontSize(12)
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 8, right: 8, top: 5, bottom: 5 })
              .onClick(() => {
                this.selectMode = !this.selectMode;
                this.selectedIds = [];
              })
          }
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 8 })

      // 列表主体
      Scroll() {
        Column({ space: 12 }) {
          if (this.subTab === 'pending') {
            if (this.getPending().length === 0) {
              Column({ space: 6 }) {
                Text('采购清单是空的')
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_title'))
                Text('在上方输入“牛奶 ×2”快速添加，或给物品设置库存提醒自动补货')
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
              if (!this.selectMode) {
                Row() {
                  Text('逛超市时可把清单发到便签逐项勾选')
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                    .layoutWeight(1)
                  Button('发到便签')
                    .type(ButtonType.Capsule)
                    .height(26)
                    .fontSize(11)
                    .fontColor($r('app.color.brand_text'))
                    .backgroundColor($r('app.color.brand_soft'))
                    .onClick(() => {
                      this.sendToStickyNote().catch(() => {});
                    })
                }
                .width('100%')
              }

              ForEach(this.getPendingGroups(), (group: PurchaseGroup) => {
                Column({ space: 8 }) {
                  Text(`${group.label}（${group.purchases.length}）`)
                    .fontSize(13)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_muted'))
                    .width('100%')

                  ForEach(group.purchases, (p: InventoryPurchase) => {
                    Row({ space: 10 }) {
                      if (this.selectMode) {
                        Checkbox()
                          .select(this.selectedIds.includes(p.id))
                          .selectedColor($r('app.color.brand_primary'))
                          .width(18)
                          .height(18)
                          .onChange(() => {
                            this.toggleSelected(p.id);
                          })
                      }

                      Column({ space: 4 }) {
                        Row({ space: 6 }) {
                          Text(`${p.name} ×${formatInventoryQuantity(p.quantity)}${p.unit}`)
                            .fontSize(14)
                            .fontWeight(FontWeight.Medium)
                            .fontColor($r('app.color.text_title'))
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .layoutWeight(1)

                          if (p.source === 'lowstock') {
                            Text('缺货自动')
                              .fontSize(10)
                              .fontColor($r('app.color.semantic_warning_text'))
                              .backgroundColor($r('app.color.semantic_warning_soft'))
                              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                              .borderRadius(999)
                          } else if (p.itemId !== null) {
                            Text('补货')
                              .fontSize(10)
                              .fontColor($r('app.color.semantic_success_text'))
                              .backgroundColor($r('app.color.semantic_success_soft'))
                              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                              .borderRadius(999)
                          }
                        }
                        .width('100%')

                        Row({ space: 8 }) {
                          if (estimatedPurchaseTotal(p) !== null) {
                            Text(`预计 ${formatPurchaseMoney(estimatedPurchaseTotal(p)!)}`)
                              .fontSize(11)
                              .fontColor($r('app.color.brand_text'))
                          }
                          if (p.channel.trim().length > 0) {
                            Text(p.channel.trim())
                              .fontSize(11)
                              .fontColor($r('app.color.text_muted'))
                          }
                          if (purchaseNeedByHint(p.needBy) !== null) {
                            Text(purchaseNeedByHint(p.needBy)!.text)
                              .fontSize(11)
                              .fontWeight(purchaseNeedByHint(p.needBy)!.late ? FontWeight.Bold : FontWeight.Normal)
                              .fontColor(purchaseNeedByHint(p.needBy)!.late
                                ? $r('app.color.semantic_danger_text')
                                : $r('app.color.semantic_warning_text'))
                          }
                          if (p.assigneeUserId !== null && this.invStore.isFamilySpace()) {
                            Text(`${this.invStore.getOwnerName(p.assigneeUserId)}买`)
                              .fontSize(11)
                              .fontColor($r('app.color.text_faint'))
                          }
                        }
                        .width('100%')

                        if (p.note.trim().length > 0 || p.link.trim().length > 0) {
                          Row({ space: 8 }) {
                            if (p.note.trim().length > 0) {
                              Text(p.note.trim())
                                .fontSize(11)
                                .fontColor($r('app.color.text_faint'))
                                .maxLines(1)
                                .textOverflow({ overflow: TextOverflow.Ellipsis })
                                .layoutWeight(1)
                            }
                            if (p.link.trim().length > 0) {
                              Text('商品链接 ↗')
                                .fontSize(11)
                                .fontColor($r('app.color.brand_text'))
                                .onClick(() => {
                                  this.openExternalLink(p.link.trim());
                                })
                            }
                          }
                          .width('100%')
                        }
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)

                      if (!this.selectMode && !this.invStore.isReadonly()) {
                        Button('买到了')
                          .type(ButtonType.Capsule)
                          .height(30)
                          .fontSize(11)
                          .fontColor($r('app.color.text_on_brand'))
                          .backgroundColor($r('app.color.brand_primary'))
                          .onClick(() => {
                            this.openReceive([p]);
                          })
                      }
                    }
                    .width('100%')
                    .padding(12)
                    .backgroundColor($r('app.color.bg_surface'))
                    .borderRadius(12)
                    .border({ width: 1, color: $r('app.color.border_subtle') })
                    .onClick(() => {
                      if (this.selectMode) {
                        this.toggleSelected(p.id);
                      } else {
                        this.openEditor(p);
                      }
                    })
                  }, (p: InventoryPurchase) => `${p.id}_${p.seq}_${this.selectMode}_${this.selectedIds.includes(p.id)}`)
                }
                .width('100%')
              }, (g: PurchaseGroup) => `${this.groupBy}_${g.key}_${g.purchases.length}`)
            }
          } else {
            // 已入库按月记录
            if (this.getReceived().length === 0) {
              Column({ space: 6 }) {
                Text('还没有已入库的采购记录')
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_title'))
                Text('在待购买清单点击“买到了”完成入库后，会按月统计在这里')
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
              ForEach(this.getMonthGroups(), (mg: PurchaseMonthGroup) => {
                Column({ space: 8 }) {
                  Row() {
                    Text(mg.label)
                      .fontSize(13)
                      .fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.text_title'))
                    Blank()
                    Text(`共 ${formatPurchaseMoney(mg.total)}`)
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.semantic_success_text'))
                  }
                  .width('100%')

                  ForEach(mg.purchases, (p: InventoryPurchase) => {
                    Row({ space: 10 }) {
                      Column({ space: 3 }) {
                        Text(`${p.name} ×${formatInventoryQuantity(p.receivedQuantity ?? p.quantity)}${p.unit}`)
                          .fontSize(14)
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.text_title'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(`${p.purchaseDate ?? '日期未知'}${p.channel.trim().length > 0 ? ` · ${p.channel.trim()}` : ''}`)
                          .fontSize(11)
                          .fontColor($r('app.color.text_muted'))
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)

                      Column({ space: 2 }) {
                        if (p.paidAmount !== null) {
                          Text(formatPurchaseMoney(p.paidAmount))
                            .fontSize(14)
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

                      if (p.receivedItemId !== null && this.invStore.getItemById(p.receivedItemId) !== null) {
                        Text('物品 ›')
                          .fontSize(11)
                          .fontColor($r('app.color.brand_text'))
                          .padding({ left: 6, top: 4, bottom: 4 })
                          .onClick(() => {
                            this.onOpenItem(p.receivedItemId!);
                          })
                      }
                    }
                    .width('100%')
                    .padding(12)
                    .backgroundColor($r('app.color.bg_surface'))
                    .borderRadius(12)
                    .border({ width: 1, color: $r('app.color.border_subtle') })
                    .onClick(() => {
                      this.openEditor(p);
                    })
                  }, (p: InventoryPurchase) => `rec_${p.id}_${p.seq}`)
                }
                .width('100%')
              }, (mg: PurchaseMonthGroup) => `${mg.month}_${mg.purchases.length}_${mg.total}`)
            }
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 32 })
      }
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)

      // 批量操作底部栏
      if (this.selectMode && this.subTab === 'pending') {
        Row({ space: 8 }) {
          Text(`已选 ${this.selectedIds.length} 项`)
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
          Blank()
          Button('发便签')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(11)
            .fontColor($r('app.color.brand_text'))
            .backgroundColor($r('app.color.brand_soft'))
            .enabled(this.selectedIds.length > 0)
            .onClick(() => {
              this.sendToStickyNote().catch(() => {});
            })
          if (!this.invStore.isReadonly()) {
            Button('批量入库')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(11)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .enabled(this.selectedIds.length > 0)
              .onClick(() => {
                this.openReceive(this.getSelectedPending());
              })
            Button('删除')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(11)
              .fontColor($r('app.color.semantic_danger_text'))
              .backgroundColor($r('app.color.semantic_danger_soft'))
              .enabled(this.selectedIds.length > 0)
              .onClick(() => {
                this.confirmBatchDelete();
              })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: Math.max(12, this.appStore.bottomAvoidVp + 6) })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet(this.sheetOpen!!, this.buildSheet(), {
      detents: [SheetSize.LARGE, SheetSize.MEDIUM],
      showClose: false,
      dragBar: true,
      backgroundColor: $r('app.color.bg_canvas'),
      onDisappear: () => {
        this.sheetOpen = false;
        this.activeSheet = 'none';
      }
    })
  }
}
