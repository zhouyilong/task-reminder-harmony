import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { INVENTORY_UNPLACED } from '../../../../common/constants';
import { todayYmd } from '../../../../common/inventoryLogic';
import { InventoryItem, InventoryLocation, InventoryPhoto } from '../../../../models/inventoryModels';
import {
  InventoryPhotoPreviewModal,
  InventorySvgIcon,
  INVENTORY_UI_ICON_PATHS
} from '../../../../components/InventoryComponents';
import { AppStore } from '../../../../stores/AppStore';
import { InventoryStore } from '../../../../stores/InventoryStore';
import { InventoryActivityPane, InventoryTrashSheet } from './InventoryActivityTrashPanes';
import { InventoryBrowsePane } from './InventoryBrowsePane';
import { InventoryFamilyPane } from './InventoryFamilyPane';
import { InventoryItemDetailSheet } from './InventoryItemDetailSheet';
import { InventoryItemEditorSheet } from './InventoryItemEditorSheet';
import { InventoryOverviewPane } from './InventoryOverviewPane';
import {
  InventoryCategoryManagerSheet,
  InventoryCreateFamilySheet,
  InventoryLocationEditorSheet,
  InventorySpaceSwitcherSheet
} from './InventoryPickers';
import { InventoryRemindersPane } from './InventoryRemindersPane';
import { InventoryPurchasePane } from './InventoryPurchasePane';

interface SubTabItem {
  key: string;
  label: string;
}

const BASE_SUB_TABS: SubTabItem[] = [
  { key: 'browse', label: '物品' },
  { key: 'overview', label: '概览' },
  { key: 'reminders', label: '提醒' },
  { key: 'activity', label: '动态' },
  { key: 'family', label: '家庭' }
];

const PURCHASE_SUB_TABS: SubTabItem[] = [
  { key: 'browse', label: '物品' },
  { key: 'purchase', label: '采购' },
  { key: 'overview', label: '概览' },
  { key: 'reminders', label: '提醒' },
  { key: 'activity', label: '动态' },
  { key: 'family', label: '家庭' }
];

type ActiveSheetKind = 'none' | 'spaces' | 'createFamily' | 'categories' | 'trash' | 'itemEditor' | 'itemDetail' | 'locationEditor';

@ComponentV2
export struct InventoryAppView {
  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local activeTab: string = 'browse';
  @Local currentLocationId: string | null = null;
  @Local sheetOpen: boolean = false;
  @Local activeSheet: ActiveSheetKind = 'none';
  @Local sheetSessionId: number = 0;
  @Local showMoreActions: boolean = false;

  @Local detailItemId: string = '';
  @Local editingItem: InventoryItem | null = null;

  @Local editingLocation: InventoryLocation | null = null;
  @Local locationParentId: string | null = null;

  @Local previewPhotos: InventoryPhoto[] = [];
  @Local previewIndex: number = 0;
  @Local previewTitle: string = '物品照片';

  private sheetVisibleCount: number = 0;

  aboutToAppear(): void {
    this.invStore.init().then(() => {
      this.consumePendingTarget();
    }).catch(() => {});
  }

  @Monitor('appStore.workbenchTargetVersion', 'invStore.dataVersion')
  onTargetOrDataChange(): void {
    this.consumePendingTarget();
  }

