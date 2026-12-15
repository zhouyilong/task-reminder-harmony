import { fileUri } from '@kit.CoreFileKit';
import { computeFittedImageSize, formatFileSize, formatPendingAttachmentStatus } from '../common/chatFiles';
import {
  ChatAttachment, ChatAttachmentPreparation, PendingChatAttachment, PendingChatMessage
} from '../models/chatModels';
import { ChatMessageType } from '../models/kinds';
import { AppStore } from '../stores/AppStore';
import { ImageViewerItem, ImageViewerModal } from './ImageViewerModal';

export interface ImagePreviewItem {
  conversationId: string;
  messageId: number;
  attachment: ChatAttachment;
  favoriteId?: number;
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

@ComponentV2
export struct ChatImageBubble {
  @Require @Param conversationId: string;
  @Require @Param messageId: number;
  @Require @Param attachment: ChatAttachment;
  @Param isMine: boolean = false;
  @Param favoriteId: number = 0;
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
    this.store.resolveChatBubbleHash(this.conversationId, this.messageId, this.attachment, !this.thumbnailFailed,
      this.favoriteId)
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

  private itemId(entry: ImagePreviewItem): string {
    return `${entry.conversationId}:${entry.messageId}:${entry.favoriteId ?? 0}`;
  }

  private findItem(id: string): ImagePreviewItem | null {
    for (let i = 0; i < this.preview.items.length; i++) {
      const entry = this.preview.items[i];
      if (this.itemId(entry) === id) {
        return entry;
      }
    }
    return null;
  }

  private isAvailable(entry: ImagePreviewItem): boolean {
    if ((entry.favoriteId ?? 0) > 0) {
      return entry.attachment.available;
    }
    return this.store.isChatImageAvailable(entry.conversationId, entry.messageId);
  }

  private buildViewerItems(): ImageViewerItem[] {
    return this.preview.items.map((entry: ImagePreviewItem): ImageViewerItem => {
      const available = this.isAvailable(entry);
      return {
        id: this.itemId(entry),
        title: entry.attachment.name,
        subtitle: formatFileSize(entry.attachment.size),
        fileName: entry.attachment.name,
        mime: entry.attachment.mime,
        available: available,
        unavailableText: '图片暂不可用'
      };
    });
  }

  build() {
    ImageViewerModal({
      items: this.buildViewerItems(),
      initialIndex: this.preview.initialIndex,
      revision: this.store.chatFileCacheRevision,
      resolveLocalPath: (item: ImageViewerItem): string | null => {
        const entry = this.findItem(item.id);
        if (entry === null || !this.isAvailable(entry)) {
          return null;
        }
        return this.store.getCachedChatFilePath(entry.attachment.sha256);
      },
      resolvePlaceholderPath: (item: ImageViewerItem): string | null => {
        const entry = this.findItem(item.id);
        const thumbHash = entry?.attachment.thumbnailSha256 ?? null;
        if (entry === null || thumbHash === null || thumbHash.length === 0) {
          return null;
        }
        return this.store.getCachedChatFilePath(thumbHash);
      },
      isDownloading: (item: ImageViewerItem): boolean => {
        const entry = this.findItem(item.id);
        return entry !== null && this.store.isChatFileDownloading(entry.attachment.sha256);
      },
      ensureLoaded: async (item: ImageViewerItem): Promise<void> => {
        const entry = this.findItem(item.id);
        if (entry === null) {
          return;
        }
        await this.store.ensureChatAttachmentFile(entry.conversationId, entry.messageId, entry.attachment,
          entry.favoriteId ?? 0);
      },
      saveToUri: (localPath: string, destUri: string): Promise<void> => {
        return this.store.saveChatFileToUri(localPath, destUri);
      },
      onClose: () => {
        this.onClose();
      },
      onToast: (message: string) => {
        this.store.showToast(message);
      }
    })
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
