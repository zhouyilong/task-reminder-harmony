import { inventoryLocationKindLabel, inventoryMemberName } from '../../../../common/inventoryLogic';
import { formatChatTimestamp } from '../../../../common/time';
import {
  InventoryActivity,
  InventoryActivityQuery,
  InventoryItem,
  InventoryLocation,
  InventoryMember,
  InventoryTrash
} from '../../../../models/inventoryModels';
import { AppStore } from '../../../../stores/AppStore';
import { InventoryStore } from '../../../../stores/InventoryStore';

@ComponentV2
export struct InventoryActivityPane {
  @Event onOpenItem: (itemId: string) => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local actorId: string = '';
  @Local items: InventoryActivity[] = [];
  @Local hasMore: boolean = false;
  @Local loading: boolean = false;
  @Local errorText: string = '';

  aboutToAppear(): void {
    this.reload();
  }

  @Monitor('invStore.currentSpaceId', 'invStore.dataVersion')
  onSpaceChanged(): void {
    this.reload();
  }

  private async reload(): Promise<void> {
    if (!this.invStore.online || this.invStore.currentSpaceId.length === 0) {
      return;
    }
    this.loading = true;
    this.errorText = '';
    try {
      const query: InventoryActivityQuery = this.actorId.length > 0 ? { actorId: this.actorId } : {};
      const page = await this.invStore.loadActivities(query);
      this.items = page.items;
      this.hasMore = page.hasMore;
    } catch (error) {
      this.errorText = (error as Error).message || '加载动态失败';
    } finally {
      this.loading = false;
    }
  }

  private async loadMore(): Promise<void> {
    if (this.loading || !this.hasMore || this.items.length === 0) {
      return;
    }
    const lastId = this.items[this.items.length - 1].id;
    this.loading = true;
    try {
      const query: InventoryActivityQuery = this.actorId.length > 0
        ? { actorId: this.actorId, before: lastId }
        : { before: lastId };
      const page = await this.invStore.loadActivities(query);
      this.items = this.items.concat(page.items);
      this.hasMore = page.hasMore;
    } catch (error) {
      this.errorText = (error as Error).message || '加载更多动态失败';
    } finally {
      this.loading = false;
    }
  }

  build() {
    Column() {
      // 成员筛选（家庭空间）
      if (this.invStore.isFamilySpace()) {
        Scroll() {
          Row({ space: 8 }) {
            Text('全部成员')
              .fontSize(12)
              .fontColor(this.actorId === '' ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
              .backgroundColor(this.actorId === '' ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
              .padding({ left: 11, right: 11, top: 6, bottom: 6 })
              .borderRadius(999)
              .onClick(() => {
                this.actorId = '';
                this.reload();
              })
            ForEach(this.invStore.members, (m: InventoryMember) => {
              Text(inventoryMemberName(m))
                .fontSize(12)
                .fontColor(this.actorId === m.userId ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                .backgroundColor(this.actorId === m.userId ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
                .padding({ left: 11, right: 11, top: 6, bottom: 6 })
                .borderRadius(999)
                .onClick(() => {
                  this.actorId = m.userId;
                  this.reload();
                })
            }, (m: InventoryMember) => `act-m-${m.userId}`)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .padding({ top: 6, bottom: 10 })
      }

      Scroll() {
        Column({ space: 8 }) {
          if (!this.invStore.online) {
            Text('离线状态无法加载操作动态')
              .fontSize(13)
              .fontColor($r('app.color.text_muted'))
              .padding(24)
              .width('100%')
              .textAlign(TextAlign.Center)
          } else if (this.errorText.length > 0 && this.items.length === 0) {
            Text(this.errorText)
              .fontSize(13)
              .fontColor($r('app.color.semantic_danger_text'))
              .padding(24)
              .width('100%')
              .textAlign(TextAlign.Center)
          } else if (this.items.length === 0 && !this.loading) {
            Text('暂无操作动态')
              .fontSize(13)
              .fontColor($r('app.color.text_faint'))
              .padding(32)
              .width('100%')
              .textAlign(TextAlign.Center)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(14)
              .border({ width: 1, color: $r('app.color.border_subtle') })
          } else {
            ForEach(this.items, (act: InventoryActivity) => {
              Column({ space: 4 }) {
                Row() {
                  Text(act.actorName)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_title'))
                  if (act.targetName.length > 0) {
                    Text(` · ${act.targetName}`)
                      .fontSize(13)
                      .fontColor($r('app.color.brand_text'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                  } else {
                    Blank()
                  }
                  Text(formatChatTimestamp(act.createdAt))
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                }
                .width('100%')

                if (act.summary.length > 0) {
                  Text(act.summary)
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor($r('app.color.text_muted'))
                    .width('100%')
                }
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onClick(() => {
                if (act.targetType === 'item' && act.targetId !== null) {
                  this.onOpenItem(act.targetId);
                }
              })
            }, (act: InventoryActivity) => `${act.id}`)

            if (this.hasMore) {
              Button(this.loading ? '加载中…' : '加载更早动态')
                .type(ButtonType.Capsule)
                .width('100%')
                .height(38)
                .fontSize(13)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .enabled(!this.loading)
                .onClick(() => {
                  this.loadMore();
                })
            }
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 6, bottom: 88 })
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
export struct InventoryTrashSheet {
  @Event onClose: () => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();
  @Local trash: InventoryTrash = { locations: [], items: [] };
  @Local loading: boolean = false;
  @Local busy: boolean = false;
  @Local confirmClearAll: boolean = false;

  aboutToAppear(): void {
    this.load();
  }

  private async load(): Promise<void> {
    if (!this.invStore.online) {
      return;
    }
    this.loading = true;
    try {
      this.trash = await this.invStore.loadTrash();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '加载回收站失败');
    } finally {
      this.loading = false;
    }
  }

  private async restoreItem(item: InventoryItem): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.invStore.restoreItems([item.id]);
      this.appStore.showToast(`已恢复「${item.name}」`);
      await this.load();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '恢复失败');
    } finally {
      this.busy = false;
    }
  }

  private async purgeItem(item: InventoryItem): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.invStore.purgeTrash({ itemIds: [item.id] });
      this.appStore.showToast('已永久删除');
      await this.load();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '删除失败');
    } finally {
      this.busy = false;
    }
  }

  private async restoreLocation(loc: InventoryLocation): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.invStore.restoreLocations([loc.id]);
      this.appStore.showToast(`已恢复位置「${loc.name}」`);
      await this.load();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '恢复位置失败');
    } finally {
      this.busy = false;
    }
  }

  private async purgeLocation(loc: InventoryLocation): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.invStore.purgeTrash({ locationIds: [loc.id] });
      this.appStore.showToast('已永久删除位置');
      await this.load();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '删除失败');
    } finally {
      this.busy = false;
    }
  }