  private consumePendingTarget(): void {
    const target = this.appStore.peekWorkbenchTarget('inventory');
    if (target === null) {
      return;
    }
    if (this.sheetOpen && (this.activeSheet === 'itemEditor' || this.activeSheet === 'locationEditor' ||
      this.activeSheet === 'createFamily')) {
      return;
    }
    this.appStore.consumeWorkbenchTarget('inventory');
    if (target.view === 'reminders') {
      this.activeTab = 'reminders';
    } else if (target.view === 'purchases' && this.invStore.supportsPurchase()) {
      this.activeTab = 'purchase';
    } else if (target.view === 'browse') {
      this.activeTab = 'browse';
    }
    if (target.spaceId !== undefined && target.spaceId.length > 0 && target.spaceId !== this.invStore.currentSpaceId) {
      this.invStore.openSpace(target.spaceId).then(() => {
        if (target.itemId !== undefined && target.itemId.length > 0 &&
          this.invStore.items.some((item: InventoryItem): boolean => item.id === target.itemId)) {
          this.openItemDetail(target.itemId);
        }
      }).catch(() => {});
    } else if (target.itemId !== undefined && target.itemId.length > 0 &&
      this.invStore.items.some((item: InventoryItem): boolean => item.id === target.itemId)) {
      this.openItemDetail(target.itemId);
    }
  }

  @Monitor('invStore.currentSpaceId')
  onSpaceSwitched(): void {
    this.currentLocationId = null;
    if (this.activeSheet === 'itemDetail') {
      this.closeSheet();
    }
  }

  private openSheet(kind: ActiveSheetKind): void {
    this.sheetSessionId++;
    this.activeSheet = kind;
    this.sheetOpen = true;
  }

  private resetSheetState(): void {
    this.activeSheet = 'none';
    this.detailItemId = '';
    this.editingItem = null;
    this.editingLocation = null;
  }

  private closeSheet(): void {
    this.sheetOpen = false;
  }

  private openAddItem(): void {
    if (this.invStore.isReadonly()) {
      this.appStore.showToast('离线状态仅可查看');
      return;
    }
    this.editingItem = null;
    this.openSheet('itemEditor');
  }

  private openItemDetail(itemId: string): void {
    this.detailItemId = itemId;
    this.openSheet('itemDetail');
  }

  private openEditItem(item: InventoryItem): void {
    this.detailItemId = '';
    this.editingItem = item;
    this.openSheet('itemEditor');
  }

  private openCreateLocation(parentId: string | null): void {
    this.editingLocation = null;
    this.locationParentId = parentId;
    this.openSheet('locationEditor');
  }

  private openEditLocation(loc: InventoryLocation): void {
    this.editingLocation = loc;
    this.locationParentId = loc.parentId;
    this.openSheet('locationEditor');
  }

  private getVisibleTabs(): SubTabItem[] {
    return this.appStore.canUseInventoryPurchase ? PURCHASE_SUB_TABS : BASE_SUB_TABS;
  }

  private async exportCsv(): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      const spaceName = (this.invStore.space?.name ?? '物品管理').replace(/[\\/:*?"<>|]/g, '_');
      const fileName = `${spaceName}-${todayYmd()}.csv`;
      const abilityContext = hostContext as common.UIAbilityContext;
      const docPicker = new picker.DocumentViewPicker(abilityContext);
      const saveOptions = new picker.DocumentSaveOptions();
      saveOptions.newFileNames = [fileName];
      const uris = await docPicker.save(saveOptions);
      if (uris.length > 0 && uris[0].length > 0) {
        await this.invStore.exportCsvToUri(uris[0]);
        this.appStore.showToast('CSV 已导出');
      }
    } catch (error) {
      this.appStore.showToast((error as Error).message || '导出 CSV 失败');
    }
  }

