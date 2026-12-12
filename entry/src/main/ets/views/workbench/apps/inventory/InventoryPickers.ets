import {
  CATEGORY_ICON_KEYS,
  PRESET_INVENTORY_ROOMS
} from '../../../../common/inventoryIcons';
import {
  buildInventoryLocationTree,
  canMoveInventoryLocation,
  flattenInventoryLocationTree,
  inventoryChildrenMap,
  inventoryLocationDepth,
  inventoryLocationKindLabel,
  inventoryLocationPath,
  validateInventoryCategoryName,
  validateInventoryLocationName,
  validateInventorySpaceName
} from '../../../../common/inventoryLogic';
import { INVENTORY_MAX_FAMILY_SPACES, INVENTORY_MAX_LOCATION_DEPTH } from '../../../../common/constants';
import { generateUuidV4 } from '../../../../common/time';
import {
  InventoryCategory,
  InventoryCategoryCreateRequest,
  InventoryCategoryPatch,
  InventoryCreateFamilyRequest,
  InventoryInvite,
  InventoryLocation,
  InventoryLocationCreateRequest,
  InventoryLocationDeleteMode,
  InventoryLocationPatch,
  InventoryLocationTreeNode,
  InventorySpace
} from '../../../../models/inventoryModels';
import {
  InventoryCategoryIconBadge,
  InventoryLocationIcon,
  InventorySvgIcon,
  INVENTORY_UI_ICON_PATHS
} from '../../../../components/InventoryComponents';
import { AppStore } from '../../../../stores/AppStore';
import { InventoryStore } from '../../../../stores/InventoryStore';

const LOCATION_KINDS: string[] = ['room', 'furniture', 'container', 'area'];

@ComponentV2
export struct InventorySpaceSwitcherSheet {
  @Event onClose: () => void = () => {};
  @Event onOpenCreateFamily: () => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();
  @Local busyId: string = '';

  private familyCount(): number {
    return this.invStore.spaces.filter((s: InventorySpace): boolean => s.kind === 'family').length;
  }

