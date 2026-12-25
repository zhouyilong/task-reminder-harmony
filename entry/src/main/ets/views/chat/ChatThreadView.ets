import { common, Want } from '@kit.AbilityKit';
import { KeyboardAvoidMode, promptAction, window } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { AvatarCropState } from '../../common/avatarCrop';
import { callResultText } from '../../common/chatCall';
import { snowLevel } from '../../common/chatEffects';
import {
  canForwardChatMessage, canPinOrFavoriteChatMessage, chatFileDownload, filterForwardConversations,
  formatChatMessageSummary, formatFileSize, toChatReplyPreview
} from '../../common/chatFiles';
import { canDeleteChatMessageForEveryone } from '../../common/chatHistory';
import { RECALL_WINDOW_SECONDS } from '../../common/constants';
import { parseDriveShareUrl } from '../../common/driveShareLogic';
import { MessageSegment, parseMessageSegments } from '../../common/normalize';
import { formatChatTimestamp, now, parseUtcIso } from '../../common/time';
import { AvatarCropSheet, captureAvatarWithCamera, pickAvatarFromGallery } from '../../components/AvatarCropSheet';
import { ChatAvatar } from '../../components/ChatAvatar';
import {
  ChatFileBubble, ChatImageBubble, ChatImagePreviewModal, ChatUploadStatusBar, ImagePreviewItem, ImagePreviewRequest,
  PendingChatMessageBubble
} from '../../components/ChatAttachmentViews';
import { ChatEmojiPicker } from '../../components/ChatEmojiPicker';
import { ChatSnowOverlay, ChatSnowRequest } from '../../components/ChatSnowOverlay';
import { DriveBrowserView } from '../../components/DriveBrowserView';
import { DrivePickerSheet, DriveTargetSheet } from '../../components/DriveSheets';
import { DriveShareOpenSheet } from '../../components/DriveShareSheets';
import {
  ChatAttachment, ChatConversationDetail, ChatConversationSummary, ChatMember, ChatMessage, ChatPinnedMessage,
  ChatReplyPreview, ChatSearchPage, PendingChatMessage
} from '../../models/chatModels';
import { AppRuntime } from '../../services/AppRuntime';
import { DownloadCancelSignal } from '../../services/http/ApiClient';
import { DownloadStore } from '../../stores/DownloadStore';
import { DriveImportMessageSource, DriveImportSource, DriveNode, DriveSource } from '../../models/driveModels';
import {
  ChatCallResult, ChatConversationKind, ChatMemberRole, ChatMessageType, isAttachmentMessageType
} from '../../models/kinds';
import { AppStore, ChatThreadRouteParam } from '../../stores/AppStore';
import { CallStore } from '../../stores/CallStore';

interface HighlightPart {
  text: string;
  hit: boolean;
}

type InputPanelMode = 'none' | 'emoji' | 'attach';