  private async purgeAll(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.invStore.purgeTrash({ all: true });
      this.confirmClearAll = false;
      this.appStore.showToast('回收站已清空');
      await this.load();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '清空失败');
    } finally {
      this.busy = false;
    }
  }

  build() {
    Column({ space: 12 }) {
      Row() {
        Column({ space: 2 }) {
          Text('回收站')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Text('已删除的物品与位置保留 30 天')
            .fontSize(11)
            .fontColor($r('app.color.text_faint'))
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        if ((this.trash.items.length > 0 || this.trash.locations.length > 0) && !this.invStore.isReadonly()) {
          Button('清空')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.semantic_danger_text'))
            .backgroundColor($r('app.color.semantic_danger_soft'))
            .padding({ left: 12, right: 12 })
            .onClick(() => {
              this.confirmClearAll = !this.confirmClearAll;
            })
        }
      }
      .width('100%')
      .padding({ right: 44 })
      .alignItems(VerticalAlign.Center)

      if (this.confirmClearAll) {
        Row({ space: 8 }) {
          Text('确认永久清空回收站？此操作不可撤销')
            .fontSize(12)
            .fontColor($r('app.color.semantic_danger_text'))
            .layoutWeight(1)
          Button('确认清空')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.semantic_danger'))
            .onClick(() => {
              this.purgeAll();
            })
        }
        .width('100%')
        .padding(10)
        .backgroundColor($r('app.color.semantic_danger_soft'))
        .borderRadius(10)
      }

      Scroll() {
        Column({ space: 12 }) {
          if (this.loading) {
            LoadingProgress()
              .width(28)
              .height(28)
              .color($r('app.color.brand_primary'))
              .margin({ top: 32 })
          } else if (this.trash.items.length === 0 && this.trash.locations.length === 0) {
            Text('回收站是空的')
              .fontSize(14)
              .fontColor($r('app.color.text_faint'))
              .padding({ top: 44, bottom: 44 })
              .width('100%')
              .textAlign(TextAlign.Center)
          } else {
            if (this.trash.locations.length > 0) {
              Text(`已删除位置（${this.trash.locations.length}）`)
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
                .width('100%')
              ForEach(this.trash.locations, (loc: InventoryLocation) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(loc.name)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                    Text(inventoryLocationKindLabel(loc.kind))
                      .fontSize(11)
                      .fontColor($r('app.color.text_muted'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Text('恢复')
                    .fontSize(12)
                    .fontColor($r('app.color.brand_text'))
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .onClick(() => {
                      this.restoreLocation(loc);
                    })
                  Text('彻底删除')
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .padding({ left: 4, top: 4, bottom: 4 })
                    .onClick(() => {
                      this.purgeLocation(loc);
                    })
                }
                .width('100%')
                .padding(10)
                .backgroundColor($r('app.color.bg_canvas'))
                .borderRadius(12)
              }, (loc: InventoryLocation) => `tr-loc-${loc.id}`)
            }

            if (this.trash.items.length > 0) {
              Text(`已删除物品（${this.trash.items.length}）`)
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
                .width('100%')
              ForEach(this.trash.items, (item: InventoryItem) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(item.name)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                    if (item.deletedAt !== null) {
                      Text(`删除于 ${formatChatTimestamp(item.deletedAt)}`)
                        .fontSize(11)
                        .fontColor($r('app.color.text_faint'))
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Text('恢复')
                    .fontSize(12)
                    .fontColor($r('app.color.brand_text'))
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .onClick(() => {
                      this.restoreItem(item);
                    })
                  Text('彻底删除')
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .padding({ left: 4, top: 4, bottom: 4 })
                    .onClick(() => {
                      this.purgeItem(item);
                    })
                }
                .width('100%')
                .padding(10)
                .backgroundColor($r('app.color.bg_canvas'))
                .borderRadius(12)
              }, (item: InventoryItem) => `tr-it-${item.id}`)
            }
          }
        }
        .width('100%')
        .padding({ bottom: 20 })
      }
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 16 })
  }
}
