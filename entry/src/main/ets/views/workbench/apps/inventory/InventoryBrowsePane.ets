import { INVENTORY_UNPLACED } from '../../../../common/constants';
import {
  computeInventoryLocationCounts,
  daysBetweenYmd,
  filterInventoryItems,
  INVENTORY_SORT_LABELS,
  INVENTORY_STATUS_ORDER,
  inventoryAncestry,
  inventoryChildrenMap,
  inventoryLocationPath,
  inventoryMemberName,
  inventoryQuantityText,
  inventoryStatusLabel,
  isInventoryLowStock,
  searchInventoryItems,
  sortInventoryItems,
  todayYmd
} from '../../../../common/inventoryLogic';
import {
  InventoryBatchItemsRequest,
  InventoryCategory,
  InventoryItem,
  InventoryItemFilter,
  InventoryLocation,
  InventoryLocationCounts,
  InventoryMember,
  InventorySearchContext,
  InventorySortKey
} from '../../../../models/inventoryModels';
import {
  InventoryLocationIcon,
  InventoryPhotoThumb,
  InventorySvgIcon,
  INVENTORY_UI_ICON_PATHS
} from '../../../../components/InventoryComponents';
import { AppStore } from '../../../../stores/AppStore';
import { InventoryStore } from '../../../../stores/InventoryStore';
import { InventoryLocationPickerSheet } from './InventoryPickers';

const SORT_KEYS: InventorySortKey[] = ['updated', 'created', 'name', 'expire', 'quantity'];

@ComponentV2
export struct InventoryBrowsePane {
  @Param currentLocationId: string | null = null;
  @Event onChangeLocation: (locationId: string | null) => void = () => {};
  @Event onOpenItem: (itemId: string) => void = () => {};
  @Event onCreateLocation: (parentId: string | null) => void = () => {};
  @Event onEditLocation: (loc: InventoryLocation) => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local query: string = '';
  @Local viewMode: string = 'grid';
  @Local sortKey: InventorySortKey = 'updated';
  @Local categoryId: string | null = null;
  @Local ownerFilter: string = 'all';
  @Local showInactive: boolean = false;
  @Local includeChildren: boolean = false;
  @Local showFilters: boolean = false;

  // 多选批量模式
  @Local selecting: boolean = false;
  @Local selectedIds: string[] = [];
  @Local showBatchMovePicker: boolean = false;
  @Local showBatchStatusMenu: boolean = false;
  @Local batchBusy: boolean = false;

  private buildLocationMap(): Map<string, InventoryLocation> {
    const map = new Map<string, InventoryLocation>();
    for (const loc of this.invStore.locations) {
      map.set(loc.id, loc);
    }
    return map;
  }

  private buildCategoryMap(): Map<string, InventoryCategory> {
    const map = new Map<string, InventoryCategory>();
    for (const cat of this.invStore.categories) {
      map.set(cat.id, cat);
    }
    return map;
  }

  private buildContext(): InventorySearchContext {
    return {
      byId: this.buildLocationMap(),
      categories: this.buildCategoryMap(),
      children: inventoryChildrenMap(this.invStore.locations),
      userId: this.appStore.userId
    };
  }

  private getCounts(): InventoryLocationCounts {
    return computeInventoryLocationCounts(this.invStore.locations, this.invStore.items);
  }

  private getBreadcrumbs(): InventoryLocation[] {
    if (this.currentLocationId === null || this.currentLocationId === INVENTORY_UNPLACED) {
      return [];
    }
    return inventoryAncestry(this.buildLocationMap(), this.currentLocationId);
  }

  private getChildLocations(): InventoryLocation[] {
    if (this.currentLocationId === INVENTORY_UNPLACED) {
      return [];
    }
    const map = inventoryChildrenMap(this.invStore.locations);
    return map.get(this.currentLocationId) ?? [];
  }

  private isSearching(): boolean {
    return this.query.trim().length > 0;
  }

