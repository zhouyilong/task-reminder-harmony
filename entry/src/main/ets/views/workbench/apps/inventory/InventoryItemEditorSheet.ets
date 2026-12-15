import { common } from '@kit.AbilityKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { INVENTORY_MAX_PHOTOS_PER_ITEM } from '../../../../common/constants';
import {
  formatInventoryQuantity,
  INVENTORY_STATUS_ORDER,
  inventoryMemberName,
  inventoryStatusLabel,
  isValidYmdDate,
  normalizeInventoryPrice,
  normalizeInventoryQuantity,
  parseInventoryNameQuantity,
  validateInventoryItemName
} from '../../../../common/inventoryLogic';
import { normalizeTags } from '../../../../common/normalize';
import { generateUuidV4 } from '../../../../common/time';
import {
  InventoryCategory,
  InventoryItem,
  InventoryItemCreateRequest,
  InventoryItemPatch,
  InventoryMember,
  InventoryPhoto
} from '../../../../models/inventoryModels';
import {
  InventoryCategoryIconBadge,
  InventoryPhotoPreviewModal,
  InventoryPhotoThumb,
  InventorySvgIcon,
  INVENTORY_UI_ICON_PATHS
} from '../../../../components/InventoryComponents';
import { AppStore } from '../../../../stores/AppStore';
import { InventoryStore } from '../../../../stores/InventoryStore';
import { InventoryLocationPickerSheet } from './InventoryPickers';

function nullableStr(raw: string): string | null {
  const t = raw.trim();
  return t.length > 0 ? t : null;
}

function samePhotos(a: InventoryPhoto[], b: InventoryPhoto[]): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    if (a[i].sha256 !== b[i].sha256 || a[i].thumb !== b[i].thumb) {
      return false;
    }
  }
  return true;
}

function sameTags(a: string[], b: string[]): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    if (a[i] !== b[i]) {
      return false;
    }
  }
  return true;
}

@ComponentV2
export struct InventoryItemEditorSheet {
  @Param editingItem: InventoryItem | null = null;
  @Param initialLocationId: string | null = null;
  @Param sessionKey: number = 0;
  @Event onClose: () => void = () => {};
  @Event onSaved: () => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local name: string = '';
  @Local locationId: string | null = null;
  @Local categoryId: string | null = null;
  @Local quantityText: string = '1';
  @Local unit: string = '件';
  @Local minQuantityText: string = '';
  @Local ownerUserId: string | null = null;
  @Local status: string = 'stored';
  @Local tagsText: string = '';
  @Local purchaseDate: string = '';
  @Local priceText: string = '';
  @Local expireDate: string = '';
  @Local warrantyUntil: string = '';
  @Local lentTo: string = '';
  @Local lentDue: string = '';
  @Local note: string = '';
  @Local photos: InventoryPhoto[] = [];