@ComponentV2
export struct ChatThreadView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Require @Param conversationId: string;
  // 从收藏打开时要定位的原消息。
  @Param focusMessageId: number = 0;
  @Local store: AppStore = AppStore.obtain();
  @Local pinsExpanded: boolean = false;
  @Local snowRequest: ChatSnowRequest | null = null;
  private snowSerial: number = 0;
  private effectMessageId: number = 0;
  private focusHandled: boolean = false;

  @Local inputText: string = '';
  @Local replyTarget: ChatMessage | null = null;
  @Local actionMessage: ChatMessage | null = null;
  @Local activePanel: InputPanelMode = 'none';
  @Local imagePreview: ImagePreviewRequest | null = null;
  @Local forwardSource: ChatMessage | null = null;
  @Local forwardKeyword: string = '';
  @Local forwarding: boolean = false;
  @Local atBottom: boolean = true;
  @Local unseenNewCount: number = 0;
  @Local showSearch: boolean = false;
  @Local searchText: string = '';
  @Local searchKeywords: string[] = [];
  @Local searchResults: ChatMessage[] = [];
  @Local searchHasMore: boolean = false;
  @Local searching: boolean = false;
  @Local searchDone: boolean = false;
  @Local showConversationInfo: boolean = false;
  @Local detailLoading: boolean = false;
  @Local conversationDetail: ChatConversationDetail | null = null;
  @Local groupAvatarCropUri: string = '';
  @Local groupAvatarCropOpen: boolean = false;
  @Local showDriveBrowser: boolean = false;
  @Local showDrivePicker: boolean = false;
  @Local driveSaveMessage: ChatMessage | null = null;
  @Local showDriveSave: boolean = false;
  @Local showDriveShareOpen: boolean = false;
  @Local shareOpenCode: string = '';
  @Local shareOpenPassword: string = '';
  @Local shareOpenFallbackUrl: string = '';
  @Local deleteTarget: ChatMessage | null = null;
  @Local deleteForEveryone: boolean = false;
  @Local deletingMessage: boolean = false;
  private scroller: Scroller = new Scroller();
  private inputController: TextInputController = new TextInputController();
  // 首次定位到底部之前，忽略列表初始处于顶部时触发的 onReachStart，避免打开即加载更早消息
  private initialScrolled: boolean = false;
  // 记录本次打开会话的令牌，避免跨会话/同会话切换时旧页面卸载误关新会话
  private conversationToken: number = 0;
  private lastPendingCount: number = 0;
  private lastKnownMessageId: number = 0;

  @Monitor('store.activePendingMessages')
  onPendingMessagesChanged(): void {
    const count = this.store.activePendingMessages.length;
    const grew = count > this.lastPendingCount;
    this.lastPendingCount = count;
    if (grew && this.initialScrolled && !this.store.activeHasNewer) {
      this.atBottom = true;
      this.unseenNewCount = 0;
      setTimeout(() => {
        this.scroller.scrollEdge(Edge.Bottom);
      }, 40);
    }
  }

  @Monitor('store.activeMessages')
  onActiveMessagesChanged(): void {
    const messages = this.store.activeMessages;
    const latestId = messages.length > 0 ? messages[messages.length - 1].id : 0;
    if (!this.initialScrolled) {
      this.lastKnownMessageId = latestId;
      return;
    }
    if (latestId > this.lastKnownMessageId) {
      if (!this.store.activeHasNewer) {
        if (this.atBottom) {
          setTimeout(() => {
            this.scroller.scrollEdge(Edge.Bottom);
          }, 40);
        } else {
          let added = 0;
          for (let i = messages.length - 1; i >= 0; i--) {
            if (messages[i].id <= this.lastKnownMessageId) {
              break;
            }
            if (messages[i].senderId !== this.store.userId) {
              added++;
            }
          }
          if (added > 0) {
            this.unseenNewCount += added;
          }
        }
      }
      this.lastKnownMessageId = latestId;
    }
  }

  // 置顶条出现或消失会改变列表高度，原本停在底部时保持最新消息可见。
  @Monitor('store.activePins')
  onActivePinsChanged(): void {
    if (this.initialScrolled && this.atBottom && !this.store.activeHasNewer) {
      setTimeout(() => {
        this.scroller.scrollEdge(Edge.Bottom);
      }, 60);
    }
  }

  // 自己发的消息会从请求结果与实时事件各来一次，按消息 ID 只算一次。
  @Monitor('store.liveChatMessage')
  onLiveChatMessage(): void {
    const message = this.store.liveChatMessage;
    if (message === null || message.conversationId !== this.conversationId || message.id <= this.effectMessageId) {
      return;
    }
    this.effectMessageId = message.id;
    if (!this.store.chatEffectsEnabled || message.msgType !== ChatMessageType.TEXT || message.recalledAt !== null) {
      return;
    }
    const level = snowLevel(message.content);
    if (level > 0) {
      this.snowRequest = { serial: ++this.snowSerial, level: level };
    }
  }

  // 软键盘高度（px），键盘弹出时输入区不再叠加底部小白条避让
  @Local keyboardHeightPx: number = 0;
  private chatWindow: window.Window | null = null;
  private keyboardListener: (height: number) => void = (height: number) => {
    const wasHidden = this.keyboardHeightPx <= 0;
    this.keyboardHeightPx = height;
    if (wasHidden && height > 0) {
      this.activePanel = 'none';
      // 键盘弹出后列表变矮，保持最新消息可见
      setTimeout(() => {
        this.scroller.scrollEdge(Edge.Bottom);
      }, 60);
    }
  };

  aboutToAppear(): void {
    // 键盘弹出时压缩页面高度（而非默认的整体上推），保证顶部标题栏始终可见
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    this.inputText = this.store.getChatDraft(this.conversationId);
    this.listenKeyboard();
    this.loadAndScrollToBottom();
    this.store.refreshMyAvatarAndContacts().catch(() => {});
  }

  private updateInputText(value: string): void {
    this.inputText = value;
    this.store.setChatDraft(this.conversationId, value);
  }

  private listenKeyboard(): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    window.getLastWindow(hostContext).then((win: window.Window) => {
      this.chatWindow = win;
      win.on('keyboardHeightChange', this.keyboardListener);
    }).catch(() => {});
  }

  private inputBottomPadding(): number {
    return this.keyboardHeightPx > 0 ? 10 : this.store.bottomAvoidVp + 10;
  }

  private loadAndScrollToBottom(): void {
    this.initialScrolled = false;
    this.lastPendingCount = 0;
    this.atBottom = true;
    this.unseenNewCount = 0;
    const opening = this.store.openConversation(this.conversationId);
    this.conversationToken = this.store.getActiveConversationToken();
    opening.then(() => {
      this.lastPendingCount = this.store.activePendingMessages.length;
      const messages = this.store.activeMessages;
      this.lastKnownMessageId = messages.length > 0 ? messages[messages.length - 1].id : 0;
      this.scrollToBottomAfterRender();
      if (this.focusMessageId > 0 && !this.focusHandled) {
        this.focusHandled = true;
        setTimeout(() => {
          this.locateMessage(this.focusMessageId);
        }, 300);
      }
    }).catch(() => {
      this.initialScrolled = true;
      this.store.showToast('加载消息失败');
    });
  }

  // 等待列表完成渲染与布局后再滚到底部；第二次兜底处理多行消息高度测量后的偏差
  private scrollToBottomAfterRender(): void {
    setTimeout(() => {
      this.scroller.scrollEdge(Edge.Bottom);
      setTimeout(() => {
        this.scroller.scrollEdge(Edge.Bottom);
        this.initialScrolled = true;
      }, 120);
    }, 30);
  }

  aboutToDisappear(): void {
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.OFFSET);
    if (this.chatWindow !== null) {
      try {
        this.chatWindow.off('keyboardHeightChange', this.keyboardListener);
      } catch (error) {
        // 窗口已销毁时忽略
      }
      this.chatWindow = null;
    }
    this.store.closeActiveConversation(this.conversationId, this.conversationToken);
  }

  private getConversation(): ChatConversationSummary | null {
    return this.store.getConversationById(this.conversationId);
  }

  private isTransferConversation(): boolean {
    return this.getConversation()?.kind === ChatConversationKind.TRANSFER;
  }

  private canRecall(msg: ChatMessage): boolean {
    if (this.isTransferConversation() || msg.recalledAt !== null) {
      return false;
    }
    if (msg.msgType !== ChatMessageType.TEXT && !isAttachmentMessageType(msg.msgType)) {
      return false;
    }
    const conv = this.getConversation();
    if (conv !== null && conv.kind === ChatConversationKind.GROUP && conv.myRole === ChatMemberRole.OWNER) {
      return true;
    }
    if (msg.senderId !== this.store.userId) {
      return false;
    }
    const created = parseUtcIso(msg.createdAt);
    if (created === null) {
      return false;
    }
    return (now().getTime() - created.getTime()) / 1000 <= RECALL_WINDOW_SECONDS;
  }

  private canLongPressMessage(msg: ChatMessage): boolean {
    if (msg.recalledAt !== null) {
      return false;
    }
    return msg.msgType === ChatMessageType.TEXT || isAttachmentMessageType(msg.msgType);
  }

  private togglePanel(target: InputPanelMode): void {
    if (this.activePanel === target) {
      this.activePanel = 'none';
      return;
    }
    this.inputController.stopEditing();
    this.activePanel = target;
    setTimeout(() => {
      this.scroller.scrollEdge(Edge.Bottom);
    }, 60);
  }

  private insertEmoji(emoji: string): void {
    this.updateInputText(this.inputText + emoji);
    this.store.recordRecentEmoji(emoji);
    this.store.notifyChatTyping(this.conversationId);
  }

  private backspaceInput(): void {
    const text = this.inputText;
    if (text.length === 0) {
      return;
    }
    let lastStart = 0;
    let index = 0;
    while (index < text.length) {
      lastStart = index;
      const cp = text.codePointAt(index) ?? 0;
      index += cp > 0xffff ? 2 : 1;
    }
    this.updateInputText(text.slice(0, lastStart));
  }

  private openImagePreview(messageId: number): void {
    const items: ImagePreviewItem[] = [];
    for (const msg of this.store.activeMessages) {
      if (msg.recalledAt === null && msg.msgType === ChatMessageType.IMAGE &&
        msg.attachment !== undefined && msg.attachment !== null && msg.attachment.available) {
        items.push({
          conversationId: msg.conversationId,
          messageId: msg.id,
          attachment: msg.attachment
        });
      }
    }
    const index = items.findIndex((item: ImagePreviewItem): boolean => item.messageId === messageId);
    if (index >= 0) {
      this.imagePreview = { items: items, initialIndex: index };
    }
  }

  private async submitForward(target: ChatConversationSummary): Promise<void> {
    const source = this.forwardSource;
    if (source === null || this.forwarding) {
      return;
    }
    this.forwarding = true;
    try {
      await this.store.forwardChatMessage(target.id, source);
      this.forwardSource = null;
      this.forwardKeyword = '';
      this.store.showToast(`已转发至 ${target.name}`);
      if (target.id === this.conversationId && !this.store.activeHasNewer) {
        this.jumpToBottom();
      }
    } catch (error) {
      this.store.showToast((error as Error).message || '转发失败');
    } finally {
      this.forwarding = false;
    }
  }

  private jumpToBottom(): void {
    this.atBottom = true;
    this.unseenNewCount = 0;
    this.scroller.scrollEdge(Edge.Bottom);
  }

  private async pickAndSendImages(): Promise<void> {
    if (!this.store.canSendChatFiles) {
      this.store.showToast('当前服务端暂不支持发送图片');
      return;
    }
    this.activePanel = 'none';
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 9;
      const photoPicker = new photoAccessHelper.PhotoViewPicker();
      const result = await photoPicker.select(options);
      const uris = result.photoUris;
      if (uris.length === 0) {
        return;
      }
      await this.enqueueSelectedFiles(uris, 'image');
    } catch (error) {
      this.store.showToast(`选择图片失败：${(error as Error).message || '请稍后重试'}`);
    }
  }

  private async pickAndSendFiles(): Promise<void> {
    if (!this.store.canSendChatFiles) {
      this.store.showToast('当前服务端暂不支持发送文件');
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    this.activePanel = 'none';
    try {
      const abilityContext = hostContext as common.UIAbilityContext;
      const documentPicker = new picker.DocumentViewPicker(abilityContext);
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 5;
      const uris = await documentPicker.select(options);
      if (uris.length === 0) {
        return;
      }
      await this.enqueueSelectedFiles(uris, 'file');
    } catch (error) {
      this.store.showToast(`选择文件失败：${(error as Error).message || '请稍后重试'}`);
    }
  }

  private async enqueueSelectedFiles(uris: string[], preferredKind: 'image' | 'file'): Promise<void> {
    const reply = this.replyTarget;
    const replyPreview: ChatReplyPreview | null = reply !== null ? toChatReplyPreview(reply) : null;
    this.replyTarget = null;
    try {
      const queued = await this.store.enqueueChatAttachments(
        this.conversationId,
        uris,
        preferredKind,
        reply !== null ? reply.id : null,
        replyPreview
      );
      if (queued > 0) {
        setTimeout(() => {
          this.scroller.scrollEdge(Edge.Bottom);
        }, 60);
      }
    } catch (error) {
      this.replyTarget = reply;
      this.store.showToast((error as Error).message || '发送失败');
    }
  }

  private async sendSelectedDriveNodes(nodes: DriveNode[]): Promise<void> {
    if (nodes.length === 0) {
      return;
    }
    const reply = this.replyTarget;
    const replyPreview: ChatReplyPreview | null = reply !== null ? toChatReplyPreview(reply) : null;
    this.replyTarget = null;
    try {
      const queued = await this.store.sendDriveNodesToConversation(
        this.conversationId,
        nodes,
        reply !== null ? reply.id : null,
        replyPreview
      );
      if (queued > 0) {
        setTimeout(() => {
          this.scroller.scrollEdge(Edge.Bottom);
        }, 60);
      }
    } catch (error) {
      this.replyTarget = reply;
      this.store.showToast((error as Error).message || '发送微盘文件失败');
    }
  }

  private handleDriveLocateMessage(source: DriveSource): void {
    this.showDriveBrowser = false;
    if (source.conversationId === this.conversationId) {
      this.locateMessage(source.messageId);
      return;
    }
    if (this.store.getConversationById(source.conversationId) === null) {
      this.store.showToast('你已不在原来的会话中');
      return;
    }
    const param: ChatThreadRouteParam = {
      id: source.conversationId,
      messageId: source.messageId
    };
    this.navPathStack.pushPathByName('ChatThreadPage', param);
  }

  private getDriveSaveSources(message: ChatMessage): DriveImportSource[] {
    const source: DriveImportMessageSource = {
      type: 'message',
      conversationId: this.conversationId,
      messageId: message.id
    };
    return [source];
  }

  private async saveAttachmentFile(conversationId: string, messageId: number,
    attachment: ChatAttachment): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    const downloadId = `msg:${conversationId}:${messageId}:${attachment.sha256}`;
    if (DownloadStore.obtain().isDownloading(downloadId)) {
      this.store.showToast('正在下载');
      return;
    }
    try {
      const abilityContext = hostContext as common.UIAbilityContext;
      const documentPicker = new picker.DocumentViewPicker(abilityContext);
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
            conversationId, messageId, target, 0, onProgress, signal)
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

  private splitHighlight(text: string, keywords: string[]): HighlightPart[] {
    const lower = text.toLowerCase();
    const marks: boolean[] = [];
    for (let i = 0; i < text.length; i++) {
      marks.push(false);
    }
    for (const keyword of keywords) {
      const needle = keyword.toLowerCase();
      if (needle.length === 0 || needle.length !== keyword.length) {
        continue;
      }
      let from = 0;
      while (from < lower.length) {
        const at = lower.indexOf(needle, from);
        if (at < 0) {
          break;
        }
        for (let i = at; i < at + needle.length && i < marks.length; i++) {
          marks[i] = true;
        }
        from = at + needle.length;
      }
    }
    const parts: HighlightPart[] = [];
    let start = 0;
    for (let i = 1; i <= text.length; i++) {
      if (i === text.length || marks[i] !== marks[start]) {
        parts.push({ text: text.slice(start, i), hit: marks[start] });
        start = i;
      }
    }
    return parts;
  }

  private async runSearch(loadMore: boolean): Promise<void> {
    const keyword = this.searchText.trim();
    if (keyword.length === 0 || this.searching) {
      return;
    }
    this.searching = true;
    try {
      const before = loadMore && this.searchResults.length > 0 ?
        this.searchResults[this.searchResults.length - 1].id : undefined;
      const page: ChatSearchPage = await this.store.searchChatMessages(this.conversationId, keyword, before);
      if (!loadMore) {
        this.searchKeywords = keyword.split(/\s+/).filter((item: string): boolean => item.length > 0);
      }
      this.searchResults = loadMore ? this.searchResults.concat(page.messages) : page.messages;
      this.searchHasMore = page.hasMore;
      this.searchDone = true;
    } catch (error) {
      this.store.showToast('搜索失败，请稍后重试');
    } finally {
      this.searching = false;
    }
  }

  private locateMessage(messageId: number): void {
    const index = this.store.activeMessages.findIndex((item: ChatMessage): boolean => item.id === messageId);
    if (index >= 0) {
      this.scroller.scrollToIndex(index + 1, true, ScrollAlign.CENTER);
      return;
    }
    if (this.store.canSearchChat) {
      this.jumpToMessage(messageId).catch(() => {});
    } else {
      this.store.showToast('原消息不在当前列表中');
    }
  }

  private async jumpToMessage(messageId: number): Promise<void> {
    try {
      await this.store.loadChatAround(this.conversationId, messageId);
      this.showSearch = false;
      setTimeout(() => {
        const index = this.store.activeMessages.findIndex((item: ChatMessage): boolean => item.id === messageId);
        if (index >= 0) {
          this.scroller.scrollToIndex(index + 1, true, ScrollAlign.CENTER);
        }
      }, 150);
    } catch (error) {
      this.store.showToast('定位消息失败');
    }
  }

  private confirmClear(): void {
    const transfer = this.isTransferConversation();
    this.getUIContext().getPromptAction().showDialog({
      title: '清空聊天记录',
      message: transfer
        ? '清空后所有设备上的记录都会同步删除，且无法恢复。'
        : '只清空你自己的记录，对方不受影响，清空后无法恢复。',
      buttons: [
        { text: '取消', color: $r('app.color.text_muted') },
        { text: '清空', color: $r('app.color.semantic_danger_text') }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 1) {
        this.store.clearChatConversation(this.conversationId).then(() => {
          this.store.showToast(transfer ? '已清空所有设备上的记录' : '已清空聊天记录');
        }).catch(() => {
          this.store.showToast('清空失败');
        });
      }
    }).catch(() => {});
  }

  private canOfferDeleteForEveryone(msg: ChatMessage): boolean {
    return this.store.canDeleteChatForEveryone &&
      canDeleteChatMessageForEveryone(msg, this.store.userId, this.getConversation());
  }

  private openDeleteConfirm(msg: ChatMessage): void {
    if (this.isTransferConversation()) {
      this.getUIContext().getPromptAction().showDialog({
        title: '删除消息',
        message: '删除后所有设备将同步移除这条消息，无法恢复。',
        buttons: [
          { text: '取消', color: $r('app.color.text_muted') },
          { text: '删除', color: $r('app.color.semantic_danger_text') }
        ]
      }).then((result: promptAction.ShowDialogSuccessResponse) => {
        if (result.index === 1) {
          this.store.hideChatMessages(this.conversationId, [msg.id]).then(() => {
            this.store.showToast('已删除');
          }).catch(() => {
            this.store.showToast('删除失败');
          });
        }
      }).catch(() => {});
      return;
    }
    this.deleteForEveryone = false;
    this.deletingMessage = false;
    this.deleteTarget = msg;
  }

  private async submitDeleteMessage(): Promise<void> {
    const target = this.deleteTarget;
    if (target === null || this.deletingMessage) {
      return;
    }
    const forEveryone = this.canOfferDeleteForEveryone(target) && this.deleteForEveryone;
    this.deletingMessage = true;
    try {
      await this.store.hideChatMessages(this.conversationId, [target.id], forEveryone);
      this.deleteTarget = null;
      this.deleteForEveryone = false;
      this.store.showToast(forEveryone ? '已从所有成员的聊天记录中删除' : '已删除，仅对你自己生效');
    } catch (error) {
      this.store.showToast((error as Error).message || '删除失败');
    } finally {
      this.deletingMessage = false;
    }
  }

  @Builder
  private buildDeleteConfirmOverlay() {
    Column() {
      Column({ space: 14 }) {
        Text('删除消息')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .width('100%')

        Text(this.deleteTarget !== null && this.canOfferDeleteForEveryone(this.deleteTarget) && this.deleteForEveryone
          ? '将从所有成员的聊天记录中永久删除这条消息，不留撤回提示且无法恢复。'
          : '只从你自己的聊天记录中删除，对方不受影响。')
          .fontSize(13)
          .lineHeight(19)
          .fontColor(this.deleteTarget !== null && this.canOfferDeleteForEveryone(this.deleteTarget) && this.deleteForEveryone
            ? $r('app.color.semantic_danger_text')
            : $r('app.color.text_muted'))
          .width('100%')

        if (this.deleteTarget !== null && this.canOfferDeleteForEveryone(this.deleteTarget)) {
          Row({ space: 10 }) {
            Checkbox()
              .select(this.deleteForEveryone)
              .selectedColor($r('app.color.semantic_danger'))
              .onChange((checked: boolean) => {
                this.deleteForEveryone = checked;
              })

            Column({ space: 2 }) {
              Text('同时从对方的聊天记录中删除')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title'))
              Text('没有时间限制；对方已另存或存入微盘的文件不受影响')
                .fontSize(11)
                .lineHeight(16)
                .fontColor($r('app.color.text_faint'))
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .backgroundColor($r('app.color.bg_muted'))
          .borderRadius(12)
          .onClick(() => {
            this.deleteForEveryone = !this.deleteForEveryone;
          })
        }

        Row({ space: 10 }) {
          Button('取消')
            .type(ButtonType.Capsule)
            .layoutWeight(1)
            .height(40)
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.bg_muted'))
            .enabled(!this.deletingMessage)
            .onClick(() => {
              this.deleteTarget = null;
              this.deleteForEveryone = false;
            })

          Button(this.deletingMessage ? '删除中…' : '确认删除')
            .type(ButtonType.Capsule)
            .layoutWeight(1)
            .height(40)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.semantic_danger'))
            .enabled(!this.deletingMessage)
            .onClick(() => {
              this.submitDeleteMessage().catch(() => {});
            })
        }
        .width('100%')
      }
      .width('86%')
      .constraintSize({ maxWidth: 360 })
      .padding(20)
      .backgroundColor($r('app.color.bg_surface'))
      .borderRadius(20)
      .border({ width: 1, color: $r('app.color.border_subtle') })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.overlay_scrim'))
    .onClick(() => {
      if (!this.deletingMessage) {
        this.deleteTarget = null;
        this.deleteForEveryone = false;
      }
    })
  }

  private isGroupOwner(): boolean {
    const conv = this.getConversation();
    return conv !== null && conv.kind === ChatConversationKind.GROUP && conv.myRole === ChatMemberRole.OWNER;
  }

  private openConversationInfo(): void {
    if (this.isTransferConversation()) {
      return;
    }
    this.activePanel = 'none';
    this.showConversationInfo = true;
    this.loadConversationDetail();
  }

  private loadConversationDetail(): void {
    this.detailLoading = true;
    const target = this.conversationId;
    this.store.getConversationDetail(target)
      .then((detail: ChatConversationDetail) => {
        if (this.conversationId === target) {
          this.conversationDetail = detail;
        }
      })
      .catch(() => {
        if (this.conversationId === target) {
          this.store.showToast('加载成员信息失败');
        }
      })
      .finally(() => {
        if (this.conversationId === target) {
          this.detailLoading = false;
        }
      });
  }

  private async selectGroupAvatarFromGallery(): Promise<void> {
    try {
      const uri = await pickAvatarFromGallery();
      if (uri !== null) {
        this.showConversationInfo = false;
        this.groupAvatarCropUri = uri;
        this.groupAvatarCropOpen = true;
      }
    } catch (error) {
      this.store.showToast(`选择图片失败：${(error as Error).message || '请稍后重试'}`);
    }
  }

  private async captureGroupAvatar(): Promise<void> {
    try {
      const uri = await captureAvatarWithCamera(this.getUIContext().getHostContext());
      if (uri !== null) {
        this.showConversationInfo = false;
        this.groupAvatarCropUri = uri;
        this.groupAvatarCropOpen = true;
      }
    } catch (error) {
      this.store.showToast(`拍照失败：${(error as Error).message || '请稍后重试'}`);
    }
  }

  private confirmRemoveGroupAvatar(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '移除群头像',
      message: '移除后将恢复显示群名称首字头像。',
      buttons: [
        { text: '取消', color: $r('app.color.text_muted') },
        { text: '移除', color: $r('app.color.semantic_danger_text') }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 1) {
        this.store.removeGroupAvatar(this.conversationId).then(() => {
          this.store.showToast('已移除群头像');
          this.loadConversationDetail();
        }).catch((error: Error) => {
          this.store.showToast(error.message || '移除群头像失败');
        });
      }
    }).catch(() => {});
  }

  @Builder
  private buildGroupAvatarMenu() {
    Menu() {
      MenuItem({ content: '从相册选择' })
        .onClick(() => {
          this.selectGroupAvatarFromGallery().catch(() => {});
        })
      MenuItem({ content: '拍照上传' })
        .onClick(() => {
          this.captureGroupAvatar().catch(() => {});
        })
      if ((this.getConversation()?.avatar ?? null) !== null) {
        MenuItem({ content: '移除群头像' })
          .onClick(() => {
            this.confirmRemoveGroupAvatar();
          })
      }
    }
  }

  @Builder
  private buildConversationInfoSheet() {
    Column({ space: 14 }) {
      Row({ space: 12 }) {
        Text(this.getConversation()?.kind === ChatConversationKind.GROUP ? '群信息与成员' : '会话信息')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ right: 40 })

      // 会话概览与群头像设置
      Row({ space: 14 }) {
        if (this.isGroupOwner() && this.store.canChatAvatars) {
          Row() {
            ChatAvatar({
              avatarHash: this.store.getConversationAvatarHash(this.getConversation()),
              label: this.getConversation()?.name ?? '群',
              avatarSize: 60,
              tone: 'brand',
              editableBadge: true
            })
          }
          .bindMenu(this.buildGroupAvatarMenu())
        } else {
          ChatAvatar({
            avatarHash: this.store.getConversationAvatarHash(this.getConversation()),
            label: this.getConversation()?.kind === ChatConversationKind.CHANNEL
              ? '厅'
              : (this.getConversation()?.name ?? '聊'),
            avatarSize: 60,
            tone: this.getConversation()?.kind === ChatConversationKind.CHANNEL
              ? 'brandSolid'
              : (this.getConversation()?.kind === ChatConversationKind.GROUP ? 'brand' : 'success')
          })
        }

        Column({ space: 4 }) {
          Text(this.getConversation()?.name ?? '团队聊天')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${this.getConversation()?.memberCount ?? this.conversationDetail?.members.length ?? 0} 位成员`)
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.isGroupOwner() && this.store.canChatAvatars) {
          Text('群头像')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(999)
            .backgroundColor($r('app.color.brand_soft'))
            .bindMenu(this.buildGroupAvatarMenu())
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor($r('app.color.bg_canvas'))
      .borderRadius(14)
      .alignItems(VerticalAlign.Center)

      Text('成员列表')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_muted'))
        .width('100%')

      if (this.detailLoading && this.conversationDetail === null) {
        Column() {
          LoadingProgress()
            .width(28)
            .height(28)
            .color($r('app.color.brand_primary'))
        }
        .width('100%')
        .padding({ top: 24, bottom: 24 })
        .alignItems(HorizontalAlign.Center)
      } else if (this.conversationDetail !== null) {
        List({ space: 8 }) {
          ForEach(this.conversationDetail.members, (member: ChatMember) => {
            ListItem() {
              Row({ space: 12 }) {
                Stack({ alignContent: Alignment.BottomEnd }) {
                  ChatAvatar({
                    avatarHash: member.enabled
                      ? (this.store.getUserAvatarHash(member.userId) ?? member.avatar ?? null)
                      : null,
                    label: member.nickname,
                    avatarSize: 38,
                    tone: member.enabled ? 'brand' : 'muted'
                  })
                  Circle()
                    .width(9)
                    .height(9)
                    .fill(member.online ? $r('app.color.semantic_success') : $r('app.color.text_faint'))
                    .stroke($r('app.color.bg_surface'))
                    .strokeWidth(1.5)
                }

                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text(member.nickname)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(member.enabled ? $r('app.color.text_title') : $r('app.color.text_faint'))
                    if (member.role === ChatMemberRole.OWNER) {
                      Text('群主')
                        .fontSize(10)
                        .fontColor($r('app.color.brand_text'))
                        .backgroundColor($r('app.color.brand_soft'))
                        .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                        .borderRadius(999)
                    }
                    if (!member.enabled) {
                      Text('已停用')
                        .fontSize(10)
                        .fontColor($r('app.color.text_faint'))
                        .backgroundColor($r('app.color.bg_muted'))
                        .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                        .borderRadius(999)
                    }
                  }
                  Text(`@${member.username}`)
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .backgroundColor($r('app.color.bg_canvas'))
              .borderRadius(12)
            }
          }, (m: ChatMember) => `${m.userId}:${m.online}:${m.role}`)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: this.store.bottomAvoidVp + 16 })
    .backgroundColor($r('app.color.bg_surface'))
  }

  @Builder
  private buildHeaderMenu() {
    Menu() {
      if (!this.isTransferConversation()) {
        MenuItem({ content: this.getConversation()?.kind === ChatConversationKind.GROUP ? '群信息与群头像' : '会话成员' })
          .onClick(() => {
            this.openConversationInfo();
          })
      }
      MenuItem({ content: '刷新' })
        .onClick(() => {
          this.loadAndScrollToBottom();
        })
      if (this.store.canPinChatConversation) {
        MenuItem({ content: this.getConversation()?.pinnedAt ? '取消置顶会话' : '置顶会话' })
          .onClick(() => {
            this.togglePinnedConversation();
          })
      }
      if (!this.isTransferConversation()) {
        MenuItem({ content: this.getConversation()?.muted === true ? '关闭免打扰' : '开启免打扰' })
          .onClick(() => {
            this.toggleMutedConversation();
          })
      }
      MenuItem({ content: this.store.chatEffectsEnabled ? '关闭聊天特效' : '开启聊天特效' })
        .onClick(() => {
          this.store.setChatEffectsEnabled(!this.store.chatEffectsEnabled).catch(() => {});
        })
      if (this.store.canHideChat) {
        MenuItem({ content: '清空聊天记录' })
          .onClick(() => {
            this.confirmClear();
          })
      }
    }
  }

  @Builder
  private buildSearchPanel() {
    Column() {
      Row({ space: 8 }) {
        TextInput({ placeholder: '搜索历史消息或文件名，关键字用空格分隔', text: this.searchText })
          .layoutWeight(1)
          .height(38)
          .fontSize(14)
          .maxLength(100)
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_faint'))
          .backgroundColor($r('app.color.bg_input'))
          .borderRadius(999)
          .enterKeyType(EnterKeyType.Search)
          .onChange((val: string) => {
            this.searchText = val;
          })
          .onSubmit(() => {
            this.runSearch(false).catch(() => {});
          })
        Text('取消')
          .fontSize(14)
          .fontColor($r('app.color.brand_primary'))
          .onClick(() => {
            this.showSearch = false;
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })
      .backgroundColor($r('app.color.bg_base'))

      if (this.searching && this.searchResults.length === 0) {
        LoadingProgress().width(28).height(28).margin({ top: 32 })
          .color($r('app.color.brand_primary'))
      } else if (this.searchDone && this.searchResults.length === 0) {
        Text('没有找到匹配的消息')
          .fontSize(13)
          .fontColor($r('app.color.text_muted'))
          .margin({ top: 32 })
      }

      List({ space: 8 }) {
        ForEach(this.searchResults, (msg: ChatMessage) => {
          ListItem() {
            Column({ space: 4 }) {
              Row() {
                Text(msg.senderName)
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .layoutWeight(1)
                Text(formatChatTimestamp(msg.createdAt))
                  .fontSize(11)
                  .fontColor($r('app.color.text_faint'))
              }
              .width('100%')
              Text() {
                if (msg.msgType === ChatMessageType.FILE) {
                  Span('[文件] ')
                    .fontColor($r('app.color.brand_text'))
                    .fontWeight(FontWeight.Medium)
                }
                ForEach(this.splitHighlight(msg.content, this.searchKeywords), (part: HighlightPart) => {
                  Span(part.text)
                    .fontColor(part.hit ? $r('app.color.brand_text') : $r('app.color.text_primary'))
                    .fontWeight(part.hit ? FontWeight.Bold : FontWeight.Normal)
                    .backgroundColor(part.hit ? $r('app.color.brand_soft') : Color.Transparent)
                }, (part: HighlightPart, i: number) => `${i}:${part.text.length}`)
              }
              .fontSize(14)
              .lineHeight(20)
              .maxLines(4)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .padding(12)
            .alignItems(HorizontalAlign.Start)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(12)
            .onClick(() => {
              this.jumpToMessage(msg.id).catch(() => {});
            })
          }
        }, (msg: ChatMessage) => `${msg.id}`)
        if (this.searchHasMore) {
          ListItem() {
            Text(this.searching ? '加载中…' : '加载更多结果')
              .fontSize(13)
              .fontColor($r('app.color.brand_primary'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding(10)
              .onClick(() => {
                this.runSearch(true).catch(() => {});
              })
          }
        }
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 14, right: 14, top: 8, bottom: this.store.bottomAvoidVp + 8 })
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
  }

  private openSafeExternalLink(url: string): void {
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return;
    }
    if (this.store.canUseDriveShare) {
      const parsed = parseDriveShareUrl(url);
      if (parsed !== null) {
        this.shareOpenCode = parsed.code;
        this.shareOpenPassword = parsed.password;
        this.shareOpenFallbackUrl = url;
        this.showDriveShareOpen = true;
        return;
      }
    }
    this.openInSystemBrowser(url);
  }

  private openInSystemBrowser(url: string): void {
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    const abilityContext = hostContext as common.UIAbilityContext;
    const want: Want = {
      action: 'ohos.want.action.viewData',
      uri: url
    };
    abilityContext.startAbility(want).catch(() => {
      this.store.showToast('无法拉起系统浏览器');
    });
  }

  private copyMessage(content: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, content);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.store.showToast('已复制消息');
      }).catch(() => {});
    } catch (error) {
      this.store.showToast('复制失败');
    }
  }

  private findPin(messageId: number): ChatPinnedMessage | null {
    return this.store.activePins.find((pin: ChatPinnedMessage): boolean => pin.message.id === messageId) ?? null;
  }

  private setMessagePinned(messageId: number, pinned: boolean): void {
    this.store.setChatPin(this.conversationId, messageId, pinned).then(() => {
      this.store.showToast(!pinned ? '已取消置顶' : (this.isTransferConversation() ? '已置顶' : '已置顶，会话成员都能看到'));
    }).catch((error: Error) => {
      this.store.showToast(`${pinned ? '置顶' : '取消置顶'}失败：${error.message || '请稍后重试'}`);
    });
  }

  private favoriteMessage(message: ChatMessage): void {
    this.store.addChatFavorite(this.conversationId, message.id).then(() => {
      this.store.showToast('已收藏');
    }).catch((error: Error) => {
      this.store.showToast(`收藏失败：${error.message || '请稍后重试'}`);
    });
  }

  private togglePinnedConversation(): void {
    const pinned = Boolean(this.getConversation()?.pinnedAt);
    this.store.setConversationPinned(this.conversationId, !pinned).then(() => {
      this.store.showToast(pinned ? '已取消置顶会话' : '已置顶会话，只对你自己生效');
    }).catch((error: Error) => {
      this.store.showToast(error.message || '操作失败');
    });
  }

  private toggleMutedConversation(): void {
    const muted = this.getConversation()?.muted === true;
    this.store.setConversationMuted(this.conversationId, !muted).then(() => {
      this.store.showToast(muted ? '已关闭免打扰' : '已开启免打扰');
    }).catch((error: Error) => {
      this.store.showToast(error.message || '操作失败');
    });
  }

  // 对方打来但没有接通（未接、对方取消、自己拒绝）用醒目的颜色，与桌面端一致。
  private callTextColor(msg: ChatMessage, isMine: boolean): ResourceColor {
    if (isMine) {
      return $r('app.color.text_on_brand');
    }
    return msg.call?.result === ChatCallResult.COMPLETED ? $r('app.color.text_primary') :
      $r('app.color.semantic_danger_text');
  }

  private canCall(): boolean {
    const conversation = this.getConversation();
    return this.store.canChatCall && conversation !== null && conversation.kind === ChatConversationKind.DIRECT &&
      conversation.peer !== null;
  }

  private startCall(): void {
    const conversation = this.getConversation();
    if (conversation === null || !this.canCall()) {
      return;
    }
    if (!this.store.sseConnected) {
      this.store.showToast('连接恢复后才能通话');
      return;
    }
    this.inputController.stopEditing();
    CallStore.obtain().startOutgoing({
      conversationId: conversation.id,
      peerName: conversation.name,
      peerAvatar: this.store.getConversationAvatarHash(conversation)
    }).catch(() => {});
  }

  private pinSummary(pin: ChatPinnedMessage): string {
    return `${pin.message.senderName}：${formatChatMessageSummary(pin.message.msgType, pin.message.content)}`;
  }

  @Builder
  private buildPinBar() {
    if (this.store.canPinChatMessage && this.store.activePins.length > 0) {
      Column() {
        Row({ space: 8 }) {
          Text('置顶')
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_text'))
            .backgroundColor($r('app.color.brand_soft'))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(999)
          Text(this.pinSummary(this.store.activePins[0]))
            .fontSize(12)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
            .onClick(() => {
              this.pinsExpanded = false;
              this.locateMessage(this.store.activePins[0].message.id);
            })
          if (this.store.activePins.length > 1) {
            Text(this.pinsExpanded ? '收起' : `共 ${this.store.activePins.length} 条`)
              .fontSize(12)
              .fontColor($r('app.color.brand_primary'))
              .onClick(() => {
                this.pinsExpanded = !this.pinsExpanded;
              })
          } else if (this.store.activePins[0].canUnpin) {
            Text('取消置顶')
              .fontSize(12)
              .fontColor($r('app.color.brand_primary'))
              .onClick(() => {
                this.setMessagePinned(this.store.activePins[0].message.id, false);
              })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 7, bottom: 7 })

        if (this.pinsExpanded && this.store.activePins.length > 1) {
          List() {
            ForEach(this.store.activePins, (pin: ChatPinnedMessage) => {
              ListItem() {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(this.pinSummary(pin))
                      .fontSize(13)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(`${pin.pinnedByName} 置顶于 ${formatChatTimestamp(pin.pinnedAt)}`)
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  .onClick(() => {
                    this.pinsExpanded = false;
                    this.locateMessage(pin.message.id);
                  })
                  if (pin.canUnpin) {
                    Text('取消置顶')
                      .fontSize(12)
                      .fontColor($r('app.color.brand_primary'))
                      .onClick(() => {
                        this.setMessagePinned(pin.message.id, false);
                      })
                  }
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 8, bottom: 8 })
              }
            }, (pin: ChatPinnedMessage) => `${pin.message.id}:${pin.canUnpin ? '1' : '0'}`)
          }
          .width('100%')
          .constraintSize({ maxHeight: 260 })
          .divider({ strokeWidth: 1, color: $r('app.color.border_subtle'), startMargin: 16, endMargin: 16 })
          .scrollBar(BarState.Off)
          .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
        }
      }
      .width('100%')
      .backgroundColor($r('app.color.bg_elevated'))
      .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })
    }
  }

  @Builder
  private buildForwardPanel() {
    Column() {
      Row({ space: 10 }) {
        Text('转发消息')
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

      if (this.forwardSource !== null) {
        Row({ space: 8 }) {
          Row()
            .width(3)
            .height(20)
            .borderRadius(1.5)
            .backgroundColor($r('app.color.brand_primary'))
          Text(formatChatMessageSummary(this.forwardSource.msgType, this.forwardSource.content))
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 10 })
        .backgroundColor($r('app.color.bg_elevated'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })
      }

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

                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text(conv.name)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (conv.id === this.conversationId) {
                      Text('当前会话')
                        .fontSize(10)
                        .fontColor($r('app.color.brand_text'))
                        .backgroundColor($r('app.color.brand_soft'))
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .borderRadius(999)
                    }
                  }
                  Text(conv.kind === ChatConversationKind.TRANSFER
                    ? '跨设备传输'
                    : (conv.kind === ChatConversationKind.DIRECT ? '私聊' : `${conv.memberCount} 位成员`))
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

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

  private async handleSend(): Promise<void> {
    if (this.inputText.trim().length === 0) {
      return;
    }
    const content = this.inputText;
    const reply = this.replyTarget;
    const replyPreview: ChatReplyPreview | null = reply !== null ? toChatReplyPreview(reply) : null;
    this.updateInputText('');
    this.replyTarget = null;
    try {
      await this.store.enqueueChatMessage(
        this.conversationId,
        content,
        reply !== null ? reply.id : null,
        replyPreview
      );
      setTimeout(() => {
        this.jumpToBottom();
      }, 40);
    } catch (error) {
      this.updateInputText(content);
      this.replyTarget = reply;
      this.store.showToast(`发送失败：${(error as Error).message}`);
    }
  }

  @Builder
  private buildMessageContent(msg: ChatMessage, isMine: boolean) {
    Column({ space: 6 }) {
      if (msg.replyTo !== null) {
        Row({ space: 6 }) {
          Row()
            .width(2.5)
            .height(14)
            .borderRadius(1.5)
            .flexShrink(0)
            .backgroundColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.brand_primary'))
          Text(`回复 ${msg.replyTo.senderName}：${msg.replyTo.recalled ? '消息已撤回' : msg.replyTo.content}`)
            .fontSize(12)
            .lineHeight(16)
            .fontColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ minWidth: 0 })
            .flexShrink(1)
        }
        .alignItems(VerticalAlign.Center)
        .padding({ left: 8, right: 8, top: 5, bottom: 5 })
        .backgroundColor(isMine ? $r('app.color.chat_reply_on_brand_bg') : $r('app.color.bg_muted'))
        .borderRadius(8)
        .onClick(() => {
          if (msg.replyTo !== null) {
            this.locateMessage(msg.replyTo.id);
          }
        })
      }

      if (msg.recalledAt !== null) {
        Text('消息已撤回')
          .fontSize(13)
          .fontStyle(FontStyle.Italic)
          .fontColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.text_faint'))
      } else if (msg.msgType === ChatMessageType.TEXT) {
        Text() {
          ForEach(parseMessageSegments(msg.content), (seg: MessageSegment) => {
            if (seg.isLink) {
              Span(seg.text)
                .fontColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.brand_text'))
                .decoration({ type: TextDecorationType.Underline })
                .onClick(() => {
                  this.openSafeExternalLink(seg.url);
                })
            } else {
              Span(seg.text)
                .fontColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
            }
          }, (seg: MessageSegment, i: number) => `${i}:${seg.isLink ? seg.url : seg.text.length}`)
        }
        .fontSize(15)
        .lineHeight(22)
      } else if (msg.msgType === ChatMessageType.IMAGE && msg.attachment !== undefined && msg.attachment !== null) {
        ChatImageBubble({
          conversationId: msg.conversationId,
          messageId: msg.id,
          attachment: msg.attachment,
          isMine: isMine,
          onPreview: (messageId: number) => {
            this.openImagePreview(messageId);
          }
        })
      } else if (msg.msgType === ChatMessageType.FILE && msg.attachment !== undefined && msg.attachment !== null) {
        ChatFileBubble({
          conversationId: msg.conversationId,
          messageId: msg.id,
          attachment: msg.attachment,
          isMine: isMine,
          onSaveFile: (convId: string, msgId: number, attachment: ChatAttachment) => {
            this.saveAttachmentFile(convId, msgId, attachment).catch(() => {});
          }
        })
      } else if (msg.msgType === ChatMessageType.CALL) {
        Row({ space: 6 }) {
          Image($r('app.media.ic_chat_call'))
            .width(16)
            .height(16)
            .fillColor(this.callTextColor(msg, isMine))
          Text(callResultText(msg.call, isMine, msg.content))
            .fontSize(15)
            .lineHeight(22)
            .fontColor(this.callTextColor(msg, isMine))
        }
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.startCall();
        })
      } else if (isAttachmentMessageType(msg.msgType)) {
        Text(msg.msgType === ChatMessageType.IMAGE ? '图片已被清理' : `文件已被清理（${msg.content}）`)
          .fontSize(13)
          .fontStyle(FontStyle.Italic)
          .fontColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
      } else {
        Text('当前版本暂不支持这类消息，请升级应用')
          .fontSize(13)
          .fontStyle(FontStyle.Italic)
          .fontColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
      }
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor(isMine ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
    .borderRadius(16)
    .clip(true)
    .border({
      width: isMine ? 0 : 1,
      color: $r('app.color.border_subtle')
    })
    .constraintSize({ maxWidth: '78%' })
    .gesture(
      LongPressGesture()
        .onAction(() => {
          if (this.canLongPressMessage(msg)) {
            this.actionMessage = msg;
          }
        })
    )
  }

  @Builder
  private buildAttachPanel() {
    Row({ space: 12 }) {
      Column({ space: 6 }) {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(48)
            .height(48)
            .borderRadius(14)
            .backgroundColor($r('app.color.brand_soft'))
          Text('图')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.brand_text'))
        }
        Text('相册图片')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
        Text(`单张 ≤ ${formatFileSize(this.store.chatFileLimits.imageMaxBytes)}`)
          .fontSize(11)
          .fontColor($r('app.color.text_faint'))
      }
      .layoutWeight(1)
      .padding({ top: 14, bottom: 14 })
      .backgroundColor($r('app.color.bg_surface'))
      .borderRadius(14)
      .border({ width: 1, color: $r('app.color.border_subtle') })
      .alignItems(HorizontalAlign.Center)
      .onClick(() => {
        this.pickAndSendImages().catch(() => {});
      })

      Column({ space: 6 }) {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width(48)
            .height(48)
            .borderRadius(14)
            .backgroundColor($r('app.color.semantic_success_soft'))
          Text('文')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.semantic_success_text'))
        }
        Text('手机文件')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title'))
        Text(`单个 ≤ ${formatFileSize(this.store.chatFileLimits.fileMaxBytes)}`)
          .fontSize(11)
          .fontColor($r('app.color.text_faint'))
      }
      .layoutWeight(1)
      .padding({ top: 14, bottom: 14 })
      .backgroundColor($r('app.color.bg_surface'))
      .borderRadius(14)
      .border({ width: 1, color: $r('app.color.border_subtle') })
      .alignItems(HorizontalAlign.Center)
      .onClick(() => {
        this.pickAndSendFiles().catch(() => {});
      })

      if (this.store.canUseDrive) {
        Column({ space: 6 }) {
          Stack({ alignContent: Alignment.Center }) {
            Column()
              .width(48)
              .height(48)
              .borderRadius(14)
              .backgroundColor($r('app.color.semantic_violet_soft'))
            Text('盘')
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.semantic_violet_text'))
          }
          Text('微盘文件')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_title'))
          Text('零上传直接发')
            .fontSize(11)
            .fontColor($r('app.color.text_faint'))
        }
        .layoutWeight(1)
        .padding({ top: 14, bottom: 14 })
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(14)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .alignItems(HorizontalAlign.Center)
        .onClick(() => {
          this.activePanel = 'none';
          this.showDrivePicker = true;
        })
      }
    }
    .width('100%')
    .padding({ top: 10, bottom: 4 })
  }

  build() {
    NavDestination() {
      Stack() {
        Column() {
          // 顶部导航栏
          Row({ space: 10 }) {
            Text('‹ 返回')
              .fontSize(15)
              .fontColor($r('app.color.brand_primary'))
              .onClick(() => {
                this.navPathStack.pop();
              })

            Column({ space: 2 }) {
              Text(this.getConversation()?.name ?? '团队聊天')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.store.activeTypingText.length > 0 && !this.isTransferConversation()) {
                Text(this.store.activeTypingText)
                  .fontSize(11)
                  .fontColor($r('app.color.brand_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              } else if (this.getConversation() !== null) {
                Text(this.isTransferConversation()
                  ? '在自己的设备之间传文字和文件'
                  : `${this.getConversation()!.memberCount} 位成员`)
                  .fontSize(11)
                  .fontColor($r('app.color.text_muted'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)
            .onClick(() => {
              this.openConversationInfo();
            })

            if (this.canCall()) {
              Image($r('app.media.ic_chat_call'))
                .width(22)
                .height(22)
                .fillColor($r('app.color.brand_primary'))
                .margin({ right: 2 })
                .onClick(() => {
                  this.startCall();
                })
            }
            if (this.store.canUseDrive) {
              Text('微盘')
                .fontSize(13)
                .fontColor($r('app.color.brand_primary'))
                .onClick(() => {
                  this.activePanel = 'none';
                  this.showSearch = false;
                  this.showDriveBrowser = true;
                })
            }
            if (this.store.canSearchChat) {
              Text('搜索')
                .fontSize(13)
                .fontColor($r('app.color.brand_primary'))
                .onClick(() => {
                  this.showSearch = true;
                })
            }
            Text('⋯')
              .fontSize(20)
              .fontColor($r('app.color.brand_primary'))
              .padding({ left: 4, right: 4 })
              .bindMenu(this.buildHeaderMenu())
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })
          .backgroundColor($r('app.color.bg_base'))
          .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

          // 断线提醒横幅（对齐 v3.2.5：离线时仍可发送，恢复后自动重发）
          if (!this.store.sseConnected) {
            Row({ space: 8 }) {
              Text('云端连接中断，正在重连；消息仍可发送，失败的会在恢复后自动重发')
                .fontSize(12)
                .fontColor($r('app.color.semantic_warning_text'))
                .layoutWeight(1)
              Text('重连')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.brand_primary'))
                .padding({ left: 6, right: 2, top: 2, bottom: 2 })
                .onClick(() => {
                  this.store.reconnectNow();
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.semantic_warning_soft'))
            .border({ width: { bottom: 1 }, color: $r('app.color.semantic_warning_border') })
          }

          this.buildPinBar()

          // 长按消息快捷操作栏（文本：转为待办 / 引用 / 转发 / 收藏 / 置顶 / 复制 / 删除 / 撤回；图片与文件不能转为待办与复制）
          if (this.actionMessage !== null) {
            Row({ space: 8 }) {
              Scroll() {
                Row({ space: 8 }) {
                  if (this.actionMessage.msgType === ChatMessageType.TEXT) {
                    Button('转为待办')
                      .type(ButtonType.Capsule)
                      .height(32)
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_on_brand'))
                      .backgroundColor($r('app.color.brand_primary'))
                      .onClick(() => {
                        const text = this.actionMessage!.content;
                        this.actionMessage = null;
                        this.store.openQuickAdd(text);
                      })
                  }

                  Button('引用')
                    .type(ButtonType.Capsule)
                    .height(32)
                    .fontSize(12)
                    .fontColor($r('app.color.text_primary'))
                    .backgroundColor($r('app.color.bg_muted'))
                    .onClick(() => {
                      this.replyTarget = this.actionMessage;
                      this.actionMessage = null;
                    })

                  if (canForwardChatMessage(this.actionMessage, this.store.canSendChatFiles)) {
                    Button('转发')
                      .type(ButtonType.Capsule)
                      .height(32)
                      .fontSize(12)
                      .fontColor($r('app.color.text_primary'))
                      .backgroundColor($r('app.color.bg_muted'))
                      .onClick(() => {
                        this.forwardSource = this.actionMessage;
                        this.forwardKeyword = '';
                        this.actionMessage = null;
                      })
                  }

                  if (this.store.canFavoriteChat && canPinOrFavoriteChatMessage(this.actionMessage)) {
                    Button('收藏')
                      .type(ButtonType.Capsule)
                      .height(32)
                      .fontSize(12)
                      .fontColor($r('app.color.text_primary'))
                      .backgroundColor($r('app.color.bg_muted'))
                      .onClick(() => {
                        const message = this.actionMessage!;
                        this.actionMessage = null;
                        this.favoriteMessage(message);
                      })
                  }

                  if (this.store.canUseDrive && this.actionMessage.attachment?.available &&
                    isAttachmentMessageType(this.actionMessage.msgType)) {
                    Button('存入微盘')
                      .type(ButtonType.Capsule)
                      .height(32)
                      .fontSize(12)
                      .fontColor($r('app.color.brand_text'))
                      .backgroundColor($r('app.color.brand_soft'))
                      .onClick(() => {
                        this.driveSaveMessage = this.actionMessage;
                        this.actionMessage = null;
                        this.showDriveSave = true;
                      })
                  }

                  if (this.store.canPinChatMessage && canPinOrFavoriteChatMessage(this.actionMessage)) {
                    if (this.findPin(this.actionMessage.id) === null) {
                      Button('置顶')
                        .type(ButtonType.Capsule)
                        .height(32)
                        .fontSize(12)
                        .fontColor($r('app.color.text_primary'))
                        .backgroundColor($r('app.color.bg_muted'))
                        .onClick(() => {
                          const id = this.actionMessage!.id;
                          this.actionMessage = null;
                          this.setMessagePinned(id, true);
                        })
                    } else if (this.findPin(this.actionMessage.id)?.canUnpin === true) {
                      Button('取消置顶')
                        .type(ButtonType.Capsule)
                        .height(32)
                        .fontSize(12)
                        .fontColor($r('app.color.text_primary'))
                        .backgroundColor($r('app.color.bg_muted'))
                        .onClick(() => {
                          const id = this.actionMessage!.id;
                          this.actionMessage = null;
                          this.setMessagePinned(id, false);
                        })
                    }
                  }

                  if (this.actionMessage.msgType === ChatMessageType.TEXT) {
                    Button('复制')
                      .type(ButtonType.Capsule)
                      .height(32)
                      .fontSize(12)
                      .fontColor($r('app.color.text_primary'))
                      .backgroundColor($r('app.color.bg_muted'))
                      .onClick(() => {
                        this.copyMessage(this.actionMessage!.content);
                        this.actionMessage = null;
                      })
                  }

                  if (this.store.canHideChat) {
                    Button('删除')
                      .type(ButtonType.Capsule)
                      .height(32)
                      .fontSize(12)
                      .fontColor($r('app.color.semantic_danger_text'))
                      .backgroundColor($r('app.color.semantic_danger_soft'))
                      .onClick(() => {
                        const target = this.actionMessage!;
                        this.actionMessage = null;
                        this.openDeleteConfirm(target);
                      })
                  }

                  if (this.canRecall(this.actionMessage)) {
                    Button('撤回')
                      .type(ButtonType.Capsule)
                      .height(32)
                      .fontSize(12)
                      .fontColor($r('app.color.semantic_danger_text'))
                      .backgroundColor($r('app.color.semantic_danger_soft'))
                      .onClick(() => {
                        const id = this.actionMessage!.id;
                        this.actionMessage = null;
                        this.store.recallChatMessage(this.conversationId, id).catch(() => {
                          this.store.showToast('撤回失败或已超过 120 秒');
                        });
                      })
                  }
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .align(Alignment.Start)
              .scrollBar(BarState.Off)
              .layoutWeight(1)

              Text('×')
                .fontSize(18)
                .fontColor($r('app.color.text_muted'))
                .padding({ left: 6, right: 4 })
                .onClick(() => {
                  this.actionMessage = null;
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.bg_elevated'))
            .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })
          }

          // 消息列表（叠加右下角回到底部悬浮胶囊）
          Stack({ alignContent: Alignment.BottomEnd }) {
            List({ space: 12, scroller: this.scroller }) {
              ListItem() {
                if (this.store.activeHasOlder) {
                  Text('加载更早消息')
                    .fontSize(12)
                    .fontColor($r('app.color.brand_primary'))
                    .width('100%')
                    .textAlign(TextAlign.Center)
                    .onClick(() => {
                      this.store.loadOlderChat(this.conversationId).catch(() => {});
                    })
                } else if (this.store.canSearchChat) {
                  Text('搜索更早的消息')
                    .fontSize(12)
                    .fontColor($r('app.color.brand_primary'))
                    .width('100%')
                    .textAlign(TextAlign.Center)
                    .onClick(() => {
                      this.showSearch = true;
                    })
                } else {
                  Blank().height(1)
                }
              }
              if (this.isTransferConversation() && this.store.activeMessages.length === 0 &&
                this.store.activePendingMessages.length === 0) {
                ListItem() {
                  Text('把文字、图片或文件发到这里，登录同一账号的其他设备都能收到')
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor($r('app.color.text_faint'))
                    .textAlign(TextAlign.Center)
                    .width('100%')
                    .padding({ left: 24, right: 24, top: 48, bottom: 24 })
                }
              }
              ForEach(this.store.activeMessages, (msg: ChatMessage) => {
                ListItem() {
                  if (msg.msgType === ChatMessageType.SYSTEM) {
                    Row() {
                      Text(msg.content)
                        .fontSize(11)
                        .fontColor($r('app.color.text_muted'))
                        .backgroundColor($r('app.color.bg_muted'))
                        .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                        .borderRadius(999)
                    }
                    .width('100%')
                    .justifyContent(FlexAlign.Center)
                  } else if (msg.senderId === this.store.userId) {
                    Column({ space: 4 }) {
                      this.buildMessageContent(msg, true);
                      Row({ space: 6 }) {
                        Text(formatChatTimestamp(msg.createdAt))
                          .fontSize(11)
                          .fontColor($r('app.color.text_faint'))
                        if (msg.recalledAt === null && isAttachmentMessageType(msg.msgType)) {
                          Text('已发送')
                            .fontSize(11)
                            .fontColor($r('app.color.semantic_success_text'))
                        }
                      }
                      .alignItems(VerticalAlign.Center)
                    }
                    .width('100%')
                    .alignItems(HorizontalAlign.End)
                  } else {
                    Row({ space: 8 }) {
                      Row() {
                        ChatAvatar({
                          avatarHash: this.store.getUserAvatarHash(msg.senderId),
                          label: msg.senderName,
                          avatarSize: 34,
                          tone: 'brand'
                        })
                      }
                      .margin({ top: 2 })

                      Column({ space: 4 }) {
                        Text(msg.senderName)
                          .fontSize(12)
                          .fontColor($r('app.color.text_muted'))
                        this.buildMessageContent(msg, false);
                        Text(formatChatTimestamp(msg.createdAt))
                          .fontSize(11)
                          .fontColor($r('app.color.text_faint'))
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Top)
                  }
                }
              }, (msg: ChatMessage) => `${msg.id}:${msg.recalledAt ?? ''}:${msg.replyTo?.recalled ? '1' : '0'}:${msg.attachment?.available ? '1' : '0'}:${msg.attachment?.thumbnailSha256 ?? ''}`)
              if (!this.store.activeHasNewer) {
                ForEach(this.store.activePendingMessages, (pending: PendingChatMessage) => {
                  ListItem() {
                    PendingChatMessageBubble({
                      clientMsgId: pending.clientMsgId,
                      onRetry: (conversationId: string, clientMsgId: string) => {
                        this.store.retryPendingChatMessage(conversationId, clientMsgId).catch(() => {});
                      },
                      onCancel: (conversationId: string, clientMsgId: string) => {
                        this.store.removePendingChatMessage(conversationId, clientMsgId);
                      }
                    })
                  }
                }, (pending: PendingChatMessage) => pending.clientMsgId)
              }
            }
            .width('100%')
            .height('100%')
            .padding({ left: 14, right: 14, top: 12, bottom: 12 })
            .scrollBar(BarState.Off)
            .onClick(() => {
              if (this.activePanel !== 'none') {
                this.activePanel = 'none';
              }
            })
            .onScrollIndex((_start: number, end: number) => {
              if (!this.initialScrolled) {
                return;
              }
              const total = 1 + this.store.activeMessages.length +
                (this.store.activeHasNewer ? 0 : this.store.activePendingMessages.length);
              const nearBottom = total <= 2 || end >= total - 2;
              this.atBottom = nearBottom;
              if (nearBottom) {
                this.unseenNewCount = 0;
              }
            })
            .onReachStart(() => {
              if (!this.initialScrolled) {
                return;
              }
              this.store.loadOlderChat(this.conversationId).catch(() => {});
            })

            ChatSnowOverlay({ request: this.snowRequest, effectsEnabled: this.store.chatEffectsEnabled })

            if (!this.atBottom && !this.store.activeHasNewer) {
              Text(this.unseenNewCount > 0 ? `↓ ${this.unseenNewCount} 条新消息` : '↓ 回到底部')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.unseenNewCount > 0 ? $r('app.color.text_on_brand') : $r('app.color.brand_primary'))
                .backgroundColor(this.unseenNewCount > 0 ? $r('app.color.brand_primary') : $r('app.color.bg_elevated'))
                .padding({ left: 13, right: 13, top: 7, bottom: 7 })
                .borderRadius(999)
                .border({
                  width: this.unseenNewCount > 0 ? 0 : 1,
                  color: $r('app.color.border_subtle')
                })
                .shadow({ radius: 10, color: $r('app.color.shadow_float'), offsetY: 3 })
                .margin({ right: 14, bottom: 12 })
                .onClick(() => {
                  this.jumpToBottom();
                })
            }
          }
          .layoutWeight(1)
          .width('100%')

          if (this.store.activeHasNewer) {
            Text('回到最新消息 ↓')
              .fontSize(13)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .padding({ left: 14, right: 14, top: 7, bottom: 7 })
              .borderRadius(999)
              .margin({ top: 6, bottom: 6 })
              .onClick(() => {
                this.store.backToLatestChat(this.conversationId).then(() => {
                  this.scroller.scrollEdge(Edge.Bottom);
                }).catch(() => {});
              })
          }

          // 上传与准备进度条（固定在输入区上方，列表滚动时也能看到大文件上传进度）
          ChatUploadStatusBar({ conversationId: this.conversationId })

          // 底部输入区
          Column({ space: 8 }) {
            if (this.replyTarget !== null) {
              Row({ space: 8 }) {
                Row()
                  .width(3)
                  .height(18)
                  .backgroundColor($r('app.color.brand_primary'))
                Text(`正在回复 ${this.replyTarget.senderName}：${formatChatMessageSummary(this.replyTarget.msgType, this.replyTarget.content)}`)
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text('×')
                  .fontSize(16)
                  .fontColor($r('app.color.text_muted'))
                  .padding({ left: 6, right: 4 })
                  .onClick(() => {
                    this.replyTarget = null;
                  })
              }
              .width('100%')
              .padding({ left: 4, right: 4 })
            }

            Row({ space: 8 }) {
              TextInput({
                placeholder: '输入消息…（长按消息可操作）',
                text: this.inputText,
                controller: this.inputController
              })
                .layoutWeight(1)
                .height(40)
                .fontSize(14)
                .fontColor($r('app.color.text_primary'))
                .placeholderColor($r('app.color.text_faint'))
                .backgroundColor($r('app.color.bg_input'))
                .borderRadius(999)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .padding({ left: 14, right: 14 })
                .onEditChange((isEditing: boolean) => {
                  if (isEditing && this.activePanel !== 'none') {
                    this.activePanel = 'none';
                  }
                })
                .onChange((val: string) => {
                  const changed = val !== this.inputText;
                  this.updateInputText(val);
                  if (changed && val.trim().length > 0) {
                    this.store.notifyChatTyping(this.conversationId);
                  }
                })

              Button('😀')
                .type(ButtonType.Circle)
                .width(38)
                .height(38)
                .fontSize(18)
                .backgroundColor(this.activePanel === 'emoji'
                  ? $r('app.color.brand_soft')
                  : $r('app.color.bg_muted'))
                .onClick(() => {
                  this.togglePanel('emoji');
                })

              if (this.inputText.trim().length > 0 || !this.store.canSendChatFiles) {
                Button('发送')
                  .type(ButtonType.Capsule)
                  .height(38)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.brand_primary'))
                  .enabled(this.inputText.trim().length > 0)
                  .onClick(() => {
                    this.handleSend().catch(() => {});
                  })
              } else {
                Button('+')
                  .type(ButtonType.Circle)
                  .width(38)
                  .height(38)
                  .fontSize(20)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.activePanel === 'attach'
                    ? $r('app.color.text_on_brand')
                    : $r('app.color.brand_primary'))
                  .backgroundColor(this.activePanel === 'attach'
                    ? $r('app.color.brand_primary')
                    : $r('app.color.brand_soft'))
                  .onClick(() => {
                    this.togglePanel('attach');
                  })
              }
            }
            .width('100%')

            if (this.activePanel === 'emoji') {
              ChatEmojiPicker({
                recentEmojis: this.store.recentEmojis,
                onSelect: (emoji: string) => {
                  this.insertEmoji(emoji);
                },
                onBackspace: () => {
                  this.backspaceInput();
                }
              })
            } else if (this.activePanel === 'attach' && this.store.canSendChatFiles) {
              this.buildAttachPanel()
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: this.inputBottomPadding() })
          .backgroundColor($r('app.color.bg_base'))
          .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.bg_canvas'))

        if (this.forwardSource !== null) {
          this.buildForwardPanel();
        }

        if (this.imagePreview !== null) {
          ChatImagePreviewModal({
            preview: this.imagePreview,
            onClose: () => {
              this.imagePreview = null;
            }
          })
        }

        if (this.showDriveBrowser) {
          Column() {
            DriveBrowserView({
              spaceKey: this.conversationId,
              mode: 'conversation',
              headerTitle: `${this.getConversation()?.name ?? '当前会话'} · 微盘`,
              onClose: () => {
                this.showDriveBrowser = false;
              },
              onLocateMessage: (source: DriveSource) => {
                this.handleDriveLocateMessage(source);
              }
            })
              .layoutWeight(1)
          }
          .width('100%')
          .height('100%')
          .padding({ top: this.store.topAvoidVp })
          .backgroundColor($r('app.color.bg_base'))
        }

        if (this.showDrivePicker) {
          Column() {
            Blank()
              .layoutWeight(1)
              .onClick(() => {
                this.showDrivePicker = false;
              })
            Column() {
              DrivePickerSheet({
                initialSpaceKey: this.conversationId,
                onClose: () => {
                  this.showDrivePicker = false;
                },
                onConfirm: (nodes: DriveNode[]) => {
                  this.sendSelectedDriveNodes(nodes).catch(() => {});
                }
              })
            }
            .width('100%')
            .height('82%')
            .borderRadius({ topLeft: 20, topRight: 20 })
            .clip(true)
            .backgroundColor($r('app.color.bg_canvas'))
          }
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.overlay_scrim'))
        }

        if (this.showDriveSave && this.driveSaveMessage !== null) {
          Column() {
            Blank()
              .layoutWeight(1)
              .onClick(() => {
                this.showDriveSave = false;
                this.driveSaveMessage = null;
              })
            Column() {
              DriveTargetSheet({
                mode: 'import',
                title: '存入微盘',
                subtitle: this.driveSaveMessage.attachment?.name ?? this.driveSaveMessage.content,
                currentConversationId: this.conversationId,
                importSources: this.getDriveSaveSources(this.driveSaveMessage),
                onClose: () => {
                  this.showDriveSave = false;
                  this.driveSaveMessage = null;
                },
                onDone: (message: string) => {
                  this.store.showToast(message);
                }
              })
            }
            .width('100%')
            .height('78%')
            .borderRadius({ topLeft: 20, topRight: 20 })
            .clip(true)
            .backgroundColor($r('app.color.bg_canvas'))
          }
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.overlay_scrim'))
        }

        if (this.showDriveShareOpen && this.shareOpenCode.length > 0) {
          Column() {
            Blank()
              .layoutWeight(1)
              .onClick(() => {
                this.showDriveShareOpen = false;
              })
            Column() {
              DriveShareOpenSheet({
                initialCode: this.shareOpenCode,
                initialPassword: this.shareOpenPassword,
                fallbackUrl: this.shareOpenFallbackUrl,
                onClose: () => {
                  this.showDriveShareOpen = false;
                },
                onFallbackBrowser: (url: string) => {
                  this.openInSystemBrowser(url);
                }
              })
            }
            .width('100%')
            .height('82%')
            .borderRadius({ topLeft: 20, topRight: 20 })
            .clip(true)
            .backgroundColor($r('app.color.bg_canvas'))
          }
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.overlay_scrim'))
        }

        if (this.groupAvatarCropOpen && this.groupAvatarCropUri.length > 0) {
          AvatarCropSheet({
            title: '设置群头像',
            imageUri: this.groupAvatarCropUri,
            onConfirm: async (uri: string, frame: number, crop: AvatarCropState): Promise<void> => {
              await this.store.uploadGroupAvatar(this.conversationId, uri, frame, crop);
              this.groupAvatarCropOpen = false;
              this.groupAvatarCropUri = '';
              this.store.showToast('群头像已更新');
            },
            onCancel: () => {
              this.groupAvatarCropOpen = false;
              this.groupAvatarCropUri = '';
            }
          })
        }

        if (this.deleteTarget !== null) {
          this.buildDeleteConfirmOverlay();
        }
      }
      .width('100%')
      .height('100%')
    }
    .hideTitleBar(true)
    .onBackPressed((): boolean => {
      if (this.deleteTarget !== null) {
        if (!this.deletingMessage) {
          this.deleteTarget = null;
          this.deleteForEveryone = false;
        }
        return true;
      }
      if (this.showDriveShareOpen) {
        this.showDriveShareOpen = false;
        return true;
      }
      if (this.showDriveSave) {
        this.showDriveSave = false;
        this.driveSaveMessage = null;
        return true;
      }
      if (this.showDrivePicker) {
        this.showDrivePicker = false;
        return true;
      }
      if (this.showDriveBrowser) {
        this.showDriveBrowser = false;
        return true;
      }
      if (this.groupAvatarCropOpen) {
        this.groupAvatarCropOpen = false;
        this.groupAvatarCropUri = '';
        return true;
      }
      if (this.imagePreview !== null) {
        this.imagePreview = null;
        return true;
      }
      if (this.forwardSource !== null) {
        this.forwardSource = null;
        this.forwardKeyword = '';
        return true;
      }
      if (this.showSearch) {
        this.showSearch = false;
        return true;
      }
      if (this.showConversationInfo) {
        this.showConversationInfo = false;
        return true;
      }
      if (this.activePanel !== 'none') {
        this.activePanel = 'none';
        return true;
      }
      if (this.actionMessage !== null) {
        this.actionMessage = null;
        return true;
      }
      if (this.pinsExpanded) {
        this.pinsExpanded = false;
        return true;
      }
      return false;
    })
    .onShown(() => {
      this.store.onActiveConversationShown(this.conversationId, this.conversationToken);
    })
    .onHidden(() => {
      this.store.stopChatPolling();
    })
    .bindContentCover(this.showSearch, this.buildSearchPanel(), { modalTransition: ModalTransition.NONE })
    .bindSheet(this.showConversationInfo!!, this.buildConversationInfoSheet(), {
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      dragBar: true,
      backgroundColor: $r('app.color.bg_surface')
    })
  }
}