  private getDisplayedItems(): InventoryItem[] {
    const ctx = this.buildContext();
    if (this.isSearching()) {
      return sortInventoryItems(searchInventoryItems(this.invStore.items, this.query, ctx), this.sortKey);
    }
    const filter: InventoryItemFilter = {
      locationId: this.currentLocationId,
      includeChildren: this.currentLocationId !== null && this.currentLocationId !== INVENTORY_UNPLACED
        ? this.includeChildren
        : false,
      categoryId: this.categoryId,
      owner: this.invStore.isFamilySpace() ? this.ownerFilter : 'all',
      showInactive: this.showInactive
    };
    return sortInventoryItems(filterInventoryItems(this.invStore.items, filter, ctx), this.sortKey);
  }

  private getItemBadgeText(item: InventoryItem): string {
    if (item.status === 'lent') {
      return item.lentTo ? `借给 ${item.lentTo}` : '已借出';
    }
    if (item.status === 'used_up' || item.status === 'disposed') {
      return inventoryStatusLabel(item.status);
    }
    if (item.expireDate !== null) {
      const days = daysBetweenYmd(todayYmd(), item.expireDate);
      if (days < 0) {
        return `过期 ${-days} 天`;
      }
      if (days <= 30) {
        return days === 0 ? '今天到期' : `${days} 天后到期`;
      }
    }
    if (isInventoryLowStock(item)) {
      return '库存不足';
    }
    return '';
  }

  private isDangerBadge(item: InventoryItem): boolean {
    if (item.expireDate !== null && daysBetweenYmd(todayYmd(), item.expireDate) < 0) {
      return true;
    }
    return false;
  }

  private toggleSelect(id: string): void {
    if (this.selectedIds.includes(id)) {
      this.selectedIds = this.selectedIds.filter((s: string): boolean => s !== id);
    } else {
      this.selectedIds = this.selectedIds.concat(id);
    }
  }

  private exitSelecting(): void {
    this.selecting = false;
    this.selectedIds = [];
    this.showBatchStatusMenu = false;
  }

