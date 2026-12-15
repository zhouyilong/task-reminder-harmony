import { common } from '@kit.AbilityKit';
import { fileUri, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { AppStore } from '../stores/AppStore';

export interface ImageViewerItem {
  id: string;
  title: string;
  subtitle?: string;
  fileName: string;
  mime?: string;
  available: boolean;
  unavailableText?: string;
}

export function imageExtensionForMime(mime: string, name: string): string {
  const lower = mime.toLowerCase();
  if (lower === 'image/png') {
    return 'png';
  }
  if (lower === 'image/gif') {
    return 'gif';
  }
  if (lower === 'image/webp') {
    return 'webp';
  }
  if (lower === 'image/bmp') {
    return 'bmp';
  }
  if (lower === 'image/jpeg') {
    return 'jpg';
  }
  const dot = name.lastIndexOf('.');
  if (dot > 0 && dot < name.length - 1) {
    const ext = name.slice(dot + 1).toLowerCase();
    if (['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'].includes(ext)) {
      return ext === 'jpeg' ? 'jpg' : ext;
    }
  }
  return 'jpg';
}

function ensureFileNameWithExtension(name: string, ext: string): string {
  const trimmed = name.trim();
  if (trimmed.length === 0) {
    return `image.${ext}`;
  }
  const dot = trimmed.lastIndexOf('.');
  if (dot > 0 && dot < trimmed.length - 1) {
    return trimmed;
  }
  return `${trimmed}.${ext}`;
}

@ComponentV2
export struct ImageViewerModal {
  @Require @Param items: ImageViewerItem[];
  @Param initialIndex: number = 0;
  @Param revision: number = 0;
  @Require @Param resolveLocalPath: (item: ImageViewerItem) => string | null;
  @Param resolvePlaceholderPath: (item: ImageViewerItem) => string | null = (): string | null => null;
  @Param isDownloading: (item: ImageViewerItem) => boolean = (): boolean => false;
  @Require @Param ensureLoaded: (item: ImageViewerItem) => Promise<void>;
  @Param saveToUri: ((localPath: string, destUri: string) => Promise<void>) | null = null;
  @Param resolveMime: ((item: ImageViewerItem, localPath: string) => Promise<string>) | null = null;
  @Param extraActionLabel: string = '';
  @Param extraActionEnabled: (item: ImageViewerItem, index: number) => boolean = (): boolean => true;
  @Event onExtraAction: (item: ImageViewerItem, index: number) => void = () => {};
  @Event onClose: () => void = () => {};
  @Event onToast: (message: string) => void = () => {};

  @Local store: AppStore = AppStore.obtain();
  @Local currentIndex: number = 0;
  @Local scaleValue: number = 1;
  @Local pinchBaseScale: number = 1;
  @Local offsetX: number = 0;
  @Local offsetY: number = 0;
  @Local panBaseX: number = 0;
  @Local panBaseY: number = 0;
  @Local saving: boolean = false;
  @Local loadingLocal: boolean = false;
  @Local loadError: string = '';

  aboutToAppear(): void {
    this.syncIndex(this.initialIndex);
  }

  @Monitor('items')
  onItemsChanged(): void {
    if (this.items.length === 0) {
      this.onClose();
      return;
    }
    if (this.currentIndex >= this.items.length) {
      this.syncIndex(this.items.length - 1);
    } else {
      this.ensureCurrentLoaded();
    }
  }

  private syncIndex(index: number): void {
    const count = this.items.length;
    if (count === 0) {
      this.currentIndex = 0;
      return;
    }
    this.currentIndex = Math.max(0, Math.min(count - 1, index));
    this.loadError = '';
    this.resetTransform();
    this.ensureCurrentLoaded();
  }

  get currentItem(): ImageViewerItem | null {
    if (this.items.length === 0) {
      return null;
    }
    const index = Math.max(0, Math.min(this.items.length - 1, this.currentIndex));
    return this.items[index];
  }

  private getCurrentLocalPath(): string | null {
    const _rev = this.revision;
    if (_rev < 0) {
      return null;
    }
    const item = this.currentItem;
    if (item === null || !item.available) {
      return null;
    }
    return this.resolveLocalPath(item);
  }

  private getCurrentPlaceholderPath(): string | null {
    const _rev = this.revision;
    if (_rev < 0) {
      return null;
    }
    const item = this.currentItem;
    if (item === null) {
      return null;
    }
    return this.resolvePlaceholderPath(item);
  }

  private getDisplayPath(): string | null {
    return this.getCurrentLocalPath() ?? this.getCurrentPlaceholderPath();
  }

  private isCurrentLoading(): boolean {
    const item = this.currentItem;
    if (item === null) {
      return false;
    }
    return this.loadingLocal || this.isDownloading(item);
  }

  private resetTransform(): void {
    this.scaleValue = 1;
    this.offsetX = 0;
    this.offsetY = 0;
    this.panBaseX = 0;
    this.panBaseY = 0;
  }

  private clampOffsets(x: number, y: number): void {
    const maxX = Math.max(0, (this.scaleValue - 1) * 190);
    const maxY = Math.max(0, (this.scaleValue - 1) * 290);
    this.offsetX = Math.max(-maxX, Math.min(maxX, x));
    this.offsetY = Math.max(-maxY, Math.min(maxY, y));
  }

  private switchTo(nextIndex: number): void {
    if (nextIndex < 0 || nextIndex >= this.items.length || nextIndex === this.currentIndex) {
      return;
    }
    this.syncIndex(nextIndex);
  }

  private ensureCurrentLoaded(): void {
    const item = this.currentItem;
    if (item === null || !item.available) {
      this.loadingLocal = false;
      this.loadError = '';
      return;
    }
    if (this.resolveLocalPath(item) !== null) {
      this.loadingLocal = false;
      this.loadError = '';
      return;
    }
    this.loadingLocal = true;
    this.loadError = '';
    const targetId = item.id;
    this.ensureLoaded(item)
      .then(() => {
        if (this.currentItem?.id === targetId) {
          this.loadError = '';
        }
      })
      .catch((error: Error) => {
        if (this.currentItem?.id === targetId) {
          this.loadError = error.message || '图片加载失败';
        }
      })
      .finally(() => {
        if (this.currentItem?.id === targetId) {
          this.loadingLocal = false;
        }
      });
  }

  private notify(message: string): void {
    this.onToast(message);
  }

  private async resolveExtension(item: ImageViewerItem, localPath: string): Promise<string> {
    let mime = item.mime ?? '';
    if (mime.length === 0 && this.resolveMime !== null) {
      try {
        mime = await this.resolveMime(item, localPath);
      } catch {
        mime = '';
      }
    }
    return imageExtensionForMime(mime, item.fileName);
  }

  private async saveToGallery(): Promise<void> {
    const item = this.currentItem;
    const localPath = this.getCurrentLocalPath();
    if (this.saving || item === null || localPath === null || this.saveToUri === null) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.notify('无法获取系统相册上下文');
      return;
    }
    this.saving = true;
    try {
      const abilityContext = hostContext as common.UIAbilityContext;
      const helper = photoAccessHelper.getPhotoAccessHelper(abilityContext);
      const ext = await this.resolveExtension(item, localPath);
      const assetUri = await helper.createAsset(photoAccessHelper.PhotoType.IMAGE, ext);
      await this.saveToUri(localPath, assetUri);
      this.notify('已保存到系统相册');
    } catch (error) {
      this.notify(`保存到相册失败：${(error as Error).message || '请稍后重试'}`);
    } finally {
      this.saving = false;
    }
  }

  private async saveAsFile(): Promise<void> {
    const item = this.currentItem;
    const localPath = this.getCurrentLocalPath();
    if (this.saving || item === null || localPath === null || this.saveToUri === null) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    this.saving = true;
    try {
      const abilityContext = hostContext as common.UIAbilityContext;
      const ext = await this.resolveExtension(item, localPath);
      const documentPicker = new picker.DocumentViewPicker(abilityContext);
      const saveOptions = new picker.DocumentSaveOptions();
      saveOptions.newFileNames = [ensureFileNameWithExtension(item.fileName, ext)];
      const uris = await documentPicker.save(saveOptions);
      if (uris.length > 0 && uris[0].length > 0) {
        await this.saveToUri(localPath, uris[0]);
        this.notify('文件已保存');
      }
    } catch (error) {
      this.notify(`保存失败：${(error as Error).message || '请稍后重试'}`);
    } finally {
      this.saving = false;
    }
  }

  build() {
    if (this.currentItem !== null) {
      Stack({ alignContent: Alignment.Center }) {
        // 图片画布（支持双指缩放、双击缩放、放大后拖动查看细节、未放大时左右滑动切图）
        Stack({ alignContent: Alignment.Center }) {
          if (this.getDisplayPath() !== null) {
            Image(fileUri.getUriFromPath(this.getDisplayPath()!))
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
              .scale({ x: this.scaleValue, y: this.scaleValue })
              .translate({ x: this.offsetX, y: this.offsetY })
          }

          if (this.getCurrentLocalPath() === null) {
            if (this.isCurrentLoading()) {
              Column({ space: 10 }) {
                LoadingProgress()
                  .width(34)
                  .height(34)
                  .color($r('app.color.text_on_brand'))
                Text('正在加载原图…')
                  .fontSize(13)
                  .fontColor($r('app.color.text_on_brand'))
              }
              .padding({ left: 16, right: 16, top: 12, bottom: 12 })
              .borderRadius(12)
              .backgroundColor($r('app.color.media_viewer_bar_bg'))
            } else if (!this.currentItem.available || this.getDisplayPath() === null) {
              Column({ space: 10 }) {
                Text(this.loadError.length > 0
                  ? this.loadError
                  : (this.currentItem.unavailableText ?? '图片暂不可用'))
                  .fontSize(13)
                  .fontColor($r('app.color.text_on_brand'))
                  .textAlign(TextAlign.Center)
                if (this.currentItem.available) {
                  Button('重新加载')
                    .type(ButtonType.Capsule)
                    .height(34)
                    .fontSize(13)
                    .fontColor($r('app.color.text_on_brand'))
                    .backgroundColor($r('app.color.brand_primary'))
                    .onClick(() => {
                      this.ensureCurrentLoaded();
                    })
                }
              }
              .padding(18)
            }
          }
        }
        .width('100%')
        .height('100%')
        .gesture(
          GestureGroup(GestureMode.Parallel,
            PinchGesture()
              .onActionStart(() => {
                this.pinchBaseScale = this.scaleValue;
              })
              .onActionUpdate((event: GestureEvent) => {
                const next = Math.max(1, Math.min(4, this.pinchBaseScale * event.scale));
                this.scaleValue = next;
                if (next <= 1.02) {
                  this.offsetX = 0;
                  this.offsetY = 0;
                } else {
                  this.clampOffsets(this.offsetX, this.offsetY);
                }
              })
              .onActionEnd(() => {
                if (this.scaleValue <= 1.05) {
                  this.resetTransform();
                }
              }),
            PanGesture({ fingers: 1, distance: 6 })
              .onActionStart(() => {
                this.panBaseX = this.offsetX;
                this.panBaseY = this.offsetY;
              })
              .onActionUpdate((event: GestureEvent) => {
                if (this.scaleValue > 1.05) {
                  this.clampOffsets(this.panBaseX + event.offsetX, this.panBaseY + event.offsetY);
                }
              })
              .onActionEnd((event: GestureEvent) => {
                if (this.scaleValue <= 1.05 && this.items.length > 1) {
                  if (event.offsetX <= -48 && this.currentIndex < this.items.length - 1) {
                    this.switchTo(this.currentIndex + 1);
                  } else if (event.offsetX >= 48 && this.currentIndex > 0) {
                    this.switchTo(this.currentIndex - 1);
                  }
                }
              }),
            TapGesture({ count: 2 })
              .onAction(() => {
                if (this.scaleValue > 1.2) {
                  this.resetTransform();
                } else {
                  this.scaleValue = 2.4;
                  this.offsetX = 0;
                  this.offsetY = 0;
                }
              })
          )
        )
        .onClick(() => {
          if (this.scaleValue > 1.05) {
            this.resetTransform();
          } else {
            this.onClose();
          }
        })

        // 顶部信息栏与底部操作栏
        Column() {
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(this.currentItem.title)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_on_brand'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Row({ space: 8 }) {
                if ((this.currentItem.subtitle ?? '').length > 0) {
                  Text(this.currentItem.subtitle ?? '')
                    .fontSize(11)
                    .fontColor($r('app.color.text_on_brand'))
                    .opacity(0.75)
                }
                if (this.items.length > 1) {
                  Text(`${this.currentIndex + 1} / ${this.items.length}`)
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_on_brand'))
                    .padding({ left: 7, right: 7, top: 1, bottom: 1 })
                    .borderRadius(999)
                    .backgroundColor($r('app.color.chat_card_on_brand_bg'))
                }
              }
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            Button('关闭')
              .type(ButtonType.Capsule)
              .height(32)
              .fontSize(13)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.chat_card_on_brand_bg'))
              .onClick(() => {
                this.onClose();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 10, bottom: 12 })
          .backgroundColor($r('app.color.media_viewer_bar_bg'))

          Blank()

          Column({ space: 10 }) {
            if (this.items.length > 1) {
              Row({ space: 12 }) {
                Button('‹ 上一张')
                  .type(ButtonType.Capsule)
                  .height(32)
                  .fontSize(12)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.chat_card_on_brand_bg'))
                  .enabled(this.currentIndex > 0)
                  .opacity(this.currentIndex > 0 ? 1 : 0.4)
                  .onClick(() => {
                    this.switchTo(this.currentIndex - 1);
                  })

                Text(this.scaleValue > 1.05 ? '拖动查看细节 · 双击还原' : '左右滑切图 · 双击放大')
                  .fontSize(11)
                  .fontColor($r('app.color.text_on_brand'))
                  .opacity(0.75)
                  .layoutWeight(1)
                  .textAlign(TextAlign.Center)

                Button('下一张 ›')
                  .type(ButtonType.Capsule)
                  .height(32)
                  .fontSize(12)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.chat_card_on_brand_bg'))
                  .enabled(this.currentIndex < this.items.length - 1)
                  .opacity(this.currentIndex < this.items.length - 1 ? 1 : 0.4)
                  .onClick(() => {
                    this.switchTo(this.currentIndex + 1);
                  })
              }
              .width('100%')
            } else {
              Text(this.scaleValue > 1.05 ? '拖动查看细节 · 双击还原' : '双指缩放 · 双击放大')
                .fontSize(11)
                .fontColor($r('app.color.text_on_brand'))
                .opacity(0.75)
            }

            if (this.saveToUri !== null || this.extraActionLabel.length > 0) {
              Row({ space: 12 }) {
                if (this.saveToUri !== null && this.getCurrentLocalPath() !== null) {
                  SaveButton({ text: SaveDescription.SAVE_IMAGE, buttonType: ButtonType.Capsule })
                    .height(38)
                    .fontSize(13)
                    .fontColor($r('app.color.text_on_brand'))
                    .backgroundColor($r('app.color.brand_primary'))
                    .onClick((_event: ClickEvent, result: SaveButtonOnClickResult) => {
                      if (result === SaveButtonOnClickResult.SUCCESS) {
                        this.saveToGallery().catch(() => {});
                      } else {
                        this.notify('相册保存授权未通过');
                      }
                    })
                }

                if (this.saveToUri !== null) {
                  Button(this.saving ? '保存中…' : '另存为文件')
                    .type(ButtonType.Capsule)
                    .height(38)
                    .padding({ left: 16, right: 16 })
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_on_brand'))
                    .backgroundColor($r('app.color.chat_card_on_brand_bg'))
                    .enabled(!this.saving && this.getCurrentLocalPath() !== null)
                    .opacity(!this.saving && this.getCurrentLocalPath() !== null ? 1 : 0.45)
                    .onClick(() => {
                      this.saveAsFile().catch(() => {});
                    })
                }

                if (this.extraActionLabel.length > 0 &&
                  this.extraActionEnabled(this.currentItem, this.currentIndex)) {
                  Button(this.extraActionLabel)
                    .type(ButtonType.Capsule)
                    .height(38)
                    .padding({ left: 16, right: 16 })
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_on_brand'))
                    .backgroundColor($r('app.color.chat_card_on_brand_bg'))
                    .onClick(() => {
                      if (this.currentItem !== null) {
                        this.onExtraAction(this.currentItem, this.currentIndex);
                      }
                    })
                }
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10, bottom: Math.max(this.store.bottomAvoidVp, 12) + 8 })
          .backgroundColor($r('app.color.media_viewer_bar_bg'))
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.Transparent)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.media_viewer_bg'))
      .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .zIndex(999)
    }
  }
}
