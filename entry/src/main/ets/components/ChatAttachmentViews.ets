import { common } from '@kit.AbilityKit';
import { fileUri, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { formatFileSize } from '../common/chatFiles';
import { ChatAttachment } from '../models/chatModels';
import { AppStore } from '../stores/AppStore';

export interface ImagePreviewRequest {
  conversationId: string;
  messageId: number;
  attachment: ChatAttachment;
  localPath: string;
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
  @Event onPreview: (request: ImagePreviewRequest) => void = () => {};

  @Local store: AppStore = AppStore.obtain();
  @Local loadError: string = '';

  aboutToAppear(): void {
    this.ensureLoaded();
  }

  private getLocalPath(): string | null {
    // 依赖 chatFileCacheRevision 确保缓存就绪或清理后自动刷新
    const _rev = this.store.chatFileCacheRevision;
    if (_rev < 0) {
      return null;
    }
    return this.store.getCachedChatFilePath(this.attachment.sha256);
  }

  private ensureLoaded(): void {
    if (!this.attachment.available) {
      return;
    }
    if (this.getLocalPath() !== null) {
      this.loadError = '';
      return;
    }
    this.loadError = '';
    this.store.ensureChatAttachmentFile(this.conversationId, this.messageId, this.attachment)
      .then(() => {
        this.loadError = '';
      })
      .catch((error: Error) => {
        this.loadError = error.message || '图片加载失败';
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
    } else if (this.getLocalPath() !== null) {
      Image(fileUri.getUriFromPath(this.getLocalPath()!))
        .width(196)
        .constraintSize({ minHeight: 96, maxHeight: 240 })
        .objectFit(ImageFit.Cover)
        .borderRadius(10)
        .backgroundColor(this.isMine ? $r('app.color.chat_card_on_brand_bg') : $r('app.color.bg_muted'))
        .onClick(() => {
          const path = this.getLocalPath();
          if (path !== null) {
            this.onPreview({
              conversationId: this.conversationId,
              messageId: this.messageId,
              attachment: this.attachment,
              localPath: path
            });
          }
        })
    } else {
      Column({ space: 6 }) {
        if (this.store.isChatFileDownloading(this.attachment.sha256)) {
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
  @Local scaleValue: number = 1;
  @Local pinchBaseScale: number = 1;
  @Local saving: boolean = false;

  private async saveToGallery(): Promise<void> {
    if (this.saving) {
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
      const ext = imageExtensionForMime(this.preview.attachment.mime, this.preview.attachment.name);
      const assetUri = await helper.createAsset(photoAccessHelper.PhotoType.IMAGE, ext);
      await this.store.saveChatFileToUri(this.preview.localPath, assetUri);
      this.store.showToast('已保存到系统相册');
    } catch (error) {
      this.store.showToast(`保存到相册失败：${(error as Error).message || '请稍后重试'}`);
    } finally {
      this.saving = false;
    }
  }

  private async saveAsFile(): Promise<void> {
    if (this.saving) {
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
      saveOptions.newFileNames = [this.preview.attachment.name];
      const uris = await documentPicker.save(saveOptions);
      if (uris.length > 0 && uris[0].length > 0) {
        await this.store.saveChatFileToUri(this.preview.localPath, uris[0]);
        this.store.showToast('文件已保存');
      }
    } catch (error) {
      this.store.showToast(`保存失败：${(error as Error).message || '请稍后重试'}`);
    } finally {
      this.saving = false;
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // 图片画布（双击缩放、双指缩放、单击关闭）
      Image(fileUri.getUriFromPath(this.preview.localPath))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Contain)
        .scale({ x: this.scaleValue, y: this.scaleValue })
        .gesture(
          GestureGroup(GestureMode.Parallel,
            PinchGesture()
              .onActionStart(() => {
                this.pinchBaseScale = this.scaleValue;
              })
              .onActionUpdate((event: GestureEvent) => {
                const next = this.pinchBaseScale * event.scale;
                this.scaleValue = Math.max(1, Math.min(4, next));
              }),
            TapGesture({ count: 2 })
              .onAction(() => {
                this.scaleValue = this.scaleValue > 1.2 ? 1 : 2.2;
              })
          )
        )
        .onClick(() => {
          if (this.scaleValue > 1.05) {
            this.scaleValue = 1;
          } else {
            this.onClose();
          }
        })

      // 顶部信息栏
      Column() {
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(this.preview.attachment.name)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_brand'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(formatFileSize(this.preview.attachment.size))
              .fontSize(11)
              .fontColor($r('app.color.text_on_brand'))
              .opacity(0.75)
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

        // 底部保存操作栏
        Row({ space: 12 }) {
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

          Button(this.saving ? '保存中…' : '另存为文件')
            .type(ButtonType.Capsule)
            .height(38)
            .fontSize(13)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.chat_card_on_brand_bg'))
            .enabled(!this.saving)
            .onClick(() => {
              this.saveAsFile().catch(() => {});
            })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ left: 16, right: 16, top: 12, bottom: this.store.bottomAvoidVp + 16 })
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