  private async handleAccept(invite: InventoryInvite): Promise<void> {
    if (this.busyId.length > 0) {
      return;
    }
    this.busyId = invite.id;
    try {
      await this.invStore.acceptInvite(invite.id);
      this.appStore.showToast(`已加入「${invite.spaceName}」`);
      this.onClose();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '同意邀请失败');
    } finally {
      this.busyId = '';
    }
  }

  private async handleDecline(invite: InventoryInvite): Promise<void> {
    if (this.busyId.length > 0) {
      return;
    }
    this.busyId = invite.id;
    try {
      await this.invStore.declineInvite(invite.id);
      this.appStore.showToast('已拒绝邀请');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '拒绝邀请失败');
    } finally {
      this.busyId = '';
    }
  }

  build() {
    Column({ space: 14 }) {
      Row() {
        Text('切换空间')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
      }
      .width('100%')
      .height(32)
      .padding({ right: 44 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 14 }) {
          // 待处理邀请
          if (this.invStore.invites.length > 0) {
            Column({ space: 8 }) {
              Text(`待处理邀请（${this.invStore.invites.length}）`)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.semantic_warning_text'))
                .width('100%')

              ForEach(this.invStore.invites, (invite: InventoryInvite) => {
                Column({ space: 8 }) {
                  Row({ space: 8 }) {
                    Text(invite.spaceName)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                      .layoutWeight(1)
                    Text(`${invite.memberCount} 人`)
                      .fontSize(11)
                      .fontColor($r('app.color.text_muted'))
                  }
                  .width('100%')

                  Text(`${invite.inviterName} 邀请你加入该家庭空间`)
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                    .width('100%')

                  Row({ space: 10 }) {
                    Button('同意加入')
                      .type(ButtonType.Capsule)
                      .height(32)
                      .fontSize(12)
                      .fontColor($r('app.color.text_on_brand'))
                      .backgroundColor($r('app.color.brand_primary'))
                      .enabled(!this.invStore.isReadonly() && this.busyId.length === 0)
                      .onClick(() => {
                        this.handleAccept(invite);
                      })
                    Button('拒绝')
                      .type(ButtonType.Capsule)
                      .height(32)
                      .fontSize(12)
                      .fontColor($r('app.color.text_primary'))
                      .backgroundColor($r('app.color.bg_muted'))
                      .enabled(!this.invStore.isReadonly() && this.busyId.length === 0)
                      .onClick(() => {
                        this.handleDecline(invite);
                      })
                  }
                  .width('100%')
                }
                .width('100%')
                .padding(12)
                .backgroundColor($r('app.color.semantic_warning_soft'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.semantic_warning_border') })
              }, (invite: InventoryInvite) => invite.id)
            }
            .width('100%')
          }

          // 空间列表
          Column({ space: 8 }) {
            ForEach(this.invStore.spaces, (space: InventorySpace) => {
              Row({ space: 12 }) {
                Stack({ alignContent: Alignment.Center }) {
                  InventorySvgIcon({
                    path: space.kind === 'family' ? INVENTORY_UI_ICON_PATHS['users'] : INVENTORY_UI_ICON_PATHS['user'],
                    iconSize: 18,
                    strokeColor: this.invStore.currentSpaceId === space.id
                      ? $r('app.color.text_on_brand')
                      : $r('app.color.brand_primary')
                  })
                }
                .width(38)
                .height(38)
                .borderRadius(11)
                .backgroundColor(this.invStore.currentSpaceId === space.id
                  ? $r('app.color.brand_primary')
                  : $r('app.color.brand_soft'))

                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text(space.name)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(space.kind === 'family' ? '家庭' : '个人')
                      .fontSize(10)
                      .fontColor(space.kind === 'family' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                      .backgroundColor(space.kind === 'family' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(999)
                  }
                  Text(space.kind === 'family'
                    ? `${space.memberCount} 位成员 · ${space.itemCount} 件物品`
                    : `仅自己可见 · ${space.itemCount} 件物品`)
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (this.invStore.currentSpaceId === space.id) {
                  InventorySvgIcon({
                    path: INVENTORY_UI_ICON_PATHS['check'],
                    iconSize: 18,
                    strokeColor: $r('app.color.brand_primary')
                  })
                }
              }
              .width('100%')
              .padding(12)
              .backgroundColor(this.invStore.currentSpaceId === space.id
                ? $r('app.color.brand_soft')
                : $r('app.color.bg_canvas'))
              .borderRadius(14)
              .border({
                width: 1,
                color: this.invStore.currentSpaceId === space.id
                  ? $r('app.color.brand_border')
                  : $r('app.color.border_subtle')
              })
              .onClick(() => {
                if (this.invStore.currentSpaceId !== space.id) {
                  this.invStore.openSpace(space.id).catch((err: Error) => {
                    this.appStore.showToast(err.message || '切换空间失败');
                  });
                }
                this.onClose();
              })
            }, (space: InventorySpace) => `${space.id}-${space.name}-${space.itemCount}-${space.memberCount}`)
          }
          .width('100%')

          // 创建家庭按钮
          if (this.familyCount() < INVENTORY_MAX_FAMILY_SPACES) {
            Button('+ 创建家庭空间')
              .type(ButtonType.Capsule)
              .width('100%')
              .height(42)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_text'))
              .backgroundColor($r('app.color.brand_soft'))
              .border({ width: 1, color: $r('app.color.brand_border') })
              .enabled(!this.invStore.isReadonly())
              .onClick(() => {
                this.onOpenCreateFamily();
              })
          } else {
            Text(`最多可加入 ${INVENTORY_MAX_FAMILY_SPACES} 个家庭空间`)
              .fontSize(12)
              .fontColor($r('app.color.text_faint'))
              .width('100%')
              .textAlign(TextAlign.Center)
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

@ComponentV2
export struct InventoryCreateFamilySheet {
  @Event onClose: () => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();
  @Local name: string = '';
  @Local selectedRooms: string[] = ['客厅', '主卧', '厨房', '卫生间'];
  @Local importPersonal: boolean = false;
  @Local submitting: boolean = false;
  @Local errorMessage: string = '';

  private toggleRoom(room: string): void {
    if (this.selectedRooms.includes(room)) {
      this.selectedRooms = this.selectedRooms.filter((r: string): boolean => r !== room);
    } else {
      this.selectedRooms = this.selectedRooms.concat(room);
    }
  }

  private async submit(): Promise<void> {
    if (this.submitting) {
      return;
    }
    let cleanName = '';
    try {
      cleanName = validateInventorySpaceName(this.name);
    } catch (error) {
      this.errorMessage = (error as Error).message;
      return;
    }
    this.errorMessage = '';
    this.submitting = true;
    try {
      const request: InventoryCreateFamilyRequest = {
        id: generateUuidV4(),
        name: cleanName,
        rooms: this.selectedRooms.slice(),
        importPersonal: this.importPersonal
      };
      await this.invStore.createFamily(request);
      this.appStore.showToast(`已创建家庭「${cleanName}」`);
      this.onClose();
    } catch (error) {
      this.errorMessage = (error as Error).message || '创建家庭失败';
    } finally {
      this.submitting = false;
    }
  }

  build() {
    Column({ space: 14 }) {
      Row() {
        Text('创建家庭空间')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
      }
      .width('100%')
      .height(32)
      .padding({ right: 44 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 16 }) {
          Column({ space: 6 }) {
            Text('家庭名称')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            TextInput({ placeholder: '例如：我家、爸妈家', text: this.name })
              .width('100%')
              .height(42)
              .fontSize(14)
              .fontColor($r('app.color.text_primary'))
              .placeholderColor($r('app.color.text_faint'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(10)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onChange((v: string) => {
                this.name = v;
                this.errorMessage = '';
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Column({ space: 8 }) {
            Text('一键生成常见房间（可多选）')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(PRESET_INVENTORY_ROOMS, (room: string) => {
                Text(room)
                  .fontSize(13)
                  .fontColor(this.selectedRooms.includes(room)
                    ? $r('app.color.text_on_brand')
                    : $r('app.color.text_primary'))
                  .backgroundColor(this.selectedRooms.includes(room)
                    ? $r('app.color.brand_primary')
                    : $r('app.color.bg_muted'))
                  .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                  .borderRadius(999)
                  .margin({ right: 8, bottom: 8 })
                  .onClick(() => {
                    this.toggleRoom(room);
                  })
              }, (room: string) => room)
            }
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Row({ space: 10 }) {
            Column({ space: 3 }) {
              Text('将个人空间的物品和位置一并移入')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title'))
              Text('移入后你的个人空间会被清空，家庭成员均可见')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            Toggle({ type: ToggleType.Switch, isOn: this.importPersonal })
              .selectedColor($r('app.color.brand_primary'))
              .onChange((isOn: boolean) => {
                this.importPersonal = isOn;
              })
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('app.color.bg_canvas'))
          .borderRadius(12)
          .border({ width: 1, color: $r('app.color.border_subtle') })

          if (this.errorMessage.length > 0) {
            Text(this.errorMessage)
              .fontSize(12)
              .fontColor($r('app.color.semantic_danger_text'))
              .width('100%')
          }

          Button(this.submitting ? '正在创建…' : '创建家庭')
            .type(ButtonType.Capsule)
            .width('100%')
            .height(44)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .enabled(!this.submitting && this.name.trim().length > 0)
            .onClick(() => {
              this.submit();
            })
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

@ComponentV2
export struct InventoryLocationPickerSheet {
  @Param title: string = '选择位置';
  @Param selectedId: string | null = null;
  @Param allowUnplaced: boolean = true;
  @Param unplacedLabel: string = '未放置（顶层）';
  @Param movingLocationId: string = '';
  @Param maxAllowedDepth: number = INVENTORY_MAX_LOCATION_DEPTH;
  @Param showBackButton: boolean = false;
  @Event onSelect: (locationId: string | null) => void = () => {};
  @Event onClose: () => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local keyword: string = '';

  private buildLocationMap(): Map<string, InventoryLocation> {
    const map = new Map<string, InventoryLocation>();
    for (const loc of this.invStore.locations) {
      map.set(loc.id, loc);
    }
    return map;
  }

  private isSelectable(locId: string): boolean {
    const byId = this.buildLocationMap();
    const children = inventoryChildrenMap(this.invStore.locations);
    if (this.movingLocationId.length > 0) {
      return canMoveInventoryLocation(byId, children, this.movingLocationId, locId);
    }
    return inventoryLocationDepth(byId, locId) <= this.maxAllowedDepth;
  }

  private getRows(): InventoryLocationTreeNode[] {
    const tree = buildInventoryLocationTree(this.invStore.locations);
    const allIds = new Set<string>(this.invStore.locations.map<string>((l: InventoryLocation): string => l.id));
    const flat = flattenInventoryLocationTree(tree, allIds);
    const q = this.keyword.trim().toLowerCase();
    if (q.length === 0) {
      return flat;
    }
    const byId = this.buildLocationMap();
    return flat.filter((node: InventoryLocationTreeNode): boolean => {
      const path = inventoryLocationPath(byId, node.location.id).toLowerCase();
      return node.location.name.toLowerCase().includes(q) || path.includes(q);
    });
  }

  private getRecentLocations(): InventoryLocation[] {
    if (this.movingLocationId.length > 0 || this.keyword.trim().length > 0) {
      return [];
    }
    const byId = this.buildLocationMap();
    const out: InventoryLocation[] = [];
    for (const id of this.invStore.recentLocationIds) {
      const loc = byId.get(id);
      if (loc !== undefined && this.isSelectable(id)) {
        out.push(loc);
      }
    }
    return out;
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        if (this.showBackButton) {
          Text('‹ 返回')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .backgroundColor($r('app.color.brand_soft'))
            .borderRadius(999)
            .onClick(() => {
              this.onClose();
            })
        }
        Text(this.title)
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .height(32)
      .padding({ right: 44 })
      .alignItems(VerticalAlign.Center)

      TextInput({ placeholder: '搜索位置名称…', text: this.keyword })
        .width('100%')
        .height(40)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_faint'))
        .backgroundColor($r('app.color.bg_input'))
        .borderRadius(999)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .padding({ left: 14, right: 14 })
        .onChange((val: string) => {
          this.keyword = val;
        })

      Scroll() {
        Column({ space: 8 }) {
          if (this.getRecentLocations().length > 0) {
            Column({ space: 6 }) {
              Text('最近使用')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.getRecentLocations(), (loc: InventoryLocation) => {
                  Text(loc.name)
                    .fontSize(12)
                    .fontColor(this.selectedId === loc.id
                      ? $r('app.color.text_on_brand')
                      : $r('app.color.brand_text'))
                    .backgroundColor(this.selectedId === loc.id
                      ? $r('app.color.brand_primary')
                      : $r('app.color.brand_soft'))
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                    .borderRadius(999)
                    .margin({ right: 8, bottom: 6 })
                    .onClick(() => {
                      this.onSelect(loc.id);
                      this.onClose();
                    })
                }, (loc: InventoryLocation) => `recent-loc-${loc.id}`)
              }
              .width('100%')
            }
            .width('100%')
            .padding({ bottom: 4 })
          }

          if (this.allowUnplaced) {
            Row({ space: 10 }) {
              InventorySvgIcon({
                path: INVENTORY_UI_ICON_PATHS['pin'],
                iconSize: 16,
                strokeColor: $r('app.color.text_muted')
              })
              Text(this.unplacedLabel)
                .fontSize(14)
                .fontColor($r('app.color.text_title'))
                .layoutWeight(1)
              if (this.selectedId === null) {
                InventorySvgIcon({
                  path: INVENTORY_UI_ICON_PATHS['check'],
                  iconSize: 16,
                  strokeColor: $r('app.color.brand_primary')
                })
              }
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 11, bottom: 11 })
            .backgroundColor(this.selectedId === null ? $r('app.color.brand_soft') : $r('app.color.bg_canvas'))
            .borderRadius(12)
            .onClick(() => {
              this.onSelect(null);
              this.onClose();
            })
          }

          ForEach(this.getRows(), (node: InventoryLocationTreeNode) => {
            Row({ space: 8 }) {
              InventoryLocationIcon({
                kind: node.location.kind,
                iconSize: 16,
                tint: this.isSelectable(node.location.id)
                  ? $r('app.color.brand_primary')
                  : $r('app.color.text_faint')
              })
              Column({ space: 2 }) {
                Text(node.location.name)
                  .fontSize(14)
                  .fontColor(this.isSelectable(node.location.id)
                    ? $r('app.color.text_title')
                    : $r('app.color.text_faint'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (this.keyword.trim().length > 0) {
                  Text(this.invStore.getLocationPath(node.location.id))
                    .fontSize(11)
                    .fontColor($r('app.color.text_muted'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Text(inventoryLocationKindLabel(node.location.kind))
                .fontSize(11)
                .fontColor($r('app.color.text_faint'))

              if (this.selectedId === node.location.id) {
                InventorySvgIcon({
                  path: INVENTORY_UI_ICON_PATHS['check'],
                  iconSize: 16,
                  strokeColor: $r('app.color.brand_primary')
                })
              }
            }
            .width('100%')
            .padding({
              left: 12 + (this.keyword.trim().length > 0 ? 0 : Math.min(node.depth - 1, 5) * 16),
              right: 12,
              top: 10,
              bottom: 10
            })
            .backgroundColor(this.selectedId === node.location.id
              ? $r('app.color.brand_soft')
              : $r('app.color.bg_canvas'))
            .borderRadius(12)
            .opacity(this.isSelectable(node.location.id) ? 1 : 0.45)
            .onClick(() => {
              if (!this.isSelectable(node.location.id)) {
                return;
              }
              this.onSelect(node.location.id);
              this.onClose();
            })
          }, (node: InventoryLocationTreeNode) => `${node.location.id}-${node.depth}-${node.location.name}`)

          if (this.getRows().length === 0) {
            Text('暂无可选位置')
              .fontSize(13)
              .fontColor($r('app.color.text_muted'))
              .padding({ top: 24, bottom: 24 })
              .width('100%')
              .textAlign(TextAlign.Center)
          }
        }
        .width('100%')
        .padding({ bottom: 24 })
      }
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_surface'))
    .padding({ left: 16, right: 16, top: 12, bottom: 16 })
  }
}

@ComponentV2
export struct InventoryLocationEditorSheet {
  @Param editingLocation: InventoryLocation | null = null;
  @Param initialParentId: string | null = null;
  @Param sessionKey: number = 0;
  @Event onClose: () => void = () => {};
  @Event onDeleted: (deletedId: string) => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();
  @Local name: string = '';
  @Local kind: string = 'room';
  @Local parentId: string | null = null;
  @Local note: string = '';
  @Local showParentPicker: boolean = false;
  @Local showDeleteConfirm: boolean = false;
  @Local saving: boolean = false;
  @Local errorMessage: string = '';

  aboutToAppear(): void {
    this.initForm();
  }

  @Monitor('sessionKey')
  onSessionChanged(): void {
    this.initForm();
  }

  private initForm(): void {
    this.showParentPicker = false;
    this.showDeleteConfirm = false;
    this.errorMessage = '';
    if (this.editingLocation !== null) {
      this.name = this.editingLocation.name;
      this.kind = this.editingLocation.kind;
      this.parentId = this.editingLocation.parentId;
      this.note = this.editingLocation.note;
    } else {
      this.name = '';
      this.note = '';
      this.parentId = this.initialParentId;
      this.kind = this.initialParentId === null ? 'room' : 'container';
    }
  }

  private clearInputFocus(): void {
    try {
      this.getUIContext().getFocusController().clearFocus();
    } catch (_err) {
      // ignore focus clear failure
    }
  }

  private async save(): Promise<void> {
    if (this.saving) {
      return;
    }
    let cleanName = '';
    try {
      cleanName = validateInventoryLocationName(this.name);
    } catch (error) {
      this.errorMessage = (error as Error).message;
      return;
    }
    this.errorMessage = '';
    this.saving = true;
    try {
      if (this.editingLocation === null) {
        const req: InventoryLocationCreateRequest = {
          id: generateUuidV4(),
          parentId: this.parentId,
          name: cleanName,
          kind: this.kind,
          note: this.note.trim()
        };
        await this.invStore.createLocation(req);
        this.appStore.showToast(`已新建位置「${cleanName}」`);
      } else {
        const patch: InventoryLocationPatch = {
          name: cleanName,
          kind: this.kind,
          parentId: this.parentId,
          note: this.note.trim()
        };
        await this.invStore.updateLocation(this.editingLocation.id, patch);
        this.appStore.showToast('位置已更新');
      }
      this.clearInputFocus();
      this.onClose();
    } catch (error) {
      this.errorMessage = (error as Error).message || '保存位置失败';
    } finally {
      this.saving = false;
    }
  }

  private async deleteCurrent(mode: InventoryLocationDeleteMode): Promise<void> {
    if (this.editingLocation === null || this.saving) {
      return;
    }
    const id = this.editingLocation.id;
    this.saving = true;
    try {
      await this.invStore.deleteLocation(id, mode);
      this.appStore.showToast(mode === 'cascade' ? '位置与内部物品已移入回收站' : '位置已删除，物品已移至上一级');
      this.onDeleted(id);
      this.clearInputFocus();
      this.onClose();
    } catch (error) {
      this.errorMessage = (error as Error).message || '删除位置失败';
    } finally {
      this.saving = false;
      this.showDeleteConfirm = false;
    }
  }

  build() {
    Stack() {
      Column({ space: 14 }) {
      Row() {
        Text(this.editingLocation === null ? '新建位置' : '编辑位置')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
      }
      .width('100%')
      .height(32)
      .padding({ right: 44 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 14 }) {
          Column({ space: 6 }) {
            Text('位置名称')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            TextInput({ placeholder: '例如：主卧、衣柜、第二层抽屉', text: this.name })
              .width('100%')
              .height(42)
              .fontSize(14)
              .fontColor($r('app.color.text_primary'))
              .placeholderColor($r('app.color.text_faint'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(10)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onChange((val: string) => {
                this.name = val;
                this.errorMessage = '';
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Column({ space: 6 }) {
            Text('位置类型')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Row({ space: 8 }) {
              ForEach(LOCATION_KINDS, (k: string) => {
                Row({ space: 5 }) {
                  InventoryLocationIcon({
                    kind: k,
                    iconSize: 15,
                    tint: this.kind === k ? $r('app.color.text_on_brand') : $r('app.color.text_muted')
                  })
                  Text(inventoryLocationKindLabel(k))
                    .fontSize(12)
                    .fontColor(this.kind === k ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                }
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .backgroundColor(this.kind === k ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                .borderRadius(10)
                .onClick(() => {
                  this.kind = k;
                })
              }, (k: string) => k)
            }
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Row({ space: 8 }) {
            Text('上级位置')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Blank()
            Text(this.parentId === null ? '顶层（无上级）' : this.invStore.getLocationPath(this.parentId))
              .fontSize(13)
              .fontColor($r('app.color.brand_text'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: '62%' })
            Text('›')
              .fontSize(16)
              .fontColor($r('app.color.text_faint'))
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('app.color.bg_canvas'))
          .borderRadius(12)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .onClick(() => {
            this.showParentPicker = true;
          })

          Column({ space: 6 }) {
            Text('备注（可选）')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            TextArea({ placeholder: '例如：门后左手边白色箱子', text: this.note })
              .width('100%')
              .height(78)
              .fontSize(14)
              .fontColor($r('app.color.text_primary'))
              .placeholderColor($r('app.color.text_faint'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(10)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onChange((val: string) => {
                this.note = val;
              })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          if (this.errorMessage.length > 0) {
            Text(this.errorMessage)
              .fontSize(12)
              .fontColor($r('app.color.semantic_danger_text'))
              .width('100%')
          }

          Button(this.saving ? '正在保存…' : '保存位置')
            .type(ButtonType.Capsule)
            .width('100%')
            .height(44)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .enabled(!this.saving && !this.invStore.isReadonly())
            .onClick(() => {
              this.save();
            })

          if (this.editingLocation !== null && !this.invStore.isReadonly()) {
            if (!this.showDeleteConfirm) {
              Button('删除此位置')
                .type(ButtonType.Capsule)
                .width('100%')
                .height(40)
                .fontSize(14)
                .fontColor($r('app.color.semantic_danger_text'))
                .backgroundColor($r('app.color.semantic_danger_soft'))
                .border({ width: 1, color: $r('app.color.semantic_danger_border') })
                .onClick(() => {
                  this.showDeleteConfirm = true;
                })
            } else {
              Column({ space: 8 }) {
                Text('删除位置时，其中的子位置与物品如何处理？')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .width('100%')
                Row({ space: 8 }) {
                  Button('移到上一级')
                    .type(ButtonType.Capsule)
                    .layoutWeight(1)
                    .height(36)
                    .fontSize(12)
                    .fontColor($r('app.color.text_on_brand'))
                    .backgroundColor($r('app.color.brand_primary'))
                    .onClick(() => {
                      this.deleteCurrent('lift');
                    })
                  Button('一并进回收站')
                    .type(ButtonType.Capsule)
                    .layoutWeight(1)
                    .height(36)
                    .fontSize(12)
                    .fontColor($r('app.color.text_on_brand'))
                    .backgroundColor($r('app.color.semantic_danger'))
                    .onClick(() => {
                      this.deleteCurrent('cascade');
                    })
                }
                .width('100%')
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.semantic_danger_soft'))
              .borderRadius(12)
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
      .visibility(this.showParentPicker ? Visibility.None : Visibility.Visible)

      if (this.showParentPicker) {
        InventoryLocationPickerSheet({
          title: '选择上级位置',
          selectedId: this.parentId,
          allowUnplaced: true,
          unplacedLabel: '顶层（无上级）',
          movingLocationId: this.editingLocation?.id ?? '',
          maxAllowedDepth: INVENTORY_MAX_LOCATION_DEPTH - 1,
          showBackButton: true,
          onSelect: (id: string | null) => {
            this.parentId = id;
          },
          onClose: () => {
            this.showParentPicker = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}

@ComponentV2
export struct InventoryCategoryManagerSheet {
  @Event onClose: () => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();
  @Local editingId: string = '';
  @Local name: string = '';
  @Local icon: string = 'box';
  @Local saving: boolean = false;
  @Local errorMessage: string = '';

  private startCreate(): void {
    this.editingId = '';
    this.name = '';
    this.icon = 'box';
    this.errorMessage = '';
  }

  private startEdit(cat: InventoryCategory): void {
    this.editingId = cat.id;
    this.name = cat.name;
    this.icon = cat.icon;
    this.errorMessage = '';
  }

  private async submit(): Promise<void> {
    if (this.saving) {
      return;
    }
    let cleanName = '';
    try {
      cleanName = validateInventoryCategoryName(this.name);
    } catch (error) {
      this.errorMessage = (error as Error).message;
      return;
    }
    this.saving = true;
    this.errorMessage = '';
    try {
      if (this.editingId.length === 0) {
        const req: InventoryCategoryCreateRequest = {
          id: generateUuidV4(),
          name: cleanName,
          icon: this.icon
        };
        await this.invStore.createCategory(req);
        this.appStore.showToast(`已新增分类「${cleanName}」`);
      } else {
        const patch: InventoryCategoryPatch = {
          name: cleanName,
          icon: this.icon
        };
        await this.invStore.updateCategory(this.editingId, patch);
        this.appStore.showToast('分类已保存');
      }
      this.startCreate();
    } catch (error) {
      this.errorMessage = (error as Error).message || '保存分类失败';
    } finally {
      this.saving = false;
    }
  }

  private async removeCategory(cat: InventoryCategory): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    try {
      await this.invStore.deleteCategory(cat.id);
      if (this.editingId === cat.id) {
        this.startCreate();
      }
      this.appStore.showToast(`已删除分类「${cat.name}」`);
    } catch (error) {
      this.appStore.showToast((error as Error).message || '删除分类失败');
    } finally {
      this.saving = false;
    }
  }

  build() {
    Column({ space: 12 }) {
      Row() {
        Text('分类管理')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
      }
      .width('100%')
      .height(32)
      .padding({ right: 44 })
      .alignItems(VerticalAlign.Center)

      // 新增/编辑区
      if (!this.invStore.isReadonly()) {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            TextInput({
              placeholder: this.editingId.length > 0 ? '修改分类名称（≤10字）' : '新建分类名称（≤10字）',
              text: this.name
            })
              .layoutWeight(1)
              .height(40)
              .fontSize(14)
              .fontColor($r('app.color.text_primary'))
              .placeholderColor($r('app.color.text_faint'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(10)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onChange((val: string) => {
                this.name = val;
                this.errorMessage = '';
              })

            Button(this.editingId.length > 0 ? '更新' : '添加')
              .type(ButtonType.Capsule)
              .height(40)
              .fontSize(13)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .enabled(!this.saving && this.name.trim().length > 0)
              .onClick(() => {
                this.submit();
              })

            if (this.editingId.length > 0) {
              Text('取消')
                .fontSize(13)
                .fontColor($r('app.color.text_muted'))
                .onClick(() => {
                  this.startCreate();
                })
            }
          }
          .width('100%')

          Scroll() {
            Row({ space: 8 }) {
              ForEach(CATEGORY_ICON_KEYS, (key: string) => {
                Stack({ alignContent: Alignment.Center }) {
                  InventoryCategoryIconBadge({ icon: key, boxSize: 34, radius: 9 })
                }
                .padding(2)
                .borderRadius(11)
                .border({
                  width: 2,
                  color: this.icon === key ? $r('app.color.brand_primary') : Color.Transparent
                })
                .onClick(() => {
                  this.icon = key;
                })
              }, (key: string) => key)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')

          if (this.errorMessage.length > 0) {
            Text(this.errorMessage)
              .fontSize(12)
              .fontColor($r('app.color.semantic_danger_text'))
              .width('100%')
          }
        }
        .width('100%')
        .padding(12)
        .backgroundColor($r('app.color.bg_canvas'))
        .borderRadius(14)
        .border({ width: 1, color: $r('app.color.border_subtle') })
      }

      Scroll() {
        Column({ space: 8 }) {
          ForEach(this.invStore.categories, (cat: InventoryCategory) => {
            Row({ space: 10 }) {
              InventoryCategoryIconBadge({ icon: cat.icon, boxSize: 32, radius: 9 })
              Text(cat.name)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title'))
                .layoutWeight(1)
              if (!this.invStore.isReadonly()) {
                Text('编辑')
                  .fontSize(13)
                  .fontColor($r('app.color.brand_text'))
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .onClick(() => {
                    this.startEdit(cat);
                  })
                Text('删除')
                  .fontSize(13)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .padding({ left: 6, right: 4, top: 4, bottom: 4 })
                  .onClick(() => {
                    this.removeCategory(cat);
                  })
              }
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .backgroundColor($r('app.color.bg_canvas'))
            .borderRadius(12)
          }, (cat: InventoryCategory) => `${cat.id}-${cat.name}-${cat.icon}`)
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
