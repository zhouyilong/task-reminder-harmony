import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { picker } from '@kit.CoreFileKit';
import { canForwardChatMessage, chatFileDownload, filterForwardConversations } from '../../common/chatFiles';
import { CHAT_FAVORITE_PAGE } from '../../common/constants';
import { formatChatTimestamp } from '../../common/time';
import { ChatAvatar } from '../../components/ChatAvatar';
import {
  ChatFileBubble, ChatImageBubble, ChatImagePreviewModal, ImagePreviewItem, ImagePreviewRequest
} from '../../components/ChatAttachmentViews';
import { ChatAttachment, ChatConversationSummary, ChatFavorite, ChatFavoritePage, ChatMessage } from '../../models/chatModels';
import { DriveImportFavoriteSource, DriveImportSource } from '../../models/driveModels';
import { ChatConversationKind, ChatMessageType } from '../../models/kinds';
import { DriveTargetSheet } from '../../components/DriveSheets';
import { AppRuntime } from '../../services/AppRuntime';
import { DownloadCancelSignal } from '../../services/http/ApiClient';
import { AppStore, ChatThreadRouteParam } from '../../stores/AppStore';
import { DownloadStore } from '../../stores/DownloadStore';

interface FavoriteKindOption {
  key: string;
  label: string;
}

const FAVORITE_KINDS: FavoriteKindOption[] = [
  { key: '', label: '全部' },
  { key: ChatMessageType.TEXT, label: '文字' },
  { key: ChatMessageType.IMAGE, label: '图片' },
  { key: ChatMessageType.FILE, label: '文件' }
];

function favoriteAsMessage(favorite: ChatFavorite): ChatMessage {
  return {
    id: favorite.messageId, conversationId: favorite.conversationId, senderId: favorite.senderId ?? null,
    senderName: favorite.senderName, msgType: favorite.msgType, content: favorite.content, replyToId: null,
    replyTo: null, clientMsgId: null, createdAt: favorite.messageAt, recalledAt: null, recalledBy: null,
    attachment: favorite.attachment ?? null
  };
}

