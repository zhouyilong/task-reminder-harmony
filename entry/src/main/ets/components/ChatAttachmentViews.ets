import { common } from '@kit.AbilityKit';
import { fileUri, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { computeFittedImageSize, formatFileSize, formatPendingAttachmentStatus } from '../common/chatFiles';
import {
  ChatAttachment, ChatAttachmentPreparation, PendingChatAttachment, PendingChatMessage
} from '../models/chatModels';
import { ChatMessageType } from '../models/kinds';
import { AppStore } from '../stores/AppStore';

export interface ImagePreviewItem {
  conversationId: string;
  messageId: number;
  attachment: ChatAttachment;
}

export interface ImagePreviewRequest {
  items: ImagePreviewItem[];
  initialIndex: number;
}

function fileBadgeLabel(name: string): string {
  const dot = name.lastIndexOf('.');
  if (dot <= 0 || dot >= name.length - 1) {
    return 'FILE';
  }
  const ext = name.slice(dot + 1).toUpperCase().replace(/[^A-Z0-9]/g, '');
  if (ext.length === 0) {
    return 'FILE';
  }
  return ext.length > 4 ? ext.slice(0, 4) : ext;
}

function imageExtensionForMime(mime: string, name: string): string {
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

@ComponentV2
export struct ChatImageBubble {
  @Require @Param conversationId: string;
  @Require @Param messageId: number;
  @Require @Param attachment: ChatAttachment;
  @Param isMine: boolean = false;
  @Event onPreview: (messageId: number) => void = () => {};

  @Local store: AppStore = AppStore.obtain();
  @Local loadError: string = '';
  @Local imageWidth: number = 196;
  @Local imageHeight: number = 140;

  @Local displayHash: string = '';
  @Local loading: boolean = false;
  private thumbnailFailed: boolean = false;

  aboutToAppear(): void {
    this.ensureLoaded();
  }

  @Computed
  get localPath(): string | null {
    if (this.store.chatFileCacheRevision < 0 || this.displayHash.length === 0) {
      return null;
    }
    return this.store.getCachedChatFilePath(this.displayHash);
  }

  private ensureLoaded(): void {
    if (!this.attachment.available || this.loading) {
      return;
    }
    this.loading = true;
    this.loadError = '';
    this.store.resolveChatBubbleHash(this.conversationId, this.messageId, this.attachment, !this.thumbnailFailed)
      .then((hash: string) => {
        this.displayHash = hash;
      })
      .catch((error: Error) => {
        this.loadError = error.message || '图片加载失败';
      })
      .finally(() => {
        this.loading = false;
      });
  }

  build() {
    if (!this.attachment.available) {
      Row({ space: 8 }) {
        Text('图')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.isMine ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
          .padding({ left: 7, right: 7, top: 4, bottom: 4 })
          .borderRadius(8)
          .backgroundColor(this.isMine ? $r('app.color.chat_card_on_brand_bg') : $r('app.color.bg_muted'))
        Column({ space: 2 }) {
          Text('图片已被清理')
            .fontSize(13)
            .fontColor(this.isMine ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
          Text(this.attachment.name)
            .fontSize(11)
            .fontColor(this.isMine ? $r('app.color.text_on_brand') : $r('app.color.text_faint'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .constraintSize({ maxWidth: 160 })
      }
      .padding({ left: 2, right: 2, top: 2, bottom: 2 })
    } else if (this.localPath !== null) {
      Image(fileUri.getUriFromPath(this.localPath!))
        .width(this.imageWidth)
        .height(this.imageHeight)
        .objectFit(ImageFit.Cover)
        .borderRadius(10)
        .backgroundColor(this.isMine ? $r('app.color.chat_card_on_brand_bg') : $r('app.color.bg_muted'))
        .onComplete((event) => {
          if (event !== undefined && event.width > 0 && event.height > 0) {
            const fitted = computeFittedImageSize(event.width, event.height, 220, 260, 96, 80);
            this.imageWidth = fitted.width;
            this.imageHeight = fitted.height;
          }
        })
        .onError(() => {
          if (this.displayHash !== this.attachment.sha256 && !this.thumbnailFailed) {
            this.thumbnailFailed = true;
            this.displayHash = '';
            this.ensureLoaded();
          }
        })
        .onClick(() => {
          this.onPreview(this.messageId);
        })
    } else {
      Column({ space: 6 }) {
        if (this.loading) {
          LoadingProgress()
            .width(24)
            .height(24)
            .color(this.isMine ? $r('app.color.text_on_brand') : $r('app.color.brand_primary'))
          Text('正在加载图片…')
            .fontSize(12)
            .fontColor(this.isMine ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
        } else {
          Text(this.loadError.length > 0 ? this.loadError : '点击加载图片')
            .fontSize(12)
            .fontColor(this.isMine ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .textAlign(TextAlign.Center)
          Text(formatFileSize(this.attachment.size))
            .fontSize(11)
            .fontColor(this.isMine ? $r('app.color.text_on_brand') : $r('app.color.text_faint'))
        }
      }
      .width(172)
      .height(112)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .padding(10)
      .borderRadius(10)
      .backgroundColor(this.isMine ? $r('app.color.chat_card_on_brand_bg') : $r('app.color.bg_muted'))
      .onClick(() => {
        this.ensureLoaded();
      })
    }
  }
}

@ComponentV2
export struct ChatFileBubble {
  @Require @Param conversationId: string;
  @Require @Param messageId: number;
  @Require @Param attachment: ChatAttachment;
  @Param isMine: boolean = false;
  @Event onSaveFile: (conversationId: string, messageId: number, attachment: ChatAttachment) => void = () => {};

  @Local store: AppStore = AppStore.obtain();

  private isCached(): boolean {
    const _rev = this.store.chatFileCacheRevision;
    if (_rev < 0) {
      return false;
    }
    return this.store.getCachedChatFilePath(this.attachment.sha256) !== null;
  }

  private getStatusLabel(): string {
    if (!this.attachment.available) {
      return '文件已被清理';
    }
    if (this.store.isChatFileDownloading(this.attachment.sha256)) {
      return '下载中…';
    }
    if (this.isCached()) {
      return '已缓存 · 点击保存';
    }
    return '点击下载保存';
  }

  build() {
    Row({ space: 10 }) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width(40)
          .height(44)
          .borderRadius(10)
          .backgroundColor(this.isMine ? $r('app.color.chat_card_on_brand_bg') : $r('app.color.brand_soft'))
        if (this.store.isChatFileDownloading(this.attachment.sha256)) {
          LoadingProgress()
            .width(20)
            .height(20)
            .color(this.isMine ? $r('app.color.text_on_brand') : $r('app.color.brand_primary'))
        } else {
          Text(fileBadgeLabel(this.attachment.name))
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.isMine ? $r('app.color.text_on_brand') : $r('app.color.brand_text'))
        }
      }
      .flexShrink(0)

      Column({ space: 4 }) {
        Text(this.attachment.name)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .lineHeight(19)
          .fontColor(this.isMine ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          if (this.attachment.size > 0) {
            Text(formatFileSize(this.attachment.size))
              .fontSize(11)
              .fontColor(this.isMine ? $r('app.color.text_on_brand') : $r('app.color.text_faint'))
          }
          Text(this.getStatusLabel())
            .fontSize(11)
            .fontColor(this.isMine ? $r('app.color.text_on_brand') : $r('app.color.brand_text'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .constraintSize({ minWidth: 120, maxWidth: 196 })
    }
    .alignItems(VerticalAlign.Center)
    .padding({ left: 4, right: 4, top: 2, bottom: 2 })
    .onClick(() => {
      if (!this.attachment.available) {
        this.store.showToast('文件已被清理');
        return;
      }
      this.onSaveFile(this.conversationId, this.messageId, this.attachment);
    })
  }
}

@ComponentV2
export struct ChatImagePreviewModal {
  @Require @Param preview: ImagePreviewRequest;
  @Event onClose: () => void = () => {};

  @Local store: AppStore = AppStore.obtain();
  @Local currentIndex: number = 0;
  @Local scaleValue: number = 1;
  @Local pinchBaseScale: number = 1;
  @Local offsetX: number = 0;
  @Local offsetY: number = 0;
  @Local panBaseX: number = 0;
  @Local panBaseY: number = 0;
  @Local saving: boolean = false;
  @Local loadError: string = '';

  aboutToAppear(): void {
    const count = this.preview.items.length;
    if (count > 0) {
      this.currentIndex = Math.max(0, Math.min(count - 1, this.preview.initialIndex));
      this.ensureCurrentLoaded();
    }
  }

  // 切图后同一调用栈就会开始下载，需要立即读取新索引。
  get currentItem(): ImagePreviewItem | null {
    if (this.preview.items.length === 0) {
      return null;
    }
    const index = Math.max(0, Math.min(this.preview.items.length - 1, this.currentIndex));
    return this.preview.items[index];
  }

  private getCurrentLocalPath(): string | null {
    const item = this.currentItem;
    if (item === null || !this.store.isChatImageAvailable(item.conversationId, item.messageId)) {
      return null;
    }
    const _rev = this.store.chatFileCacheRevision;
    if (_rev < 0) {
      return null;
    }
    return this.store.getCachedChatFilePath(item.attachment.sha256);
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
    if (nextIndex < 0 || nextIndex >= this.preview.items.length || nextIndex === this.currentIndex) {
      return;
    }
    this.currentIndex = nextIndex;
    this.loadError = '';
    this.resetTransform();
    this.ensureCurrentLoaded();
  }

  private ensureCurrentLoaded(): void {
    const item = this.currentItem;
    if (item === null || !this.store.isChatImageAvailable(item.conversationId, item.messageId) ||
      this.getCurrentLocalPath() !== null) {
      this.loadError = '';
      return;
    }
    this.loadError = '';
    const targetId = item.messageId;
    this.store.ensureChatAttachmentFile(item.conversationId, item.messageId, item.attachment)
      .then(() => {
        if (this.currentItem?.messageId === targetId) {
          this.loadError = '';
        }
      })
      .catch((error: Error) => {
        if (this.currentItem?.messageId === targetId) {
          this.loadError = error.message || '图片加载失败';
        }
      });
  }

  private async saveToGallery(): Promise<void> {
    const item = this.currentItem;
    const localPath = this.getCurrentLocalPath();
    if (this.saving || item === null || localPath === null) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      this.store.showToast('无法获取系统相册上下文');
      return;
    }
    this.saving = true;
    try {
      const abilityContext = hostContext as common.UIAbilityContext;
      const helper = photoAccessHelper.getPhotoAccessHelper(abilityContext);
      const ext = imageExtensionForMime(item.attachment.mime, item.attachment.name);
      const assetUri = await helper.createAsset(photoAccessHelper.PhotoType.IMAGE, ext);
      await this.store.saveChatFileToUri(localPath, assetUri);
      this.store.showToast('已保存到系统相册');
    } catch (error) {
      this.store.showToast(`保存到相册失败：${(error as Error).message || '请稍后重试'}`);
    } finally {
      this.saving = false;
    }
  }

  private async saveAsFile(): Promise<void> {
    const item = this.currentItem;
    const localPath = this.getCurrentLocalPath();
    if (this.saving || item === null || localPath === null) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    this.saving = true;
    try {
      const abilityContext = hostContext as common.UIAbilityContext;
      const documentPicker = new picker.DocumentViewPicker(abilityContext);
      const saveOptions = new picker.DocumentSaveOptions();
      saveOptions.newFileNames = [item.attachment.name];
      const uris = await documentPicker.save(saveOptions);
      if (uris.length > 0 && uris[0].length > 0) {
        await this.store.saveChatFileToUri(localPath, uris[0]);
        this.store.showToast('文件已保存');
      }
    } catch (error) {
      this.store.showToast(`保存失败：${(error as Error).message || '请稍后重试'}`);
    } finally {
      this.saving = false;
    }
  }

  build() {
    if (this.currentItem !== null) {
      Stack({ alignContent: Alignment.Center }) {
        // 图片画布（支持双指缩放、双击缩放、放大后拖动查看细节、未放大时左右滑动切图）
        Stack({ alignContent: Alignment.Center }) {
          if (this.getCurrentLocalPath() !== null) {
            Image(fileUri.getUriFromPath(this.getCurrentLocalPath()!))
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
              .scale({ x: this.scaleValue, y: this.scaleValue })
              .translate({ x: this.offsetX, y: this.offsetY })
          } else if (this.store.isChatFileDownloading(this.currentItem.attachment.sha256)) {
            Column({ space: 10 }) {
              LoadingProgress()
                .width(34)
                .height(34)
                .color($r('app.color.text_on_brand'))
              Text('正在加载图片…')
                .fontSize(13)
                .fontColor($r('app.color.text_on_brand'))
            }
          } else {
            Column({ space: 10 }) {
              Text(this.loadError.length > 0 ? this.loadError : '图片暂不可用')
                .fontSize(13)
                .fontColor($r('app.color.text_on_brand'))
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
                if (this.scaleValue <= 1.05 && this.preview.items.length > 1) {
                  if (event.offsetX <= -48 && this.currentIndex < this.preview.items.length - 1) {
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
              Text(this.currentItem.attachment.name)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_on_brand'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Row({ space: 8 }) {
                Text(formatFileSize(this.currentItem.attachment.size))
                  .fontSize(11)
                  .fontColor($r('app.color.text_on_brand'))
                  .opacity(0.75)
                if (this.preview.items.length > 1) {
                  Text(`${this.currentIndex + 1} / ${this.preview.items.length}`)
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
            if (this.preview.items.length > 1) {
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
                  .enabled(this.currentIndex < this.preview.items.length - 1)
                  .opacity(this.currentIndex < this.preview.items.length - 1 ? 1 : 0.4)
                  .onClick(() => {
                    this.switchTo(this.currentIndex + 1);
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }

            Row({ space: 12 }) {
              if (this.getCurrentLocalPath() !== null) {
                SaveButton({ text: SaveDescription.SAVE_IMAGE, buttonType: ButtonType.Capsule })
                  .height(38)
                  .fontSize(13)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.brand_primary'))
                  .onClick((_event: ClickEvent, result: SaveButtonOnClickResult) => {
                    if (result === SaveButtonOnClickResult.SUCCESS) {
                      this.saveToGallery().catch(() => {});
                    } else {
                      this.store.showToast('相册保存授权未通过');
                    }
                  })
              }

              Button(this.saving ? '保存中…' : '另存为文件')
                .type(ButtonType.Capsule)
                .height(38)
                .fontSize(13)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.chat_card_on_brand_bg'))
                .enabled(!this.saving && this.getCurrentLocalPath() !== null)
                .onClick(() => {
                  this.saveAsFile().catch(() => {});
                })
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10, bottom: this.store.bottomAvoidVp + 16 })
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
    }
  }
}

function formatUploadBytesDetail(attachment: PendingChatAttachment): string {
  const total = attachment.size;
  if (total <= 0) {
    return '';
  }
  const transferred = Math.min(total, Math.max(0, attachment.uploadedBytes ?? 0));
  return `${formatFileSize(transferred)} / ${formatFileSize(total)}`;
}

function resolveAttachmentProgressValue(attachment: PendingChatAttachment): number {
  if (attachment.uploaded !== null) {
    return 100;
  }
  const progress = attachment.uploadProgress;
  if (progress === undefined) {
    return 0;
  }
  return Math.max(0, Math.min(100, progress));
}

@ComponentV2
export struct PendingChatMessageBubble {
  @Require @Param clientMsgId: string;
  @Event onRetry: (conversationId: string, clientMsgId: string) => void = () => {};
  @Event onCancel: (conversationId: string, clientMsgId: string) => void = () => {};

  @Local store: AppStore = AppStore.obtain();

  @Computed
  get pending(): PendingChatMessage | null {
    return this.store.activePendingMessages.find((item: PendingChatMessage): boolean =>
      item.clientMsgId === this.clientMsgId) ?? null;
  }

  private getFooterStatus(item: PendingChatMessage): string {
    if (item.attachment !== null) {
      return formatPendingAttachmentStatus(item.attachment, item.status);
    }
    if (item.status === 'queued') {
      return '等待发送';
    }
    if (item.status === 'sending') {
      return '发送中…';
    }
    return item.errorMessage.length > 0 ? item.errorMessage : '发送失败';
  }

  @Builder
  private buildImageUploadOverlay(item: PendingChatMessage, attachment: PendingChatAttachment) {
    Column({ space: 6 }) {
      if (item.status === 'queued') {
        Text('等待上传')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(999)
          .backgroundColor($r('app.color.chat_card_on_brand_bg'))
        Text(formatFileSize(attachment.size))
          .fontSize(11)
          .fontColor($r('app.color.text_on_brand'))
          .opacity(0.9)
      } else if (item.status === 'failed') {
        Stack({ alignContent: Alignment.Center }) {
          Circle()
            .width(34)
            .height(34)
            .fill($r('app.color.semantic_danger'))
          Text('!')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_on_brand'))
        }
        Text(attachment.uploaded !== null ? '发送失败' : '上传失败')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
        Text('点击重试')
          .fontSize(11)
          .fontColor($r('app.color.text_on_brand'))
          .opacity(0.85)
      } else if (attachment.uploaded !== null) {
        LoadingProgress()
          .width(26)
          .height(26)
          .color($r('app.color.text_on_brand'))
        Text('发送消息中…')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
      } else if (attachment.uploadProgress !== undefined) {
        Stack({ alignContent: Alignment.Center }) {
          Progress({
            value: resolveAttachmentProgressValue(attachment),
            total: 100,
            type: ProgressType.Ring
          })
            .width(48)
            .height(48)
            .color($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.chat_progress_track_on_brand'))
            .style({ strokeWidth: 4, enableSmoothEffect: true })
          Text(`${resolveAttachmentProgressValue(attachment)}%`)
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_on_brand'))
        }
        Text(attachment.uploadPhase === 'confirming' || attachment.uploadProgress === 100
          ? '等待服务器确认'
          : formatUploadBytesDetail(attachment))
          .fontSize(11)
          .fontColor($r('app.color.text_on_brand'))
          .opacity(0.92)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      } else {
        LoadingProgress()
          .width(26)
          .height(26)
          .color($r('app.color.text_on_brand'))
        Text('准备上传…')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
        Text(formatFileSize(attachment.size))
          .fontSize(11)
          .fontColor($r('app.color.text_on_brand'))
          .opacity(0.88)
      }
    }
    .width('100%')
    .height('100%')
    .padding(10)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.chat_upload_scrim'))
  }

  @Builder
  private buildImageUploadContent(item: PendingChatMessage, attachment: PendingChatAttachment) {
    if (attachment.localPath.length > 0) {
      Image(fileUri.getUriFromPath(attachment.localPath))
        .width(196)
        .constraintSize({ minHeight: 112, maxHeight: 240 })
        .objectFit(ImageFit.Cover)
        .borderRadius(10)
        .clip(true)
        .backgroundColor($r('app.color.chat_card_on_brand_bg'))
        .overlay(this.buildImageUploadOverlay(item, attachment))
        .onClick(() => {
          if (item.status === 'failed') {
            this.onRetry(item.conversationId, item.clientMsgId);
          }
        })
    } else {
      Column({ space: 6 }) {
        Text('图')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_on_brand'))
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(8)
          .backgroundColor($r('app.color.chat_card_on_brand_bg'))
        Text(attachment.name)
          .fontSize(12)
          .fontColor($r('app.color.text_on_brand'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(formatPendingAttachmentStatus(attachment, item.status))
          .fontSize(11)
          .fontColor($r('app.color.text_on_brand'))
          .opacity(0.85)
      }
      .width(172)
      .height(104)
      .padding(10)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .borderRadius(10)
      .backgroundColor($r('app.color.chat_card_on_brand_bg'))
      .onClick(() => {
        if (item.status === 'failed') {
          this.onRetry(item.conversationId, item.clientMsgId);
        }
      })
    }
  }

  @Builder
  private buildFileUploadContent(item: PendingChatMessage, attachment: PendingChatAttachment) {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(40)
            .height(44)
            .borderRadius(10)
            .backgroundColor($r('app.color.chat_card_on_brand_bg'))
          if (item.status === 'sending' && attachment.uploadProgress === undefined && attachment.uploaded === null) {
            LoadingProgress()
              .width(20)
              .height(20)
              .color($r('app.color.text_on_brand'))
          } else {
            Text(fileBadgeLabel(attachment.name))
              .fontSize(10)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_on_brand'))
          }
        }
        .flexShrink(0)

        Column({ space: 3 }) {
          Text(attachment.name)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .lineHeight(19)
            .fontColor($r('app.color.text_on_brand'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(formatFileSize(attachment.size))
            .fontSize(11)
            .fontColor($r('app.color.text_on_brand'))
            .opacity(0.85)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .constraintSize({ minWidth: 120, maxWidth: 196 })
      }
      .alignItems(VerticalAlign.Center)

      if (item.status !== 'failed') {
        Column({ space: 4 }) {
          Progress({
            value: resolveAttachmentProgressValue(attachment),
            total: 100,
            type: ProgressType.Linear
          })
            .width('100%')
            .height(4)
            .color($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.chat_progress_track_on_brand'))
            .style({ strokeWidth: 4, enableSmoothEffect: true })

          Row({ space: 8 }) {
            Text(formatPendingAttachmentStatus(attachment, item.status))
              .fontSize(11)
              .fontColor($r('app.color.text_on_brand'))
              .opacity(0.95)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (item.status === 'sending' && attachment.uploaded === null && attachment.uploadProgress !== undefined &&
              attachment.uploadProgress < 100) {
              Text(formatUploadBytesDetail(attachment))
                .fontSize(10)
                .fontColor($r('app.color.text_on_brand'))
                .opacity(0.85)
                .flexShrink(0)
            }
          }
          .width('100%')
        }
        .width('100%')
      }
    }
    .width(232)
    .padding({ left: 2, right: 2, top: 2, bottom: 2 })
  }

  build() {
    if (this.pending !== null) {
      Column({ space: 4 }) {
        Row({ space: 8 }) {
          if (this.pending.status === 'failed') {
            Stack({ alignContent: Alignment.Center }) {
              Circle()
                .width(22)
                .height(22)
                .fill($r('app.color.semantic_danger'))
              Text('!')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_on_brand'))
            }
            .onClick(() => {
              if (this.pending !== null) {
                this.onRetry(this.pending.conversationId, this.pending.clientMsgId);
              }
            })
          } else if (this.pending.attachment === null && this.pending.status === 'sending') {
            LoadingProgress()
              .width(16)
              .height(16)
              .color($r('app.color.text_faint'))
          }

          Column({ space: 6 }) {
            if (this.pending.replyTo !== null) {
              Row({ space: 6 }) {
                Row()
                  .width(2.5)
                  .height(14)
                  .borderRadius(1.5)
                  .flexShrink(0)
                  .backgroundColor($r('app.color.text_on_brand'))
                Text(`回复 ${this.pending.replyTo.senderName}：${this.pending.replyTo.recalled ? '消息已撤回' : this.pending.replyTo.content}`)
                  .fontSize(12)
                  .lineHeight(16)
                  .fontColor($r('app.color.text_on_brand'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ minWidth: 0 })
                  .flexShrink(1)
              }
              .alignItems(VerticalAlign.Center)
              .padding({ left: 8, right: 8, top: 5, bottom: 5 })
              .backgroundColor($r('app.color.chat_reply_on_brand_bg'))
              .borderRadius(8)
            }

            if (this.pending.msgType === ChatMessageType.IMAGE && this.pending.attachment !== null) {
              this.buildImageUploadContent(this.pending, this.pending.attachment);
            } else if (this.pending.msgType === ChatMessageType.FILE && this.pending.attachment !== null) {
              this.buildFileUploadContent(this.pending, this.pending.attachment);
            } else {
              Text(this.pending.content)
                .fontSize(15)
                .lineHeight(22)
                .fontColor($r('app.color.text_on_brand'))
            }
          }
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .backgroundColor($r('app.color.brand_primary'))
          .opacity(this.pending.attachment !== null ? 1 : (this.pending.status === 'failed' ? 0.85 : 0.78))
          .borderRadius(16)
          .clip(true)
          .constraintSize({ maxWidth: '80%' })
        }
        .alignItems(VerticalAlign.Center)
        .justifyContent(FlexAlign.End)
        .width('100%')

        if (this.pending.status === 'failed') {
          Row({ space: 10 }) {
            Text(this.pending.errorMessage.length > 0 ? this.pending.errorMessage : this.getFooterStatus(this.pending))
              .fontSize(11)
              .fontColor($r('app.color.semantic_danger_text'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: '58%' })
            Text('重试')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_primary'))
              .onClick(() => {
                if (this.pending !== null) {
                  this.onRetry(this.pending.conversationId, this.pending.clientMsgId);
                }
              })
            Text('取消')
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
              .onClick(() => {
                if (this.pending !== null) {
                  this.onCancel(this.pending.conversationId, this.pending.clientMsgId);
                }
              })
          }
          .justifyContent(FlexAlign.End)
        } else {
          Row({ space: 10 }) {
            Text(this.getFooterStatus(this.pending))
              .fontSize(11)
              .fontColor($r('app.color.text_faint'))
            if (this.pending.status === 'queued') {
              Text('取消')
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
                .onClick(() => {
                  if (this.pending !== null) {
                    this.onCancel(this.pending.conversationId, this.pending.clientMsgId);
                  }
                })
            }
          }
          .justifyContent(FlexAlign.End)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.End)
    }
  }
}

@ComponentV2
export struct ChatUploadStatusBar {
  @Require @Param conversationId: string;
  @Local store: AppStore = AppStore.obtain();

  @Computed
  get preparation(): ChatAttachmentPreparation | null {
    const prep = this.store.chatAttachmentPreparation;
    if (prep !== null && prep.conversationId === this.conversationId && prep.totalCount > 0) {
      return prep;
    }
    return null;
  }

  @Computed
  get activeUpload(): PendingChatMessage | null {
    const upload = this.store.activeChatUpload;
    if (upload !== null && upload.conversationId === this.conversationId && upload.attachment !== null) {
      return upload;
    }
    return null;
  }

  build() {
    if (this.preparation !== null) {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          LoadingProgress()
            .width(14)
            .height(14)
            .color($r('app.color.brand_primary'))
          Text(`正在准备${this.preparation.kind === 'image' ? '图片' : '文件'} (${this.preparation.completedCount}/${this.preparation.totalCount})…`)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Progress({
          value: this.preparation.completedCount,
          total: Math.max(1, this.preparation.totalCount),
          type: ProgressType.Linear
        })
          .width('100%')
          .height(3.5)
          .color($r('app.color.brand_primary'))
          .backgroundColor($r('app.color.chart_track'))
          .style({ strokeWidth: 3.5, enableSmoothEffect: true })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .backgroundColor($r('app.color.bg_elevated'))
      .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
    } else if (this.activeUpload !== null && this.activeUpload.attachment !== null) {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Text(this.activeUpload.attachment.kind === 'image' ? '图' : '文')
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .backgroundColor($r('app.color.brand_soft'))
            .flexShrink(0)

          Text(this.activeUpload.attachment.name)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)

          if (this.store.activeChatPendingAttachmentCount > 1) {
            Text(`共 ${this.store.activeChatPendingAttachmentCount} 项`)
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
              .flexShrink(0)
          }

          Text(formatPendingAttachmentStatus(this.activeUpload.attachment, this.activeUpload.status))
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_primary'))
            .flexShrink(0)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row({ space: 8 }) {
          Progress({
            value: resolveAttachmentProgressValue(this.activeUpload.attachment),
            total: 100,
            type: ProgressType.Linear
          })
            .layoutWeight(1)
            .height(4)
            .color($r('app.color.brand_primary'))
            .backgroundColor($r('app.color.chart_track'))
            .style({ strokeWidth: 4, enableSmoothEffect: true })

          if (this.activeUpload.status === 'sending' &&
            this.activeUpload.attachment.uploaded === null &&
            this.activeUpload.attachment.uploadProgress !== undefined &&
            this.activeUpload.attachment.uploadProgress < 100) {
            Text(formatUploadBytesDetail(this.activeUpload.attachment))
              .fontSize(10)
              .fontColor($r('app.color.text_muted'))
              .flexShrink(0)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .backgroundColor($r('app.color.bg_elevated'))
      .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
    }
  }
}