  @Local showMore: boolean = false;
  @Local continuousAdd: boolean = false;
  @Local showLocationPicker: boolean = false;
  @Local photoPreviewOpen: boolean = false;
  @Local photoPreviewIndex: number = 0;
  @Local uploadingCount: number = 0;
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
    this.showLocationPicker = false;
    this.photoPreviewOpen = false;
    this.photoPreviewIndex = 0;
    this.errorMessage = '';
    const item = this.editingItem;
    if (item !== null) {
      this.name = item.name;
      this.locationId = item.locationId;
      this.categoryId = item.categoryId;
      this.quantityText = formatInventoryQuantity(item.quantity);
      this.unit = item.unit;
      this.minQuantityText = item.minQuantity !== null ? formatInventoryQuantity(item.minQuantity) : '';
      this.ownerUserId = item.ownerUserId;
      this.status = item.status;
      this.tagsText = item.tags.join(', ');
      this.purchaseDate = item.purchaseDate ?? '';
      this.priceText = item.price !== null ? String(item.price) : '';
      this.expireDate = item.expireDate ?? '';
      this.warrantyUntil = item.warrantyUntil ?? '';
      this.lentTo = item.lentTo ?? '';
      this.lentDue = item.lentDue ?? '';
      this.note = item.note;
      this.photos = item.photos.slice();
      this.continuousAdd = false;
      this.showMore = item.status !== 'stored' || item.tags.length > 0 || item.expireDate !== null ||
        item.warrantyUntil !== null || item.minQuantity !== null || item.price !== null ||
        item.purchaseDate !== null || item.note.length > 0 || item.ownerUserId !== null;
    } else {
      this.name = '';
      this.locationId = this.initialLocationId;
      this.categoryId = null;
      this.quantityText = '1';
      this.unit = '件';
      this.minQuantityText = '';
      this.ownerUserId = null;
      this.status = 'stored';
      this.tagsText = '';
      this.purchaseDate = '';
      this.priceText = '';
      this.expireDate = '';
      this.warrantyUntil = '';
      this.lentTo = '';
      this.lentDue = '';
      this.note = '';
      this.photos = [];
      this.showMore = false;
      this.continuousAdd = false;
    }
  }

  private clearInputFocus(): void {
    try {
      this.getUIContext().getFocusController().clearFocus();
    } catch (_err) {
      // ignore focus clear failure
    }
  }

  private getParsedHint(): string {
    if (this.editingItem !== null) {
      return '';
    }
    const parsed = parseInventoryNameQuantity(this.name);
    if (parsed.quantity !== null) {
      return `将自动识别为「${parsed.name}」，数量 ${formatInventoryQuantity(parsed.quantity)}`;
    }
    return '';
  }

  private remainingPhotoSlots(): number {
    return Math.max(0, INVENTORY_MAX_PHOTOS_PER_ITEM - this.photos.length);
  }

  private async pickFromGallery(): Promise<void> {
    const remaining = this.remainingPhotoSlots();
    if (remaining <= 0) {
      this.appStore.showToast(`每件物品最多 ${INVENTORY_MAX_PHOTOS_PER_ITEM} 张照片`);
      return;
    }
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = remaining;
      const picker = new photoAccessHelper.PhotoViewPicker();
      const result = await picker.select(options);
      if (result.photoUris.length > 0) {
        await this.uploadUris(result.photoUris);
      }
    } catch (error) {
      this.appStore.showToast(`选择照片失败：${(error as Error).message || '请稍后重试'}`);
    }
  }

  private async takePhoto(): Promise<void> {
    if (this.remainingPhotoSlots() <= 0) {
      this.appStore.showToast(`每件物品最多 ${INVENTORY_MAX_PHOTOS_PER_ITEM} 张照片`);
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      const abilityContext = hostContext as common.UIAbilityContext;
      const profile: cameraPicker.PickerProfile = {
        cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK
      };
      const result = await cameraPicker.pick(abilityContext, [cameraPicker.PickerMediaType.PHOTO], profile);
      if (result.resultCode === 0 && result.resultUri.length > 0) {
        await this.uploadUris([result.resultUri]);
      }
    } catch (error) {
      this.appStore.showToast(`拍照失败：${(error as Error).message || '请稍后重试'}`);
    }
  }

  private async uploadUris(uris: string[]): Promise<void> {
    this.uploadingCount += uris.length;
    try {
      for (const uri of uris) {
        if (this.photos.length >= INVENTORY_MAX_PHOTOS_PER_ITEM) {
          break;
        }
        try {
          const uploaded = await this.invStore.uploadPhotoFromUri(uri);
          if (!this.photos.some((p: InventoryPhoto): boolean => p.sha256 === uploaded.sha256)) {
            this.photos = this.photos.concat(uploaded);
          }
        } catch (error) {
          this.appStore.showToast((error as Error).message || '照片上传失败');
        }
      }
    } finally {
      this.uploadingCount = Math.max(0, this.uploadingCount - uris.length);
    }
  }

  private setCoverPhoto(index: number): void {
    if (index <= 0 || index >= this.photos.length) {
      return;
    }
    const next = this.photos.slice();
    const picked = next.splice(index, 1)[0];
    next.unshift(picked);
    this.photos = next;
  }

  private removePhoto(index: number): void {
    const next = this.photos.slice();
    next.splice(index, 1);
    this.photos = next;
  }

  private parseOptionalNumber(raw: string, label: string, isPrice: boolean): number | null {
    const trimmed = raw.trim();
    if (trimmed.length === 0) {
      return null;
    }
    const num = Number(trimmed);
    if (!Number.isFinite(num)) {
      throw new Error(`${label}必须是有效数字`);
    }
    return isPrice ? normalizeInventoryPrice(num) : normalizeInventoryQuantity(num);
  }

  private parseOptionalDate(raw: string, label: string): string | null {
    const trimmed = raw.trim();
    if (trimmed.length === 0) {
      return null;
    }
    if (!isValidYmdDate(trimmed)) {
      throw new Error(`${label}须为 YYYY-MM-DD 格式`);
    }
    return trimmed;
  }

  private parseTags(): string[] {
    const parts = this.tagsText.split(/[,，\s]+/).filter((s: string): boolean => s.trim().length > 0);
    return normalizeTags(parts);
  }

  private async submit(): Promise<void> {
    if (this.saving || this.uploadingCount > 0) {
      return;
    }
    this.errorMessage = '';
    try {
      let rawName = this.name;
      let rawQty = this.quantityText.trim().length > 0 ? Number(this.quantityText.trim()) : 1;
      if (this.editingItem === null) {
        const parsed = parseInventoryNameQuantity(this.name);
        if (parsed.quantity !== null) {
          rawName = parsed.name;
          if (this.quantityText.trim() === '1' || this.quantityText.trim().length === 0) {
            rawQty = parsed.quantity;
          }
        }
      }
      const cleanName = validateInventoryItemName(rawName);
      const cleanQuantity = normalizeInventoryQuantity(rawQty);
      const cleanMinQty = this.parseOptionalNumber(this.minQuantityText, '低库存阈值', false);
      const cleanPrice = this.parseOptionalNumber(this.priceText, '价格', true);
      const cleanPurchase = this.parseOptionalDate(this.purchaseDate, '购买日期');
      const cleanExpire = this.parseOptionalDate(this.expireDate, '到期日');
      const cleanWarranty = this.parseOptionalDate(this.warrantyUntil, '保修截止');
      const cleanLentTo = this.status === 'lent' ? nullableStr(this.lentTo) : null;
      const cleanLentDue = this.status === 'lent' ? this.parseOptionalDate(this.lentDue, '应还日期') : null;
      if (this.status === 'lent' && cleanLentTo === null) {
        throw new Error('借出状态请填写借给谁');
      }
      const cleanUnit = this.unit.trim();
      const cleanNote = this.note.trim();
      const cleanTags = this.parseTags();
      const cleanOwner = this.invStore.isFamilySpace() ? this.ownerUserId : null;

      this.saving = true;
      if (this.editingItem === null) {
        const req: InventoryItemCreateRequest = {
          id: generateUuidV4(),
          name: cleanName,
          locationId: this.locationId,
          categoryId: this.categoryId,
          quantity: cleanQuantity,
          unit: cleanUnit,
          minQuantity: cleanMinQty,
          ownerUserId: cleanOwner,
          status: this.status,
          tags: cleanTags,
          purchaseDate: cleanPurchase,
          price: cleanPrice,
          expireDate: cleanExpire,
          warrantyUntil: cleanWarranty,
          lentTo: cleanLentTo,
          lentDue: cleanLentDue,
          note: cleanNote,
          photos: this.photos.slice()
        };
        await this.invStore.createItem(req);
        this.onSaved();
        if (this.continuousAdd) {
          this.appStore.showToast(`已添加「${cleanName}」，可继续录入下一件`);
          this.name = '';
          this.quantityText = '1';
          this.photos = [];
          this.note = '';
          this.expireDate = '';
          this.warrantyUntil = '';
          this.lentTo = '';
          this.lentDue = '';
          this.status = 'stored';
        } else {
          this.appStore.showToast(`已添加「${cleanName}」`);
          this.clearInputFocus();
          this.onClose();
        }
      } else {
        const old = this.editingItem;
        const patch: InventoryItemPatch = {};
        let hasChange = false;
        if (cleanName !== old.name) {
          patch.name = cleanName;
          hasChange = true;
        }
        if (this.locationId !== old.locationId) {
          patch.locationId = this.locationId;
          hasChange = true;
        }
        if (this.categoryId !== old.categoryId) {
          patch.categoryId = this.categoryId;
          hasChange = true;
        }
        if (cleanQuantity !== old.quantity) {
          patch.quantity = cleanQuantity;
          hasChange = true;
        }
        if (cleanUnit !== old.unit) {
          patch.unit = cleanUnit;
          hasChange = true;
        }
        if (cleanMinQty !== old.minQuantity) {
          patch.minQuantity = cleanMinQty;
          hasChange = true;
        }
        if (this.invStore.isFamilySpace() && cleanOwner !== old.ownerUserId) {
          patch.ownerUserId = cleanOwner;
          hasChange = true;
        }
        if (this.status !== old.status) {
          patch.status = this.status;
          hasChange = true;
        }
        if (!sameTags(cleanTags, old.tags)) {
          patch.tags = cleanTags;
          hasChange = true;
        }
        if (cleanPurchase !== old.purchaseDate) {
          patch.purchaseDate = cleanPurchase;
          hasChange = true;
        }
        if (cleanPrice !== old.price) {
          patch.price = cleanPrice;
          hasChange = true;
        }
        if (cleanExpire !== old.expireDate) {
          patch.expireDate = cleanExpire;
          hasChange = true;
        }
        if (cleanWarranty !== old.warrantyUntil) {
          patch.warrantyUntil = cleanWarranty;
          hasChange = true;
        }
        if (cleanLentTo !== old.lentTo) {
          patch.lentTo = cleanLentTo;
          hasChange = true;
        }
        if (cleanLentDue !== old.lentDue) {
          patch.lentDue = cleanLentDue;
          hasChange = true;
        }
        if (cleanNote !== old.note) {
          patch.note = cleanNote;
          hasChange = true;
        }
        if (!samePhotos(this.photos, old.photos)) {
          patch.photos = this.photos.slice();
          hasChange = true;
        }
        if (!hasChange) {
          this.clearInputFocus();
          this.onClose();
          return;
        }
        await this.invStore.updateItem(old.id, patch);
        this.appStore.showToast('物品已更新');
        this.onSaved();
        this.clearInputFocus();
        this.onClose();
      }
    } catch (error) {
      this.errorMessage = (error as Error).message || '保存物品失败';
    } finally {
      this.saving = false;
    }
  }

  build() {
    Stack() {
      Column({ space: 12 }) {
      Row() {
        Text(this.editingItem === null ? '添加物品' : '编辑物品')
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
          // 名称
          Column({ space: 5 }) {
            Text('物品名称 *')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            TextInput({ placeholder: '例如：5 号电池 ×4、护照、冬季羽绒服', text: this.name })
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
            if (this.getParsedHint().length > 0) {
              Text(this.getParsedHint())
                .fontSize(11)
                .fontColor($r('app.color.brand_text'))
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          // 照片（拍照 + 相册）
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Text(`照片（${this.photos.length}/${INVENTORY_MAX_PHOTOS_PER_ITEM}）`)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              if (this.uploadingCount > 0) {
                Text('压缩上传中…')
                  .fontSize(11)
                  .fontColor($r('app.color.brand_text'))
              } else {
                Text('第一张为封面，自动压缩去隐私位置')
                  .fontSize(11)
                  .fontColor($r('app.color.text_faint'))
              }
            }
            .width('100%')

            Scroll() {
              Row({ space: 10 }) {
                ForEach(this.photos, (photo: InventoryPhoto, index: number) => {
                  Stack({ alignContent: Alignment.TopEnd }) {
                    InventoryPhotoThumb({
                      spaceId: this.invStore.currentSpaceId,
                      sha256: photo.thumb,
                      thumbWidth: 74,
                      thumbHeight: 74,
                      cornerRadius: 10
                    })
                      .onClick(() => {
                        this.clearInputFocus();
                        this.photoPreviewIndex = index;
                        this.photoPreviewOpen = true;
                      })

                    if (index === 0) {
                      Text('封面')
                        .fontSize(9)
                        .fontColor($r('app.color.text_on_brand'))
                        .backgroundColor($r('app.color.brand_primary'))
                        .padding({ left: 5, right: 5, top: 2, bottom: 2 })
                        .borderRadius(6)
                        .position({ x: 4, y: 52 })
                    } else {
                      Text('设封面')
                        .fontSize(9)
                        .fontColor($r('app.color.text_on_brand'))
                        .backgroundColor($r('app.color.media_viewer_bar_bg'))
                        .padding({ left: 5, right: 5, top: 2, bottom: 2 })
                        .borderRadius(6)
                        .position({ x: 4, y: 52 })
                        .onClick(() => {
                          this.setCoverPhoto(index);
                        })
                    }

                    Text('×')
                      .fontSize(12)
                      .fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.text_on_brand'))
                      .backgroundColor($r('app.color.media_viewer_bar_bg'))
                      .width(20)
                      .height(20)
                      .textAlign(TextAlign.Center)
                      .borderRadius(10)
                      .margin({ top: 3, right: 3 })
                      .onClick(() => {
                        this.removePhoto(index);
                      })
                  }
                  .width(74)
                  .height(74)
                }, (photo: InventoryPhoto, index: number) => `${photo.sha256}-${index}`)

                if (this.remainingPhotoSlots() > 0) {
                  Column({ space: 4 }) {
                    InventorySvgIcon({
                      path: INVENTORY_UI_ICON_PATHS['camera'],
                      iconSize: 20,
                      strokeColor: $r('app.color.brand_primary')
                    })
                    Text('拍照')
                      .fontSize(11)
                      .fontColor($r('app.color.brand_text'))
                  }
                  .width(74)
                  .height(74)
                  .justifyContent(FlexAlign.Center)
                  .backgroundColor($r('app.color.brand_soft'))
                  .borderRadius(10)
                  .border({ width: 1, style: BorderStyle.Dashed, color: $r('app.color.brand_border') })
                  .onClick(() => {
                    this.takePhoto();
                  })

                  Column({ space: 4 }) {
                    InventorySvgIcon({
                      path: INVENTORY_UI_ICON_PATHS['image'],
                      iconSize: 20,
                      strokeColor: $r('app.color.text_muted')
                    })
                    Text('相册')
                      .fontSize(11)
                      .fontColor($r('app.color.text_muted'))
                  }
                  .width(74)
                  .height(74)
                  .justifyContent(FlexAlign.Center)
                  .backgroundColor($r('app.color.bg_muted'))
                  .borderRadius(10)
                  .border({ width: 1, style: BorderStyle.Dashed, color: $r('app.color.border_strong') })
                  .onClick(() => {
                    this.pickFromGallery();
                  })
                }
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          // 放置位置
          Row({ space: 8 }) {
            Text('放置位置')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Blank()
            Text(this.locationId === null ? '未放置' : this.invStore.getLocationPath(this.locationId))
              .fontSize(13)
              .fontColor($r('app.color.brand_text'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: '64%' })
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
              this.clearInputFocus();
              this.showLocationPicker = true;
            })

          // 数量与单位
          Row({ space: 10 }) {
            Column({ space: 5 }) {
              Text('数量')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              TextInput({ placeholder: '1', text: this.quantityText })
                .type(InputType.NUMBER_DECIMAL)
                .width('100%')
                .height(40)
                .fontSize(14)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onChange((val: string) => {
                  this.quantityText = val;
                })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            Column({ space: 5 }) {
              Text('单位')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              TextInput({ placeholder: '件 / 盒 / 瓶', text: this.unit })
                .width('100%')
                .height(40)
                .fontSize(14)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onChange((val: string) => {
                  this.unit = val;
                })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')

          // 分类
          Column({ space: 6 }) {
            Text('分类')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Scroll() {
              Row({ space: 8 }) {
                Text('未分类')
                  .fontSize(12)
                  .fontColor(this.categoryId === null ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                  .backgroundColor(this.categoryId === null ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                  .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                  .borderRadius(999)
                  .onClick(() => {
                    this.categoryId = null;
                  })

                ForEach(this.invStore.categories, (cat: InventoryCategory) => {
                  Row({ space: 5 }) {
                    InventoryCategoryIconBadge({ icon: cat.icon, boxSize: 18, radius: 5 })
                    Text(cat.name)
                      .fontSize(12)
                      .fontColor(this.categoryId === cat.id
                        ? $r('app.color.text_on_brand')
                        : $r('app.color.text_primary'))
                  }
                  .padding({ left: 8, right: 10, top: 6, bottom: 6 })
                  .backgroundColor(this.categoryId === cat.id
                    ? $r('app.color.brand_primary')
                    : $r('app.color.bg_muted'))
                  .borderRadius(999)
                  .onClick(() => {
                    this.categoryId = cat.id;
                  })
                }, (cat: InventoryCategory) => `${cat.id}-${cat.name}-${cat.icon}`)
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          // 展开更多信息开关
          Row() {
            Text(this.showMore ? '收起更多信息' : '展开更多信息（状态、到期日、归属、标签、备注等）')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_text'))
            Blank()
            Text(this.showMore ? '▴' : '▾')
              .fontSize(14)
              .fontColor($r('app.color.brand_text'))
          }
          .width('100%')
          .padding({ top: 6, bottom: 6 })
          .onClick(() => {
            this.showMore = !this.showMore;
          })

          if (this.showMore) {
            // 状态
            Column({ space: 6 }) {
              Text('状态')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(INVENTORY_STATUS_ORDER, (st: string) => {
                  Text(inventoryStatusLabel(st))
                    .fontSize(12)
                    .fontColor(this.status === st ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                    .backgroundColor(this.status === st ? $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                    .padding({ left: 11, right: 11, top: 6, bottom: 6 })
                    .borderRadius(999)
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      this.status = st;
                    })
                }, (st: string) => st)
              }
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            // 借出信息
            if (this.status === 'lent') {
              Row({ space: 10 }) {
                Column({ space: 5 }) {
                  Text('借给谁 *')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                  TextInput({ placeholder: '例如：邻居小王', text: this.lentTo })
                    .width('100%')
                    .height(40)
                    .fontSize(14)
                    .fontColor($r('app.color.text_primary'))
                    .backgroundColor($r('app.color.bg_input'))
                    .borderRadius(10)
                    .border({ width: 1, color: $r('app.color.border_subtle') })
                    .onChange((val: string) => {
                      this.lentTo = val;
                    })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Column({ space: 5 }) {
                  Text('应还日期')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                  TextInput({ placeholder: 'YYYY-MM-DD', text: this.lentDue })
                    .width('100%')
                    .height(40)
                    .fontSize(14)
                    .fontColor($r('app.color.text_primary'))
                    .backgroundColor($r('app.color.bg_input'))
                    .borderRadius(10)
                    .border({ width: 1, color: $r('app.color.border_subtle') })
                    .onChange((val: string) => {
                      this.lentDue = val;
                    })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
            }

            // 家庭空间归属
            if (this.invStore.isFamilySpace()) {
              Column({ space: 6 }) {
                Text('归属')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                Scroll() {
                  Row({ space: 8 }) {
                    Text('家庭公共')
                      .fontSize(12)
                      .fontColor(this.ownerUserId === null
                        ? $r('app.color.text_on_brand')
                        : $r('app.color.text_primary'))
                      .backgroundColor(this.ownerUserId === null
                        ? $r('app.color.brand_primary')
                        : $r('app.color.bg_muted'))
                      .padding({ left: 11, right: 11, top: 6, bottom: 6 })
                      .borderRadius(999)
                      .onClick(() => {
                        this.ownerUserId = null;
                      })

                    ForEach(this.invStore.members, (member: InventoryMember) => {
                      Text(inventoryMemberName(member))
                        .fontSize(12)
                        .fontColor(this.ownerUserId === member.userId
                          ? $r('app.color.text_on_brand')
                          : $r('app.color.text_primary'))
                        .backgroundColor(this.ownerUserId === member.userId
                          ? $r('app.color.brand_primary')
                          : $r('app.color.bg_muted'))
                        .padding({ left: 11, right: 11, top: 6, bottom: 6 })
                        .borderRadius(999)
                        .onClick(() => {
                          this.ownerUserId = member.userId;
                        })
                    }, (member: InventoryMember) => member.userId)
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width('100%')
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }

            // 到期日 & 保修截止
            Row({ space: 10 }) {
              Column({ space: 5 }) {
                Text('到期日（保质期/证件）')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                TextInput({ placeholder: 'YYYY-MM-DD', text: this.expireDate })
                  .width('100%')
                  .height(40)
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onChange((val: string) => {
                    this.expireDate = val;
                  })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Column({ space: 5 }) {
                Text('保修截止')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                TextInput({ placeholder: 'YYYY-MM-DD', text: this.warrantyUntil })
                  .width('100%')
                  .height(40)
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onChange((val: string) => {
                    this.warrantyUntil = val;
                  })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')

            // 低库存阈值 & 价格
            Row({ space: 10 }) {
              Column({ space: 5 }) {
                Text('低库存提醒（≤ 此数）')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                TextInput({ placeholder: '留空不提醒', text: this.minQuantityText })
                  .type(InputType.NUMBER_DECIMAL)
                  .width('100%')
                  .height(40)
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onChange((val: string) => {
                    this.minQuantityText = val;
                  })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Column({ space: 5 }) {
                Text('购买价格（元）')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                TextInput({ placeholder: '例如：99.5', text: this.priceText })
                  .type(InputType.NUMBER_DECIMAL)
                  .width('100%')
                  .height(40)
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onChange((val: string) => {
                    this.priceText = val;
                  })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')

            // 购买日期 & 标签
            Row({ space: 10 }) {
              Column({ space: 5 }) {
                Text('购买日期')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                TextInput({ placeholder: 'YYYY-MM-DD', text: this.purchaseDate })
                  .width('100%')
                  .height(40)
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onChange((val: string) => {
                    this.purchaseDate = val;
                  })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Column({ space: 5 }) {
                Text('标签（逗号分隔）')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_primary'))
                TextInput({ placeholder: '备用, 冬季', text: this.tagsText })
                  .width('100%')
                  .height(40)
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onChange((val: string) => {
                    this.tagsText = val;
                  })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')

            // 备注
            Column({ space: 5 }) {
              Text('备注')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              TextArea({ placeholder: '型号、规格或使用说明…', text: this.note })
                .width('100%')
                .height(84)
                .fontSize(13)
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
          }

          if (this.editingItem === null) {
            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text('连续添加')
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_title'))
                Text('保存后保留位置与分类，适合整理一个箱子时连续录入')
                  .fontSize(11)
                  .fontColor($r('app.color.text_muted'))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Toggle({ type: ToggleType.Switch, isOn: this.continuousAdd })
                .selectedColor($r('app.color.brand_primary'))
                .onChange((isOn: boolean) => {
                  this.continuousAdd = isOn;
                })
            }
            .width('100%')
            .padding(11)
            .backgroundColor($r('app.color.bg_canvas'))
            .borderRadius(12)
          }

          if (this.errorMessage.length > 0) {
            Text(this.errorMessage)
              .fontSize(12)
              .fontColor($r('app.color.semantic_danger_text'))
              .width('100%')
          }

          Button(this.saving ? '正在保存…' : (this.editingItem === null ? '保存物品' : '保存修改'))
            .type(ButtonType.Capsule)
            .width('100%')
            .height(44)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .enabled(!this.saving && this.uploadingCount === 0 && !this.invStore.isReadonly())
            .onClick(() => {
              this.submit();
            })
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
      .padding({ left: 16, right: 16, top: 12, bottom: 16 })
      .visibility(this.showLocationPicker ? Visibility.None : Visibility.Visible)

      if (this.showLocationPicker) {
        InventoryLocationPickerSheet({
          title: '选择放置位置',
          selectedId: this.locationId,
          allowUnplaced: true,
          unplacedLabel: '未放置',
          showBackButton: true,
          onSelect: (id: string | null) => {
            this.locationId = id;
          },
          onClose: () => {
            this.showLocationPicker = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .bindContentCover(this.photoPreviewOpen!!, this.buildPhotoPreviewCover(), {
      modalTransition: ModalTransition.NONE
    })
  }

  @Builder
  private buildPhotoPreviewCover() {
    if (this.photos.length > 0) {
      InventoryPhotoPreviewModal({
        spaceId: this.invStore.currentSpaceId,
        photos: this.photos,
        initialIndex: this.photoPreviewIndex,
        title: this.name.trim().length > 0 ? this.name.trim() : '物品照片',
        allowSetCover: true,
        onSetCover: (index: number) => {
          this.setCoverPhoto(index);
          this.photoPreviewIndex = 0;
          this.appStore.showToast('已设为封面');
        },
        onClose: () => {
          this.photoPreviewOpen = false;
        }
      })
    }
  }
}