@ComponentV2
export struct ChatFavoritesView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();
  @Local items: ChatFavorite[] = [];
  @Local hasMore: boolean = false;
  @Local loading: boolean = false;
  @Local loaded: boolean = false;
  @Local keyword: string = '';
  @Local kind: string = '';
  @Local imagePreview: ImagePreviewRequest | null = null;
  @Local forwardSource: ChatFavorite | null = null;
  @Local forwardKeyword: string = '';
  @Local forwarding: boolean = false;
  @Local driveSaveFavorite: ChatFavorite | null = null;
  @Local driveSaveOpen: boolean = false;
  private requestRevision: number = 0;

  @Monitor('store.chatFavoritesVersion')
  onFavoritesChanged(): void {
    this.reload();
  }

  aboutToAppear(): void {
    this.reload();
  }

  private reload(): void {
    this.load(false).catch(() => {});
  }

  private async load(more: boolean): Promise<void> {
    if (more && (this.loading || !this.hasMore)) {
      return;
    }
    const revision = ++this.requestRevision;
    this.loading = true;
    try {
      const last = more && this.items.length > 0 ? this.items[this.items.length - 1].id : undefined;
      const page: ChatFavoritePage = await this.store.listChatFavorites({
        q: this.keyword, kind: this.kind, beforeId: last, limit: CHAT_FAVORITE_PAGE
      });
      if (revision !== this.requestRevision) {
        return;
      }
      this.items = more ? this.items.concat(page.items) : page.items;
      this.hasMore = page.hasMore;
      this.loaded = true;
    } catch (error) {
      if (revision === this.requestRevision) {
        this.store.showToast((error as Error).message || '加载收藏失败');
      }
    } finally {
      if (revision === this.requestRevision) {
        this.loading = false;
      }
    }
  }

  private selectKind(key: string): void {
    if (this.kind !== key) {
      this.kind = key;
      this.reload();
    }
  }

  private copyText(content: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, content);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.store.showToast('已复制');
      }).catch(() => {});
    } catch (error) {
      this.store.showToast('复制失败');
    }
  }

  private locate(favorite: ChatFavorite): void {
    if (this.store.getConversationById(favorite.conversationId) === null) {
      this.store.showToast('你已不在该会话中，无法定位原消息');
      return;
    }
    const param: ChatThreadRouteParam = { id: favorite.conversationId, messageId: favorite.messageId };
    this.navPathStack.pushPathByName('ChatThreadPage', param);
  }

  private remove(favorite: ChatFavorite): void {
    this.store.removeChatFavorite(favorite.id).then(() => {
      this.items = this.items.filter((item: ChatFavorite): boolean => item.id !== favorite.id);
      this.store.showToast('已取消收藏');
    }).catch((error: Error) => {
      this.store.showToast(error.message || '取消收藏失败');
    });
  }

  private openPreview(favoriteId: number): void {
    const images: ImagePreviewItem[] = [];
    for (const item of this.items) {
      if (item.msgType === ChatMessageType.IMAGE && item.attachment !== undefined && item.attachment !== null &&
        item.attachment.available) {
        images.push({
          conversationId: item.conversationId, messageId: item.messageId, attachment: item.attachment,
          favoriteId: item.id
        });
      }
    }
    const index = images.findIndex((entry: ImagePreviewItem): boolean => entry.favoriteId === favoriteId);
    if (index >= 0) {
      this.imagePreview = { items: images, initialIndex: index };
    }
  }

  private async saveFile(favorite: ChatFavorite, attachment: ChatAttachment): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    const downloadId = `fav:${favorite.id}:${attachment.sha256}`;
    if (DownloadStore.obtain().isDownloading(downloadId)) {
      this.store.showToast('正在下载');
      return;
    }
    try {
      const documentPicker = new picker.DocumentViewPicker(hostContext as common.UIAbilityContext);
      const saveOptions = new picker.DocumentSaveOptions();
      saveOptions.newFileNames = [attachment.name];
      const uris = await documentPicker.save(saveOptions);
      if (uris.length === 0 || uris[0].length === 0) {
        return;
      }
      const target = chatFileDownload(attachment, false);
      const result = await DownloadStore.obtain().downloadAndSave(
        downloadId,
        attachment.name,
        target,
        uris[0],
        (onProgress: (received: number, total: number) => void, signal: DownloadCancelSignal): Promise<string> =>
          AppRuntime.getInstance().getChatFileManager().ensureDownloadedFile(
            favorite.conversationId, favorite.messageId, target, favorite.id, onProgress, signal)
      );
      if (result === 'saved') {
        this.store.showToast('已保存');
      } else if (result === 'cancelled') {
        this.store.showToast('已取消');
      } else {
        this.store.showToast('正在下载');
      }
    } catch (error) {
      this.store.showToast((error as Error).message || '下载或保存文件失败');
    }
  }

  private canForward(favorite: ChatFavorite): boolean {
    return canForwardChatMessage(favoriteAsMessage(favorite), this.store.canSendChatFiles);
  }

  private async submitForward(target: ChatConversationSummary): Promise<void> {
    const source = this.forwardSource;
    if (source === null || this.forwarding) {
      return;
    }
    this.forwarding = true;
    try {
      await this.store.forwardChatMessage(target.id, favoriteAsMessage(source));
      this.forwardSource = null;
      this.forwardKeyword = '';
      this.store.showToast(`已转发至 ${target.name}`);
    } catch (error) {
      this.store.showToast((error as Error).message || '转发失败');
    } finally {
      this.forwarding = false;
    }
  }

  @Builder
  private buildItemMenu(favorite: ChatFavorite) {
    Menu() {
      if (favorite.msgType === ChatMessageType.TEXT) {
        MenuItem({ content: '复制' })
          .onClick(() => {
            this.copyText(favorite.content);
          })
      }
      MenuItem({ content: '定位到原消息' })
        .onClick(() => {
          this.locate(favorite);
        })
      if (this.canForward(favorite)) {
        MenuItem({ content: '转发' })
          .onClick(() => {
            this.forwardSource = favorite;
            this.forwardKeyword = '';
          })
      }
      if (this.store.canUseDrive && favorite.attachment?.available) {
        MenuItem({ content: '存入微盘…' })
          .onClick(() => {
            this.driveSaveFavorite = favorite;
            this.driveSaveOpen = true;
          })
      }
      MenuItem({ content: '取消收藏' })
        .onClick(() => {
          this.remove(favorite);
        })
    }
  }

  @Builder
  private buildFavoriteContent(favorite: ChatFavorite) {
    if (favorite.msgType === ChatMessageType.TEXT) {
      Text(favorite.content)
        .fontSize(14)
        .lineHeight(21)
        .fontColor($r('app.color.text_primary'))
        .maxLines(8)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .copyOption(CopyOptions.LocalDevice)
    } else if (favorite.msgType === ChatMessageType.IMAGE && favorite.attachment !== undefined &&
      favorite.attachment !== null) {
      ChatImageBubble({
        conversationId: favorite.conversationId,
        messageId: favorite.messageId,
        attachment: favorite.attachment,
        favoriteId: favorite.id,
        onPreview: () => {
          this.openPreview(favorite.id);
        }
      })
    } else if (favorite.msgType === ChatMessageType.FILE && favorite.attachment !== undefined &&
      favorite.attachment !== null) {
      ChatFileBubble({
        conversationId: favorite.conversationId,
        messageId: favorite.messageId,
        attachment: favorite.attachment,
        onSaveFile: (_conversationId: string, _messageId: number, attachment: ChatAttachment) => {
          this.saveFile(favorite, attachment).catch(() => {});
        }
      })
    } else {
      Text('当前版本暂不支持这类收藏，请升级应用')
        .fontSize(13)
        .fontStyle(FontStyle.Italic)
        .fontColor($r('app.color.text_muted'))
    }
  }

  @Builder
  private buildDriveSaveSheet() {
    if (this.driveSaveFavorite !== null) {
      DriveTargetSheet({
        mode: 'import',
        title: '存入微盘',
        subtitle: this.driveSaveFavorite.attachment?.name ?? this.driveSaveFavorite.content,
        currentConversationId: null,
        importSources: this.getDriveSaveSources(this.driveSaveFavorite),
        onClose: () => {
          this.driveSaveOpen = false;
          this.driveSaveFavorite = null;
        },
        onDone: (message: string) => {
          this.store.showToast(message);
        }
      })
    }
  }

  private getDriveSaveSources(favorite: ChatFavorite): DriveImportSource[] {
    const source: DriveImportFavoriteSource = {
      type: 'favorite',
      favoriteId: favorite.id
    };
    return [source];
  }

  @Builder
  private buildForwardPanel() {
    Column() {
      Row({ space: 10 }) {
        Text('转发收藏')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .layoutWeight(1)
        Text('取消')
          .fontSize(14)
          .fontColor($r('app.color.brand_primary'))
          .onClick(() => {
            this.forwardSource = null;
            this.forwardKeyword = '';
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 10, bottom: 12 })
      .backgroundColor($r('app.color.bg_base'))
      .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

      TextInput({ placeholder: '搜索目标会话或联系人', text: this.forwardKeyword })
        .height(38)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_faint'))
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(999)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .padding({ left: 14, right: 14 })
        .margin({ left: 16, right: 16, top: 12, bottom: 8 })
        .onChange((val: string) => {
          this.forwardKeyword = val;
        })

      List({ space: 8 }) {
        ForEach(filterForwardConversations(this.store.conversations, this.forwardKeyword),
          (conv: ChatConversationSummary) => {
            ListItem() {
              Row({ space: 12 }) {
                ChatAvatar({
                  avatarHash: this.store.getConversationAvatarHash(conv),
                  label: conv.kind === ChatConversationKind.CHANNEL ? '厅' : conv.name,
                  avatarSize: 40,
                  tone: conv.kind === ChatConversationKind.CHANNEL
                    ? 'brandSolid'
                    : (conv.kind === ChatConversationKind.GROUP ? 'brand' : 'success'),
                  isTransfer: conv.kind === ChatConversationKind.TRANSFER
                })
                Text(conv.name)
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_title'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text(this.forwarding ? '发送中…' : '发送')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.brand_primary'))
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(14)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onClick(() => {
                this.submitForward(conv).catch(() => {});
              })
            }
          }, (conv: ChatConversationSummary) => conv.id)
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: this.store.bottomAvoidVp + 12 })
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
  }

  build() {
    NavDestination() {
      Stack() {
        Column() {
          Row() {
            Text('‹ 返回')
              .fontSize(15)
              .fontColor($r('app.color.brand_primary'))
              .onClick(() => this.navPathStack.pop())
            Text('我的收藏')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
              .layoutWeight(1)
              .textAlign(TextAlign.Center)
            Text('    ')
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })
          .backgroundColor($r('app.color.bg_base'))
          .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

          TextInput({ placeholder: '搜索收藏内容、文件名、发送人或会话', text: this.keyword })
            .height(40)
            .fontSize(14)
            .maxLength(100)
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_faint'))
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .padding({ left: 14, right: 14 })
            .margin({ left: 16, right: 16, top: 12 })
            .enterKeyType(EnterKeyType.Search)
            .onChange((val: string) => {
              const cleared = this.keyword.trim().length > 0 && val.trim().length === 0;
              this.keyword = val;
              if (cleared) {
                this.reload();
              }
            })
            .onSubmit(() => {
              this.reload();
            })

          Row({ space: 8 }) {
            ForEach(FAVORITE_KINDS, (option: FavoriteKindOption) => {
              Text(option.label)
                .fontSize(13)
                .fontWeight(this.kind === option.key ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.kind === option.key ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                .backgroundColor(this.kind === option.key ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
                .border({ width: this.kind === option.key ? 0 : 1, color: $r('app.color.border_subtle') })
                .padding({ left: 12, right: 12, top: 5, bottom: 5 })
                .borderRadius(999)
                .onClick(() => {
                  this.selectKind(option.key);
                })
            }, (option: FavoriteKindOption) => option.key)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10, bottom: 4 })

          if (this.loading && this.items.length === 0) {
            LoadingProgress()
              .width(28)
              .height(28)
              .margin({ top: 32 })
              .color($r('app.color.brand_primary'))
          } else if (this.loaded && this.items.length === 0) {
            Text(this.keyword.trim().length > 0 || this.kind.length > 0 ? '没有符合条件的收藏' :
              '还没有收藏，长按消息选择“收藏”即可添加')
              .fontSize(13)
              .fontColor($r('app.color.text_muted'))
              .margin({ top: 32 })
          }

          List({ space: 10 }) {
            ForEach(this.items, (favorite: ChatFavorite) => {
              ListItem() {
                Column({ space: 8 }) {
                  Row({ space: 6 }) {
                    Text(favorite.senderName)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .flexShrink(1)
                    Text(`· ${favorite.conversationName}`)
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                    Text(formatChatTimestamp(favorite.messageAt))
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                    Text('⋯')
                      .fontSize(18)
                      .fontColor($r('app.color.brand_primary'))
                      .padding({ left: 6, right: 2 })
                      .bindMenu(this.buildItemMenu(favorite))
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  this.buildFavoriteContent(favorite)
                }
                .width('100%')
                .padding(14)
                .alignItems(HorizontalAlign.Start)
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(14)
                .border({ width: 1, color: $r('app.color.border_subtle') })
              }
            }, (favorite: ChatFavorite) => `${favorite.id}:${favorite.attachment?.available ? '1' : '0'}`)
            if (this.hasMore) {
              ListItem() {
                Text(this.loading ? '加载中…' : '加载更多')
                  .fontSize(13)
                  .fontColor($r('app.color.brand_primary'))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .padding(10)
                  .onClick(() => {
                    this.load(true).catch(() => {});
                  })
              }
            }
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: this.store.bottomAvoidVp + 16 })
          .scrollBar(BarState.Off)
          .onReachEnd(() => {
            if (this.loaded && this.hasMore) {
              this.load(true).catch(() => {});
            }
          })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.bg_canvas'))

        if (this.forwardSource !== null) {
          this.buildForwardPanel()
        }

        if (this.imagePreview !== null) {
          ChatImagePreviewModal({
            preview: this.imagePreview,
            onClose: () => {
              this.imagePreview = null;
            }
          })
        }
      }
      .width('100%')
      .height('100%')
      .bindSheet(this.driveSaveOpen!!, this.buildDriveSaveSheet(), {
        detents: [SheetSize.LARGE, SheetSize.MEDIUM],
        showClose: false,
        dragBar: true,
        backgroundColor: $r('app.color.bg_canvas'),
        onDisappear: () => {
          this.driveSaveOpen = false;
          this.driveSaveFavorite = null;
        }
      })
    }
    .hideTitleBar(true)
    .onBackPressed((): boolean => {
      if (this.imagePreview !== null) {
        this.imagePreview = null;
        return true;
      }
      if (this.forwardSource !== null) {
        this.forwardSource = null;
        this.forwardKeyword = '';
        return true;
      }
      return false;
    })
  }
}