  @Builder
  private buildActiveSheet() {
    if (this.activeSheet === 'spaces') {
      InventorySpaceSwitcherSheet({
        onClose: () => {
          this.closeSheet();
        },
        onOpenCreateFamily: () => {
          this.openSheet('createFamily');
        }
      })
    } else if (this.activeSheet === 'createFamily') {
      InventoryCreateFamilySheet({
        onClose: () => {
          this.closeSheet();
        }
      })
    } else if (this.activeSheet === 'categories') {
      InventoryCategoryManagerSheet({
        onClose: () => {
          this.closeSheet();
        }
      })
    } else if (this.activeSheet === 'trash') {
      InventoryTrashSheet({
        onClose: () => {
          this.closeSheet();
        }
      })
    } else if (this.activeSheet === 'itemEditor') {
      InventoryItemEditorSheet({
        editingItem: this.editingItem,
        initialLocationId: this.currentLocationId === INVENTORY_UNPLACED ? null : this.currentLocationId,
        sessionKey: this.sheetSessionId,
        onClose: () => {
          this.closeSheet();
        },
        onSaved: () => {}
      })
    } else if (this.activeSheet === 'itemDetail' && this.detailItemId.length > 0) {
      InventoryItemDetailSheet({
        itemId: this.detailItemId,
        onClose: () => {
          this.closeSheet();
        },
        onEdit: (item: InventoryItem) => {
          this.openEditItem(item);
        },
        onPreviewPhotos: (photos: InventoryPhoto[], index: number) => {
          const item = this.invStore.items.find((it: InventoryItem): boolean => it.id === this.detailItemId);
          this.previewTitle = item !== undefined && item.name.trim().length > 0 ? item.name.trim() : '物品照片';
          this.closeSheet();
          this.previewPhotos = photos;
          this.previewIndex = index;
        },
        onJumpLocation: (locId: string | null) => {
          this.activeTab = 'browse';
          this.currentLocationId = locId ?? INVENTORY_UNPLACED;
        }
      })
    } else if (this.activeSheet === 'locationEditor') {
      InventoryLocationEditorSheet({
        editingLocation: this.editingLocation,
        initialParentId: this.locationParentId,
        sessionKey: this.sheetSessionId,
        onClose: () => {
          this.closeSheet();
        },
        onDeleted: (deletedId: string) => {
          if (this.currentLocationId === deletedId) {
            this.currentLocationId = null;
          }
        }
      })
    }
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        if (this.invStore.phase === 'loading' && this.invStore.space === null) {
          Column({ space: 10 }) {
            LoadingProgress()
              .width(34)
              .height(34)
              .color($r('app.color.brand_primary'))
            Text('正在加载物品管理…')
              .fontSize(14)
              .fontColor($r('app.color.text_muted'))
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        } else if (this.invStore.phase === 'unsupported') {
          Column({ space: 12 }) {
            Text('当前服务端版本不支持物品管理')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Text('请先将云端服务端升级到 v3.2.9 并开启物品管理功能后再使用。')
              .fontSize(13)
              .lineHeight(20)
              .fontColor($r('app.color.text_muted'))
              .textAlign(TextAlign.Center)
            Button('重新检测')
              .type(ButtonType.Capsule)
              .height(38)
              .fontSize(13)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .onClick(() => {
                this.invStore.init(true).catch(() => {});
              })
          }
          .width('100%')
          .height('100%')
          .padding(28)
          .justifyContent(FlexAlign.Center)
        } else if (this.invStore.phase === 'error' && this.invStore.space === null) {
          Column({ space: 12 }) {
            Text('无法加载物品管理')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Text(this.invStore.error || '请检查网络连接后重试')
              .fontSize(13)
              .fontColor($r('app.color.text_muted'))
              .textAlign(TextAlign.Center)
            Button('重试')
              .type(ButtonType.Capsule)
              .height(38)
              .fontSize(13)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .onClick(() => {
                this.invStore.init(true).catch(() => {});
              })
          }
          .width('100%')
          .height('100%')
          .padding(28)
          .justifyContent(FlexAlign.Center)
        } else {
          // 顶部空间切换与工具栏
          Row({ space: 8 }) {
            Row({ space: 6 }) {
              InventorySvgIcon({
                path: this.invStore.isFamilySpace()
                  ? INVENTORY_UI_ICON_PATHS['users']
                  : INVENTORY_UI_ICON_PATHS['user'],
                iconSize: 16,
                strokeColor: $r('app.color.brand_primary')
              })
              Text(this.invStore.space?.name ?? '我的物品')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 150 })
              Text('▾')
                .fontSize(13)
                .fontColor($r('app.color.text_muted'))
              if (this.invStore.invites.length > 0) {
                Text(`${this.invStore.invites.length}`)
                  .fontSize(10)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.semantic_danger'))
                  .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                  .borderRadius(999)
              }
            }
            .height(34)
            .padding({ left: 10, right: 10 })
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(999)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .onClick(() => {
              this.openSheet('spaces');
            })

            Blank()

            if (this.invStore.syncing) {
              LoadingProgress()
                .width(18)
                .height(18)
                .color($r('app.color.brand_primary'))
            }

            Text('更多')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
              .padding({ left: 10, right: 10, top: 7, bottom: 7 })
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(999)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onClick(() => {
                this.showMoreActions = !this.showMoreActions;
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 6 })

          // 快捷工具展开条
          if (this.showMoreActions) {
            Row({ space: 8 }) {
              Text('分类管理')
                .fontSize(12)
                .fontColor($r('app.color.text_primary'))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(999)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onClick(() => {
                  this.showMoreActions = false;
                  this.openSheet('categories');
                })
              Text('回收站')
                .fontSize(12)
                .fontColor($r('app.color.text_primary'))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(999)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onClick(() => {
                  this.showMoreActions = false;
                  this.openSheet('trash');
                })
              Text('导出 CSV')
                .fontSize(12)
                .fontColor($r('app.color.text_primary'))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(999)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onClick(() => {
                  this.showMoreActions = false;
                  this.exportCsv();
                })
              Text('刷新')
                .fontSize(12)
                .fontColor($r('app.color.brand_text'))
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .backgroundColor($r('app.color.brand_soft'))
                .borderRadius(999)
                .onClick(() => {
                  this.showMoreActions = false;
                  this.invStore.refreshCurrentSpace().catch(() => {});
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: 6 })
          }

          // 离线只读横幅
          if (!this.invStore.online) {
            Row({ space: 8 }) {
              Text('离线中，只能查看上次缓存的数据')
                .fontSize(12)
                .fontColor($r('app.color.semantic_warning_text'))
                .layoutWeight(1)
              Text('重试')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_text'))
                .onClick(() => {
                  this.invStore.init(true).catch(() => {});
                })
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .margin({ left: 16, right: 16, bottom: 6 })
            .backgroundColor($r('app.color.semantic_warning_soft'))
            .borderRadius(10)
            .border({ width: 1, color: $r('app.color.semantic_warning_border') })
          }

          // 子导航胶囊栏
          Scroll() {
            Row({ space: 6 }) {
              ForEach(this.getVisibleTabs(), (tab: SubTabItem) => {
                Row({ space: 4 }) {
                  Text(tab.label)
                    .fontSize(13)
                    .fontWeight(this.activeTab === tab.key ? FontWeight.Medium : FontWeight.Regular)
                    .fontColor(this.activeTab === tab.key
                      ? $r('app.color.text_on_brand')
                      : $r('app.color.text_muted'))
                  if (tab.key === 'purchase' && this.invStore.getPendingPurchaseCount() > 0) {
                    Text(`${this.invStore.getPendingPurchaseCount()}`)
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.activeTab === tab.key
                        ? $r('app.color.brand_primary')
                        : $r('app.color.text_on_brand'))
                      .backgroundColor(this.activeTab === tab.key
                        ? $r('app.color.text_on_brand')
                        : $r('app.color.brand_primary'))
                      .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                      .borderRadius(999)
                  } else if (tab.key === 'reminders' && this.invStore.getReminderCount() > 0) {
                    Text(`${this.invStore.getReminderCount()}`)
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.activeTab === tab.key
                        ? $r('app.color.brand_primary')
                        : $r('app.color.text_on_brand'))
                      .backgroundColor(this.activeTab === tab.key
                        ? $r('app.color.text_on_brand')
                        : $r('app.color.semantic_warning'))
                      .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                      .borderRadius(999)
                  }
                }
                .height(34)
                .padding({ left: 12, right: 12 })
                .justifyContent(FlexAlign.Center)
                .backgroundColor(this.activeTab === tab.key
                  ? $r('app.color.brand_primary')
                  : $r('app.color.bg_surface'))
                .borderRadius(10)
                .border({
                  width: 1,
                  color: this.activeTab === tab.key
                    ? $r('app.color.brand_primary')
                    : $r('app.color.border_subtle')
                })
                .onClick(() => {
                  this.activeTab = tab.key;
                })
              }, (tab: SubTabItem) => `${tab.key}-${this.invStore.dataVersion}-${this.activeTab === tab.key}`)
            }
            .padding({ left: 16, right: 16 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
          .padding({ bottom: 6 })

          // 子页面内容
          Column() {
            if (this.activeTab === 'purchase' && this.appStore.canUseInventoryPurchase) {
              InventoryPurchasePane({
                onOpenItem: (id: string) => {
                  this.openItemDetail(id);
                }
              })
            } else if (this.activeTab === 'overview') {
              InventoryOverviewPane({
                onOpenItem: (id: string) => {
                  this.openItemDetail(id);
                },
                onJumpTab: (tab: string) => {
                  this.activeTab = tab;
                }
              })
            } else if (this.activeTab === 'reminders') {
              InventoryRemindersPane({
                onOpenItem: (id: string) => {
                  this.openItemDetail(id);
                }
              })
            } else if (this.activeTab === 'activity') {
              InventoryActivityPane({
                onOpenItem: (id: string) => {
                  this.openItemDetail(id);
                }
              })
            } else if (this.activeTab === 'family') {
              InventoryFamilyPane({
                onOpenCreateFamily: () => {
                  this.openSheet('createFamily');
                },
                onExportCsv: () => {
                  this.exportCsv();
                }
              })
            } else {
              InventoryBrowsePane({
                currentLocationId: this.currentLocationId,
                onChangeLocation: (locId: string | null) => {
                  this.currentLocationId = locId;
                },
                onOpenItem: (id: string) => {
                  this.openItemDetail(id);
                },
                onCreateLocation: (parentId: string | null) => {
                  this.openCreateLocation(parentId);
                },
                onEditLocation: (loc: InventoryLocation) => {
                  this.openEditLocation(loc);
                }
              })
            }
          }
          .layoutWeight(1)
          .width('100%')
        }
      }
      .width('100%')
      .height('100%')

      // 悬浮添加物品按钮（FAB）
      if (this.invStore.phase === 'ready' && !this.invStore.isReadonly() &&
        (this.activeTab === 'browse' || this.activeTab === 'overview')) {
        Button('+')
          .type(ButtonType.Circle)
          .width(52)
          .height(52)
          .fontSize(26)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .shadow({
            radius: 14,
            color: $r('app.color.shadow_float'),
            offsetX: 0,
            offsetY: 5
          })
          .margin({ right: 16, bottom: 18 })
          .onClick(() => {
            this.openAddItem();
          })
      }

      // 全屏照片预览遮罩
      if (this.previewPhotos.length > 0) {
        InventoryPhotoPreviewModal({
          spaceId: this.invStore.currentSpaceId,
          photos: this.previewPhotos,
          initialIndex: this.previewIndex,
          title: this.previewTitle,
          onClose: () => {
            this.previewPhotos = [];
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
    .bindSheet(this.sheetOpen!!, this.buildActiveSheet(), {
      detents: [SheetSize.LARGE, SheetSize.MEDIUM],
      dragBar: true,
      backgroundColor: $r('app.color.bg_surface'),
      onWillAppear: () => {
        this.sheetVisibleCount++;
      },
      onDisappear: () => {
        this.sheetVisibleCount = Math.max(0, this.sheetVisibleCount - 1);
        if (this.sheetVisibleCount === 0) {
          this.sheetOpen = false;
          this.resetSheetState();
        }
      }
    })
  }
}