  private async batchMove(locationId: string | null): Promise<void> {
    if (this.selectedIds.length === 0 || this.batchBusy) {
      return;
    }
    this.batchBusy = true;
    try {
      const req: InventoryBatchItemsRequest = {
        ids: this.selectedIds.slice(),
        locationId: locationId
      };
      await this.invStore.batchUpdateItems(req);
      this.appStore.showToast(`已移动 ${this.selectedIds.length} 件物品`);
      this.exitSelecting();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '批量移动失败');
    } finally {
      this.batchBusy = false;
    }
  }

  private async batchStatus(status: string): Promise<void> {
    if (this.selectedIds.length === 0 || this.batchBusy) {
      return;
    }
    this.batchBusy = true;
    try {
      const req: InventoryBatchItemsRequest = {
        ids: this.selectedIds.slice(),
        status: status
      };
      await this.invStore.batchUpdateItems(req);
      this.appStore.showToast(`已更新 ${this.selectedIds.length} 件物品状态`);
      this.exitSelecting();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '批量修改失败');
    } finally {
      this.batchBusy = false;
    }
  }

  private async batchDelete(): Promise<void> {
    if (this.selectedIds.length === 0 || this.batchBusy) {
      return;
    }
    this.batchBusy = true;
    try {
      const count = this.selectedIds.length;
      await this.invStore.deleteItems(this.selectedIds.slice());
      this.appStore.showToast(`已将 ${count} 件物品移入回收站`);
      this.exitSelecting();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '批量删除失败');
    } finally {
      this.batchBusy = false;
    }
  }

  @Builder
  private buildBatchMoveSheet() {
    InventoryLocationPickerSheet({
      title: `批量移动 ${this.selectedIds.length} 件物品`,
      selectedId: this.currentLocationId === INVENTORY_UNPLACED ? null : this.currentLocationId,
      allowUnplaced: true,
      unplacedLabel: '未放置',
      onSelect: (id: string | null) => {
        this.batchMove(id);
      },
      onClose: () => {
        this.showBatchMovePicker = false;
      }
    })
  }

  build() {
    Column() {
      // 常驻搜索框
      Row({ space: 8 }) {
        TextInput({ placeholder: '找东西：名称、位置、分类或 #标签', text: this.query })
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
            this.query = val;
          })

        if (this.query.length > 0) {
          Text('清除')
            .fontSize(13)
            .fontColor($r('app.color.brand_text'))
            .onClick(() => {
              this.query = '';
            })
        } else {
          Text(this.showFilters ? '收起筛选' : '筛选')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.showFilters || this.categoryId !== null || this.ownerFilter !== 'all' || this.showInactive
              ? $r('app.color.brand_text')
              : $r('app.color.text_muted'))
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(999)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .onClick(() => {
              this.showFilters = !this.showFilters;
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 6, bottom: 8 })

      Scroll() {
        Column({ space: 12 }) {
          // 筛选面板
          if (this.showFilters && !this.isSearching()) {
            Column({ space: 10 }) {
              // 分类筛选
              Scroll() {
                Row({ space: 6 }) {
                  Text('全部分类')
                    .fontSize(12)
                    .fontColor(this.categoryId === null ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                    .backgroundColor(this.categoryId === null ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                    .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                    .borderRadius(999)
                    .onClick(() => {
                      this.categoryId = null;
                    })
                  ForEach(this.invStore.categories, (cat: InventoryCategory) => {
                    Text(cat.name)
                      .fontSize(12)
                      .fontColor(this.categoryId === cat.id
                        ? $r('app.color.text_on_brand')
                        : $r('app.color.text_primary'))
                      .backgroundColor(this.categoryId === cat.id
                        ? $r('app.color.brand_primary')
                        : $r('app.color.bg_muted'))
                      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                      .borderRadius(999)
                      .onClick(() => {
                        this.categoryId = cat.id;
                      })
                  }, (cat: InventoryCategory) => `flt-${cat.id}-${cat.name}`)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')

              // 归属筛选（家庭空间）
              if (this.invStore.isFamilySpace()) {
                Scroll() {
                  Row({ space: 6 }) {
                    Text('全部归属')
                      .fontSize(12)
                      .fontColor(this.ownerFilter === 'all' ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                      .backgroundColor(this.ownerFilter === 'all' ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                      .borderRadius(999)
                      .onClick(() => {
                        this.ownerFilter = 'all';
                      })
                    Text('我的')
                      .fontSize(12)
                      .fontColor(this.ownerFilter === 'mine' ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                      .backgroundColor(this.ownerFilter === 'mine' ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                      .borderRadius(999)
                      .onClick(() => {
                        this.ownerFilter = 'mine';
                      })
                    Text('家庭公共')
                      .fontSize(12)
                      .fontColor(this.ownerFilter === 'public' ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                      .backgroundColor(this.ownerFilter === 'public' ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                      .borderRadius(999)
                      .onClick(() => {
                        this.ownerFilter = 'public';
                      })
                    ForEach(this.invStore.members, (m: InventoryMember) => {
                      Text(inventoryMemberName(m))
                        .fontSize(12)
                        .fontColor(this.ownerFilter === m.userId ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                        .backgroundColor(this.ownerFilter === m.userId ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                        .borderRadius(999)
                        .onClick(() => {
                          this.ownerFilter = m.userId;
                        })
                    }, (m: InventoryMember) => `own-${m.userId}`)
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width('100%')
              }

              // 排序
              Scroll() {
                Row({ space: 6 }) {
                  ForEach(SORT_KEYS, (key: InventorySortKey) => {
                    Text(INVENTORY_SORT_LABELS[key])
                      .fontSize(12)
                      .fontColor(this.sortKey === key ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                      .backgroundColor(this.sortKey === key ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                      .borderRadius(999)
                      .onClick(() => {
                        this.sortKey = key;
                      })
                  }, (key: InventorySortKey) => key)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')

              // 开关项
              Row({ space: 12 }) {
                Row({ space: 5 }) {
                  Checkbox()
                    .select(this.showInactive)
                    .selectedColor($r('app.color.brand_primary'))
                    .width(16)
                    .height(16)
                    .onChange((val: boolean) => {
                      this.showInactive = val;
                    })
                  Text('含已用完/已处理')
                    .fontSize(12)
                    .fontColor($r('app.color.text_primary'))
                }
                if (this.currentLocationId !== null && this.currentLocationId !== INVENTORY_UNPLACED) {
                  Row({ space: 5 }) {
                    Checkbox()
                      .select(this.includeChildren)
                      .selectedColor($r('app.color.brand_primary'))
                      .width(16)
                      .height(16)
                      .onChange((val: boolean) => {
                        this.includeChildren = val;
                      })
                    Text('包含子位置')
                      .fontSize(12)
                      .fontColor($r('app.color.text_primary'))
                  }
                }
              }
              .width('100%')
            }
            .width('100%')
            .padding(12)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(14)
            .border({ width: 1, color: $r('app.color.border_subtle') })
          }

          // 面包屑导航（非搜索时）
          if (!this.isSearching()) {
            Scroll() {
              Row({ space: 6 }) {
                Text('全部位置')
                  .fontSize(12)
                  .fontWeight(this.currentLocationId === null ? FontWeight.Bold : FontWeight.Regular)
                  .fontColor(this.currentLocationId === null ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .backgroundColor(this.currentLocationId === null ? $r('app.color.brand_soft') : $r('app.color.bg_surface'))
                  .borderRadius(999)
                  .onClick(() => {
                    this.onChangeLocation(null);
                  })

                if (this.currentLocationId === INVENTORY_UNPLACED) {
                  Text('›')
                    .fontSize(12)
                    .fontColor($r('app.color.text_faint'))
                  Text('未放置')
                    .fontSize(12)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.brand_text'))
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                    .backgroundColor($r('app.color.brand_soft'))
                    .borderRadius(999)
                } else {
                  ForEach(this.getBreadcrumbs(), (loc: InventoryLocation) => {
                    Row({ space: 6 }) {
                      Text('›')
                        .fontSize(12)
                        .fontColor($r('app.color.text_faint'))
                      Text(loc.name)
                        .fontSize(12)
                        .fontWeight(this.currentLocationId === loc.id ? FontWeight.Bold : FontWeight.Regular)
                        .fontColor(this.currentLocationId === loc.id
                          ? $r('app.color.brand_text')
                          : $r('app.color.text_primary'))
                        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                        .backgroundColor(this.currentLocationId === loc.id
                          ? $r('app.color.brand_soft')
                          : $r('app.color.bg_surface'))
                        .borderRadius(999)
                        .onClick(() => {
                          this.onChangeLocation(loc.id);
                        })
                    }
                  }, (loc: InventoryLocation) => `crumb-${loc.id}-${loc.name}`)
                }
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')

            // 子位置卡片区
            if (this.currentLocationId !== INVENTORY_UNPLACED) {
              Column({ space: 8 }) {
                Row() {
                  Text(this.currentLocationId === null ? '空间位置' : '下级位置')
                    .fontSize(13)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_title'))
                  Blank()
                  if (!this.invStore.isReadonly()) {
                    Text('+ 新建位置')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.brand_text'))
                      .onClick(() => {
                        this.onCreateLocation(this.currentLocationId);
                      })
                  }
                }
                .width('100%')

                Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
                  ForEach(this.getChildLocations(), (loc: InventoryLocation) => {
                    Row({ space: 8 }) {
                      InventoryLocationIcon({ kind: loc.kind, iconSize: 18, tint: $r('app.color.brand_primary') })
                      Column({ space: 2 }) {
                        Text(loc.name)
                          .fontSize(13)
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.text_title'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(`${this.getCounts().total.get(loc.id) ?? 0} 件`)
                          .fontSize(11)
                          .fontColor($r('app.color.text_muted'))
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)

                      if (!this.invStore.isReadonly()) {
                        Text('⋯')
                          .fontSize(16)
                          .fontColor($r('app.color.text_faint'))
                          .padding({ left: 4, right: 2 })
                          .onClick(() => {
                            this.onEditLocation(loc);
                          })
                      }
                    }
                    .width('48.5%')
                    .padding({ left: 10, right: 8, top: 10, bottom: 10 })
                    .backgroundColor($r('app.color.bg_surface'))
                    .borderRadius(12)
                    .border({ width: 1, color: $r('app.color.border_subtle') })
                    .margin({ bottom: 8 })
                    .onClick(() => {
                      this.onChangeLocation(loc.id);
                    })
                  }, (loc: InventoryLocation) => `loc-${loc.id}-${loc.name}-${loc.seq}-${this.invStore.dataVersion}`)

                  if (this.currentLocationId === null && this.getCounts().unplaced > 0) {
                    Row({ space: 8 }) {
                      InventorySvgIcon({
                        path: INVENTORY_UI_ICON_PATHS['pin'],
                        iconSize: 17,
                        strokeColor: $r('app.color.semantic_warning')
                      })
                      Column({ space: 2 }) {
                        Text('未放置')
                          .fontSize(13)
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.text_title'))
                        Text(`${this.getCounts().unplaced} 件`)
                          .fontSize(11)
                          .fontColor($r('app.color.text_muted'))
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)
                    }
                    .width('48.5%')
                    .padding({ left: 10, right: 8, top: 10, bottom: 10 })
                    .backgroundColor($r('app.color.bg_surface'))
                    .borderRadius(12)
                    .border({ width: 1, color: $r('app.color.border_subtle') })
                    .margin({ bottom: 8 })
                    .onClick(() => {
                      this.onChangeLocation(INVENTORY_UNPLACED);
                    })
                  }
                }
                .width('100%')
              }
              .width('100%')
            }
          }

          // 物品区工具栏
          Row({ space: 8 }) {
            Text(this.isSearching()
              ? `找到 ${this.getDisplayedItems().length} 件物品`
              : `物品（${this.getDisplayedItems().length}）`)
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Blank()

            if (!this.invStore.isReadonly() && this.getDisplayedItems().length > 0) {
              Text(this.selecting ? '完成多选' : '批量管理')
                .fontSize(12)
                .fontColor(this.selecting ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .backgroundColor(this.selecting ? $r('app.color.brand_soft') : $r('app.color.bg_surface'))
                .borderRadius(999)
                .onClick(() => {
                  if (this.selecting) {
                    this.exitSelecting();
                  } else {
                    this.selecting = true;
                  }
                })
            }

            Row({ space: 4 }) {
              Text(this.viewMode === 'grid' ? '列表' : '网格')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
            }
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(999)
            .onClick(() => {
              this.viewMode = this.viewMode === 'grid' ? 'list' : 'grid';
            })
          }
          .width('100%')

          // 物品列表 / 网格
          if (this.getDisplayedItems().length === 0) {
            Column({ space: 6 }) {
              Text(this.isSearching() ? '没有找到匹配的物品' : '这里还没有物品')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Text(this.isSearching() ? '换个名称、位置名或 #标签 试试' : '点击右下角 + 按钮快速拍照录入')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
            }
            .width('100%')
            .padding({ top: 32, bottom: 32 })
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(14)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .alignItems(HorizontalAlign.Center)
          } else if (this.viewMode === 'grid' && !this.isSearching()) {
            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
              ForEach(this.getDisplayedItems(), (item: InventoryItem) => {
                Column({ space: 6 }) {
                  Stack({ alignContent: Alignment.TopEnd }) {
                    InventoryPhotoThumb({
                      spaceId: this.invStore.currentSpaceId,
                      sha256: item.photos.length > 0 ? item.photos[0].thumb : '',
                      fallbackIcon: this.invStore.getCategoryById(item.categoryId)?.icon ?? 'box',
                      thumbWidth: '100%',
                      thumbHeight: 110,
                      cornerRadius: 10
                    })

                    if (this.selecting) {
                      Stack({ alignContent: Alignment.Center }) {
                        if (this.selectedIds.includes(item.id)) {
                          InventorySvgIcon({
                            path: INVENTORY_UI_ICON_PATHS['check'],
                            iconSize: 13,
                            strokeColor: $r('app.color.text_on_brand'),
                            strokeWidth: 2.2
                          })
                        }
                      }
                      .width(22)
                      .height(22)
                      .borderRadius(11)
                      .backgroundColor(this.selectedIds.includes(item.id)
                        ? $r('app.color.brand_primary')
                        : $r('app.color.bg_surface'))
                      .border({ width: 1.5, color: $r('app.color.brand_primary') })
                      .margin({ top: 6, right: 6 })
                    }
                  }
                  .width('100%')

                  Text(item.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_title'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')

                  Row({ space: 4 }) {
                    Text(inventoryQuantityText(item))
                      .fontSize(11)
                      .fontColor($r('app.color.text_muted'))
                    if (this.getItemBadgeText(item).length > 0) {
                      Text(this.getItemBadgeText(item))
                        .fontSize(10)
                        .fontColor(this.isDangerBadge(item)
                          ? $r('app.color.semantic_danger_text')
                          : $r('app.color.semantic_warning_text'))
                        .backgroundColor(this.isDangerBadge(item)
                          ? $r('app.color.semantic_danger_soft')
                          : $r('app.color.semantic_warning_soft'))
                        .padding({ left: 5, right: 5, top: 2, bottom: 2 })
                        .borderRadius(6)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .width('100%')

                  if (this.currentLocationId === null || this.includeChildren) {
                    Text(this.invStore.getLocationPath(item.locationId))
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                  }
                }
                .width('48.5%')
                .padding(8)
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(14)
                .border({
                  width: 1,
                  color: this.selecting && this.selectedIds.includes(item.id)
                    ? $r('app.color.brand_primary')
                    : $r('app.color.border_subtle')
                })
                .margin({ bottom: 10 })
                .onClick(() => {
                  if (this.selecting) {
                    this.toggleSelect(item.id);
                  } else {
                    this.onOpenItem(item.id);
                  }
                })
              }, (item: InventoryItem) => `grid-${item.id}-${item.seq}-${this.selectedIds.includes(item.id)}`)
            }
            .width('100%')
          } else {
            // 列表视图（搜索结果强制列表，突出显示完整位置路径）
            Column({ space: 8 }) {
              ForEach(this.getDisplayedItems(), (item: InventoryItem) => {
                Row({ space: 10 }) {
                  if (this.selecting) {
                    Checkbox()
                      .select(this.selectedIds.includes(item.id))
                      .selectedColor($r('app.color.brand_primary'))
                      .width(18)
                      .height(18)
                      .onChange(() => {
                        this.toggleSelect(item.id);
                      })
                  }
                  InventoryPhotoThumb({
                    spaceId: this.invStore.currentSpaceId,
                    sha256: item.photos.length > 0 ? item.photos[0].thumb : '',
                    fallbackIcon: this.invStore.getCategoryById(item.categoryId)?.icon ?? 'box',
                    thumbWidth: 50,
                    thumbHeight: 50,
                    cornerRadius: 10
                  })
                  Column({ space: 3 }) {
                    Row({ space: 6 }) {
                      Text(item.name)
                        .fontSize(14)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_title'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      Text(inventoryQuantityText(item))
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_primary'))
                    }
                    .width('100%')

                    Row({ space: 4 }) {
                      InventorySvgIcon({
                        path: INVENTORY_UI_ICON_PATHS['pin'],
                        iconSize: 12,
                        strokeColor: $r('app.color.brand_primary')
                      })
                      Text(inventoryLocationPath(this.buildLocationMap(), item.locationId))
                        .fontSize(12)
                        .fontColor($r('app.color.brand_text'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                    }
                    .width('100%')
                    .onClick(() => {
                      if (this.isSearching()) {
                        this.query = '';
                        this.onChangeLocation(item.locationId ?? INVENTORY_UNPLACED);
                      }
                    })

                    Row({ space: 6 }) {
                      Text(this.invStore.getCategoryName(item.categoryId))
                        .fontSize(11)
                        .fontColor($r('app.color.text_faint'))
                      if (this.invStore.isFamilySpace()) {
                        Text(`· ${this.invStore.getOwnerName(item.ownerUserId)}`)
                          .fontSize(11)
                          .fontColor($r('app.color.text_faint'))
                      }
                      if (this.getItemBadgeText(item).length > 0) {
                        Text(this.getItemBadgeText(item))
                          .fontSize(10)
                          .fontColor(this.isDangerBadge(item)
                            ? $r('app.color.semantic_danger_text')
                            : $r('app.color.semantic_warning_text'))
                          .backgroundColor(this.isDangerBadge(item)
                            ? $r('app.color.semantic_danger_soft')
                            : $r('app.color.semantic_warning_soft'))
                          .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                          .borderRadius(6)
                      }
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')
                .padding(10)
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(12)
                .border({
                  width: 1,
                  color: this.selecting && this.selectedIds.includes(item.id)
                    ? $r('app.color.brand_primary')
                    : $r('app.color.border_subtle')
                })
                .onClick(() => {
                  if (this.selecting) {
                    this.toggleSelect(item.id);
                  } else {
                    this.onOpenItem(item.id);
                  }
                })
              }, (item: InventoryItem) => `list-${item.id}-${item.seq}-${this.selectedIds.includes(item.id)}`)
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 92 })
      }
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)

      // 批量操作底部栏
      if (this.selecting) {
        Column({ space: 8 }) {
          if (this.showBatchStatusMenu) {
            Row({ space: 6 }) {
              ForEach(INVENTORY_STATUS_ORDER.filter((s: string): boolean => s !== 'lent'), (st: string) => {
                Text(inventoryStatusLabel(st))
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_muted'))
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .borderRadius(999)
                  .onClick(() => {
                    this.batchStatus(st);
                  })
              }, (st: string) => `batch-st-${st}`)
            }
            .width('100%')
          }

          Row({ space: 8 }) {
            Text(`已选 ${this.selectedIds.length}`)
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Blank()
            Button('移动')
              .type(ButtonType.Capsule)
              .height(32)
              .fontSize(12)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .enabled(this.selectedIds.length > 0 && !this.batchBusy)
              .onClick(() => {
                this.showBatchMovePicker = true;
              })
            Button('改状态')
              .type(ButtonType.Capsule)
              .height(32)
              .fontSize(12)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .enabled(this.selectedIds.length > 0 && !this.batchBusy)
              .onClick(() => {
                this.showBatchStatusMenu = !this.showBatchStatusMenu;
              })
            Button('删除')
              .type(ButtonType.Capsule)
              .height(32)
              .fontSize(12)
              .fontColor($r('app.color.semantic_danger_text'))
              .backgroundColor($r('app.color.semantic_danger_soft'))
              .enabled(this.selectedIds.length > 0 && !this.batchBusy)
              .onClick(() => {
                this.batchDelete();
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet(this.showBatchMovePicker, this.buildBatchMoveSheet(), {
      detents: [SheetSize.LARGE, SheetSize.MEDIUM],
      dragBar: true,
      backgroundColor: $r('app.color.bg_surface'),
      onWillDismiss: (action: DismissSheetAction) => {
        this.showBatchMovePicker = false;
        action.dismiss();
      },
      onDisappear: () => {
        this.showBatchMovePicker = false;
      }
    })
  }
}
