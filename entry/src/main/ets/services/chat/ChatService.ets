import { rcp } from '@kit.RemoteCommunicationKit';
import { chatThumbnailHash, isSha256Hex, normalizeFileName } from '../../common/chatFiles';
import {
  AVATAR_MAX_BYTES, CHAT_FAVORITE_PAGE, MAX_CALL_SIGNAL_BYTES, MAX_CLIENT_MSG_ID_CHARS
} from '../../common/constants';
import { normalizeChatSearch, normalizeGroupName, normalizeMessageContent } from '../../common/normalize';
import { generateUuidV4, parseUtcIso } from '../../common/time';
import {
  AddChatFavoriteRequest, AvatarState, ChatAttachment, ChatCall, ChatCallRecord, ChatCallSession,
  ChatCallSignalRequest, ChatContact, ChatConversationDetail, ChatIceServer,
  ChatConversationSummary, ChatEventPayload, ChatFavorite, ChatFavoritePage, ChatFavoriteQuery,
  ChatFileLookupRequest, ChatMember, ChatMessage, ChatPinnedMessage,
  ChatMessagePage, ChatReplyPreview, ChatSearchPage, ClearChatResponse, CreateGroupChatRequest,
  HideChatMessagesRequest, HideChatMessagesResponse, MarkChatReadRequest, MarkChatReadResponse, OpenDirectChatRequest,
  ChatUploadedFile, SendChatMessageRequest, TransferProgressCallback, UpdateChatConversationRequest
} from '../../models/chatModels';
import { ChatMessageType, isAttachmentMessageType } from '../../models/kinds';
import { ApiClient, ApiError, ApiRequestOptions, BinaryHttpHeaders, BinaryHttpResponse, DownloadCancelSignal } from '../http/ApiClient';

const CONVERSATIONS = '/chat/conversations';
const FILES = '/chat/files';
const TYPING_REQUEST: ApiRequestOptions = { retryUnauthorized: false };
const DEFAULT_SEARCH_LIMIT = 20;
const CHAT_MAX_RETRIES = 2;
const CHAT_RETRY_DELAY_MS = 250;
const MAX_FAVORITE_PAGE = 100;

export interface ChatMessageQuery {
  beforeId?: number;
  afterId?: number;
  aroundId?: number;
  limit?: number;
}

export class ChatService {
  private activeConversation = '';
  private lastMessageId: number | null = null;
  private conversationVersion = 0;
  private readonly streamedMessageIds = new Set<number>();

  private readonly api: ApiClient;
  private readonly retryDelayMs: number;

  constructor(api: ApiClient, retryDelayMs: number = CHAT_RETRY_DELAY_MS) {
    this.api = api;
    this.retryDelayMs = retryDelayMs;
  }

  async listContacts(): Promise<ChatContact[]> {
    const contacts = await this.withNetworkRetry<ChatContact[]>(() => this.api.getJson<ChatContact[]>('/chat/contacts'));
    if (!Array.isArray(contacts) || contacts.some((contact: ChatContact) => !this.validContact(contact))) {
      throw this.invalidResponse();
    }
    return contacts;
  }

  async getMyAvatar(): Promise<AvatarState> {
    return this.validateAvatarState(await this.api.getJson<AvatarState>('/chat/avatar'));
  }

  async setMyAvatar(data: ArrayBuffer, mime: string): Promise<AvatarState> {
    this.requireAvatarSize(data);
    return this.validateAvatarState(await this.api.putBinaryJson<AvatarState>('/chat/avatar', data, mime));
  }

  async removeMyAvatar(): Promise<AvatarState> {
    return this.validateAvatarState(await this.api.deleteJson<AvatarState>('/chat/avatar'));
  }

  async setGroupAvatar(conversationId: string, data: ArrayBuffer, mime: string): Promise<ChatConversationSummary> {
    this.requireAvatarSize(data);
    const path = this.path(conversationId) + '/avatar';
    return this.validateConversation(await this.api.putBinaryJson<ChatConversationSummary>(path, data, mime));
  }

  async removeGroupAvatar(conversationId: string): Promise<ChatConversationSummary> {
    const path = this.path(conversationId) + '/avatar';
    return this.validateConversation(await this.api.deleteJson<ChatConversationSummary>(path));
  }

  async downloadAvatar(sha256: string): Promise<BinaryHttpResponse> {
    if (!isSha256Hex(sha256)) {
      throw new ApiError(0, 'invalid_avatar', '头像标识无效');
    }
    return this.api.getBinary('/chat/avatars/' + sha256, { maxResponseBytes: AVATAR_MAX_BYTES });
  }

  async listConversations(): Promise<ChatConversationSummary[]> {
    const conversations = await this.withNetworkRetry<ChatConversationSummary[]>(() =>
      this.api.getJson<ChatConversationSummary[]>(CONVERSATIONS));
    if (!Array.isArray(conversations)) {
      throw this.invalidResponse();
    }
    for (const conversation of conversations) {
      this.validateConversation(conversation);
    }
    return conversations;
  }

  async openDirect(peerUserId: string): Promise<ChatConversationSummary> {
    const request: OpenDirectChatRequest = { peerUserId: peerUserId };
    const result = await this.withNetworkRetry<ChatConversationSummary>(() =>
      this.api.postJson<ChatConversationSummary>(CONVERSATIONS + '/direct', request));
    return this.validateConversation(result);
  }

  async createGroup(name: string, memberIds: string[] = []): Promise<ChatConversationSummary> {
    const request: CreateGroupChatRequest = { name: this.groupName(name), memberIds: memberIds };
    return this.validateConversation(await this.api.postJson<ChatConversationSummary>(CONVERSATIONS + '/group',
      request));
  }

  async getConversation(conversationId: string): Promise<ChatConversationDetail> {
    const detail = await this.withNetworkRetry<ChatConversationDetail>(() =>
      this.api.getJson<ChatConversationDetail>(this.path(conversationId)));
    if (!detail || !Array.isArray(detail.members) ||
      detail.members.some((member: ChatMember) => !this.validMember(member))) {
      throw this.invalidResponse();
    }
    this.validateConversation(detail.conversation);
    return detail;
  }

  async updateConversation(conversationId: string,
    update: UpdateChatConversationRequest): Promise<ChatConversationSummary> {
    const request: UpdateChatConversationRequest = {
      name: typeof update.name === 'string' ? this.groupName(update.name) : update.name,
      muted: update.muted
    };
    if (typeof update.pinned === 'boolean') {
      request.pinned = update.pinned;
    }
    const result = await this.withNetworkRetry<ChatConversationSummary>(() =>
      this.api.patchJson<ChatConversationSummary>(this.path(conversationId), request));
    return this.validateConversation(result);
  }

  async listMessages(conversationId: string, query: ChatMessageQuery = {}): Promise<ChatMessagePage> {
    const version = this.conversationVersion;
    const page = await this.fetchMessages(conversationId, query);
    if (version === this.conversationVersion && conversationId === this.activeConversation &&
      query.beforeId === undefined && query.afterId === undefined && query.aroundId === undefined) {
      const newest = page.messages[page.messages.length - 1]?.id ?? 0;
      this.advanceMessageCursor(newest);
    }
    return page;
  }

  async hideMessages(conversationId: string, messageIds: number[],
    forEveryone: boolean = false): Promise<HideChatMessagesResponse> {
    const ids = Array.from(new Set<number>(messageIds.filter((id: number): boolean => this.validId(id))));
    if (ids.length === 0 || ids.length > 100) {
      throw new ApiError(0, 'invalid_message_ids', '请选择 1 至 100 条要隐藏的消息');
    }
    const payload: HideChatMessagesRequest = forEveryone ? { messageIds: ids, forEveryone: true } : { messageIds: ids };
    const result = await this.withNetworkRetry<HideChatMessagesResponse>(() =>
      this.api.postJson<HideChatMessagesResponse>(this.path(conversationId) + '/messages/hide', payload));
    if (!result || result.conversationId !== conversationId || !this.validIds(result.messageIds) ||
      result.messageIds.some((id: number): boolean => !ids.includes(id))) {
      throw this.invalidResponse();
    }
    return result;
  }

  async clearConversation(conversationId: string): Promise<ClearChatResponse> {
    const result = await this.withNetworkRetry<ClearChatResponse>(() =>
      this.api.postJson<ClearChatResponse>(this.path(conversationId) + '/clear'));
    if (!result || result.conversationId !== conversationId || !this.validId(result.clearedBeforeId, true)) {
      throw this.invalidResponse();
    }
    return result;
  }

  async searchMessages(conversationId: string, keyword: string, beforeId?: number,
    limit: number = DEFAULT_SEARCH_LIMIT): Promise<ChatSearchPage> {
    const query = normalizeChatSearch(keyword);
    if (query === null) {
      throw new ApiError(0, 'invalid_search', '搜索内容须包含 1 至 5 个关键词，合计最多 100 字');
    }
    const pageSize = Number.isFinite(limit) ? Math.max(1, Math.min(50, Math.trunc(limit))) : DEFAULT_SEARCH_LIMIT;
    const before = beforeId === undefined ? '' : '&beforeId=' + beforeId.toString();
    const page = await this.withNetworkRetry<ChatSearchPage>(() =>
      this.api.getJson<ChatSearchPage>(this.path(conversationId) + '/messages/search?q=' +
        encodeURIComponent(query) + before + '&limit=' + pageSize.toString()));
    this.validatePage(page, conversationId);
    return page;
  }

  async sendMessage(conversationId: string, input: SendChatMessageRequest): Promise<ChatMessage> {
    const msgType = input.msgType ?? ChatMessageType.TEXT;
    const attachment = isAttachmentMessageType(msgType);
    const fileId = input.fileId?.trim() ?? '';
    if (attachment && fileId.length === 0) {
      throw new ApiError(0, 'missing_file', '缺少文件');
    }
    if (!attachment && msgType !== ChatMessageType.TEXT) {
      throw new ApiError(0, 'invalid_message_type', '不支持的消息类型');
    }
    const content = attachment ? normalizeFileName(input.content) : normalizeMessageContent(input.content);
    if (content === null) {
      throw new ApiError(0, 'invalid_message', '消息须包含 1 至 4000 个字符');
    }
    const clientMsgId = input.clientMsgId ?? generateUuidV4();
    if (clientMsgId.trim() !== clientMsgId || clientMsgId.length === 0 ||
      clientMsgId.length > MAX_CLIENT_MSG_ID_CHARS) {
      throw new ApiError(0, 'invalid_client_message_id', '客户端消息标识无效');
    }
    const request: SendChatMessageRequest = {
      content: content, clientMsgId: clientMsgId, replyToId: input.replyToId
    };
    if (attachment) {
      request.msgType = msgType;
      request.fileId = fileId;
    }
    const message = await this.withNetworkRetry<ChatMessage>(() =>
      this.api.postJson<ChatMessage>(this.path(conversationId) + '/messages', request));
    return this.validateMessage(message, conversationId);
  }

  async lookupFile(input: ChatFileLookupRequest): Promise<ChatUploadedFile | null> {
    const request: ChatFileLookupRequest = {
      name: normalizeFileName(input.name), size: input.size, sha256: input.sha256
    };
    try {
      return this.validateUploadedFile(await this.api.postJson<ChatUploadedFile>(FILES + '/lookup', request));
    } catch (error) {
      if (error instanceof ApiError && error.statusCode === 404) {
        return null;
      }
      throw error as Error;
    }
  }

  async uploadFile(filePath: string, fileName: string, sha256: string, size: number = 0,
    onProgress?: TransferProgressCallback): Promise<ChatUploadedFile> {
    const file: rcp.FormFieldFileValue = {
      contentOrPath: filePath, remoteFileName: normalizeFileName(fileName), contentType: 'application/octet-stream'
    };
    const fields: rcp.MultipartFormFields = { 'sha256': sha256, 'file': file };
    const options: ApiRequestOptions | undefined = onProgress === undefined ? undefined : { onUploadProgress: onProgress };
    return this.validateUploadedFile(await this.api.postFileMultipartJson<ChatUploadedFile>(FILES, fields, options));
  }

  async downloadMessageFile(conversationId: string, messageId: number, thumbnail: boolean = false): Promise<BinaryHttpResponse> {
    const path = this.messageFilePath(conversationId, messageId);
    return this.api.getBinary(thumbnail ? path + '?thumbnail=true' : path);
  }

  async downloadMessageFileToPath(conversationId: string, messageId: number,
    localPath: string, onProgress?: TransferProgressCallback,
    cancelSignal?: DownloadCancelSignal): Promise<BinaryHttpHeaders> {
    const options: ApiRequestOptions | undefined = onProgress === undefined && cancelSignal === undefined ? undefined :
      { onDownloadProgress: onProgress, cancelSignal: cancelSignal };
    return this.api.getBinaryToFile(this.messageFilePath(conversationId, messageId), localPath, options);
  }

  reportTyping(conversationId: string): Promise<void> {
    return this.api.postJson<void>(this.path(conversationId) + '/typing', undefined, TYPING_REQUEST);
  }

  async recallMessage(conversationId: string, messageId: number): Promise<ChatMessage> {
    const message = await this.withNetworkRetry<ChatMessage>(() =>
      this.api.postJson<ChatMessage>(this.path(conversationId) + `/messages/${messageId}/recall`));
    return this.validateMessage(message, conversationId);
  }

  async listPins(conversationId: string): Promise<ChatPinnedMessage[]> {
    const pins = await this.withNetworkRetry<ChatPinnedMessage[]>(() =>
      this.api.getJson<ChatPinnedMessage[]>(this.path(conversationId) + '/pins'));
    if (!Array.isArray(pins) || pins.some((pin: ChatPinnedMessage): boolean => !pin ||
      !this.validMessage(pin.message) || pin.message.conversationId !== conversationId ||
      (pin.pinnedBy !== undefined && !this.nullableText(pin.pinnedBy)) || typeof pin.pinnedByName !== 'string' ||
      typeof pin.pinnedAt !== 'string' || parseUtcIso(pin.pinnedAt) === null || typeof pin.canUnpin !== 'boolean')) {
      throw this.invalidResponse();
    }
    return pins;
  }

  async setPin(conversationId: string, messageId: number, pinned: boolean): Promise<void> {
    if (!this.validId(messageId)) {
      throw new ApiError(0, 'invalid_message_id', '消息标识无效');
    }
    const path = this.path(conversationId) + `/messages/${messageId}/pin`;
    const empty: Record<string, string> = {};
    await this.withNetworkRetry<void>(() => pinned ? this.api.putJson<void>(path, empty) :
      this.api.deleteJson<void>(path));
  }

  async listFavorites(query: ChatFavoriteQuery = {}): Promise<ChatFavoritePage> {
    const parameters: string[] = [];
    const keyword = query.q?.trim() ?? '';
    if (keyword.length > 0) {
      const normalized = normalizeChatSearch(keyword);
      if (normalized === null) {
        throw new ApiError(0, 'invalid_search', '搜索内容须包含 1 至 5 个关键词，合计最多 100 字');
      }
      parameters.push('q=' + encodeURIComponent(normalized));
    }
    if (query.kind === ChatMessageType.TEXT || query.kind === ChatMessageType.IMAGE ||
      query.kind === ChatMessageType.FILE) {
      parameters.push('kind=' + query.kind);
    }
    if (query.beforeId !== undefined && this.validId(query.beforeId)) {
      parameters.push('beforeId=' + query.beforeId.toString());
    }
    const limit = query.limit !== undefined && Number.isFinite(query.limit) ?
      Math.max(1, Math.min(MAX_FAVORITE_PAGE, Math.trunc(query.limit))) : CHAT_FAVORITE_PAGE;
    parameters.push('limit=' + limit.toString());
    const page = await this.withNetworkRetry<ChatFavoritePage>(() =>
      this.api.getJson<ChatFavoritePage>('/chat/favorites?' + parameters.join('&')));
    if (!page || !Array.isArray(page.items) || typeof page.hasMore !== 'boolean' ||
      page.items.some((item: ChatFavorite): boolean => !this.validFavorite(item))) {
      throw this.invalidResponse();
    }
    return page;
  }

  async addFavorite(conversationId: string, messageId: number): Promise<ChatFavorite> {
    if (!this.validId(messageId)) {
      throw new ApiError(0, 'invalid_message_id', '消息标识无效');
    }
    const request: AddChatFavoriteRequest = { conversationId: conversationId, messageId: messageId };
    const favorite = await this.withNetworkRetry<ChatFavorite>(() =>
      this.api.postJson<ChatFavorite>('/chat/favorites', request));
    if (!this.validFavorite(favorite) || favorite.messageId !== messageId) {
      throw this.invalidResponse();
    }
    return favorite;
  }

  async removeFavorite(favoriteId: number): Promise<void> {
    await this.withNetworkRetry<void>(() => this.api.deleteJson<void>(this.favoritePath(favoriteId)));
  }

  async downloadFavoriteFile(favoriteId: number, thumbnail: boolean = false): Promise<BinaryHttpResponse> {
    const path = this.favoritePath(favoriteId) + '/file';
    return this.api.getBinary(thumbnail ? path + '?thumbnail=true' : path);
  }

  async downloadFavoriteFileToPath(favoriteId: number, localPath: string,
    onProgress?: TransferProgressCallback, cancelSignal?: DownloadCancelSignal): Promise<BinaryHttpHeaders> {
    const options: ApiRequestOptions | undefined = onProgress === undefined && cancelSignal === undefined ? undefined :
      { onDownloadProgress: onProgress, cancelSignal: cancelSignal };
    return this.api.getBinaryToFile(this.favoritePath(favoriteId) + '/file', localPath, options);
  }

  async startCall(conversationId: string): Promise<ChatCallSession> {
    return this.validateCallSession(await this.api.postJson<ChatCallSession>(this.path(conversationId) + '/calls'));
  }

  async ringingCall(): Promise<ChatCall | null> {
    const call = await this.withNetworkRetry<ChatCall | null>(() =>
      this.api.getJson<ChatCall | null>('/chat/calls/ringing'));
    if (call === null || call === undefined) {
      return null;
    }
    if (!this.validCall(call)) {
      throw this.invalidResponse();
    }
    return call;
  }

  async acceptCall(callId: string): Promise<ChatCallSession> {
    return this.validateCallSession(await this.api.postJson<ChatCallSession>(this.callPath(callId) + '/accept'));
  }

  async signalCall(callId: string, kind: string, data: string): Promise<void> {
    if ((kind !== 'offer' && kind !== 'answer' && kind !== 'candidates') || data.length > MAX_CALL_SIGNAL_BYTES) {
      throw new ApiError(0, 'invalid_call_signal', '无效的通话信令');
    }
    const request: ChatCallSignalRequest = { kind: kind, data: data };
    await this.api.postJson<void>(this.callPath(callId) + '/signal', request);
  }

  // 服务端已经没有这通电话时返回 false。
  async pingCall(callId: string): Promise<boolean> {
    try {
      await this.api.postJson<void>(this.callPath(callId) + '/ping');
      return true;
    } catch (error) {
      if (error instanceof ApiError && error.statusCode === 404) {
        return false;
      }
      throw error as Error;
    }
  }

  async hangUpCall(callId: string): Promise<void> {
    await this.withNetworkRetry<void>(() => this.api.postJson<void>(this.callPath(callId) + '/hangup'));
  }

  async markRead(conversationId: string, lastReadMsgId: number): Promise<MarkChatReadResponse> {
    const request: MarkChatReadRequest = { lastReadMsgId: lastReadMsgId };
    const result = await this.withNetworkRetry<MarkChatReadResponse>(() =>
      this.api.postJson<MarkChatReadResponse>(this.path(conversationId) + '/read', request));
    if (!result || result.conversationId !== conversationId || !this.validId(result.lastReadMsgId, true) ||
      !this.validId(result.unreadCount, true)) {
      throw this.invalidResponse();
    }
    return result;
  }

  setActiveConversation(conversationId: string | null, lastMessageId?: number): void {
    const id = conversationId ?? '';
    if (id !== this.activeConversation || lastMessageId !== undefined) {
      this.conversationVersion++;
      this.activeConversation = id;
      this.streamedMessageIds.clear();
      this.lastMessageId = id.length > 0 && lastMessageId !== undefined && this.validId(lastMessageId, true) ?
        lastMessageId : null;
    }
  }

  recordEvent(event: ChatEventPayload): boolean {
    const message = event.message;
    if (event.type !== 'message_created' || message === undefined ||
      message.conversationId !== this.activeConversation || this.lastMessageId === null) {
      return true;
    }
    if (message.id <= this.lastMessageId || this.streamedMessageIds.has(message.id)) {
      return false;
    }
    // SSE can deliver a newer message before REST has filled a gap.
    this.streamedMessageIds.add(message.id);
    return true;
  }

  async catchUpActiveConversation(onMessage: (message: ChatMessage) => boolean): Promise<void> {
    const version = this.conversationVersion;
    const conversationId = this.activeConversation;
    if (!conversationId || this.lastMessageId === null) {
      return;
    }
    let cursor = this.lastMessageId;
    while (version === this.conversationVersion) {
      const query: ChatMessageQuery = { afterId: cursor, limit: 100 };
      const page = await this.fetchMessages(conversationId, query);
      if (version !== this.conversationVersion) {
        return;
      }
      for (const message of page.messages) {
        if (message.id <= cursor) {
          throw this.invalidResponse();
        }
        if (!this.streamedMessageIds.has(message.id) && message.id > (this.lastMessageId ?? 0) &&
          !onMessage(message)) {
          return;
        }
        if (version !== this.conversationVersion) {
          return;
        }
        cursor = message.id;
        this.lastMessageId = Math.max(this.lastMessageId ?? 0, cursor);
      }
      this.advanceMessageCursor(cursor);
      if (!page.hasMore) {
        return;
      }
      if (page.messages.length === 0) {
        throw this.invalidResponse();
      }
    }
  }

  parseEvent(data: string): ChatEventPayload | null {
    try {
      const event = JSON.parse(data) as ChatEventPayload | null;
      if (!event || typeof event.type !== 'string' || event.type.length === 0) {
        return null;
      }
      switch (event.type) {
        case 'user_avatar_changed':
          return typeof event.userId === 'string' && event.userId.trim().length > 0 &&
            this.validAvatar(event.avatar) ? event : null;
        case 'typing':
          return typeof event.conversationId === 'string' && event.conversationId.trim().length > 0 &&
            typeof event.userId === 'string' && event.userId.trim().length > 0 &&
            typeof event.userName === 'string' && event.userName.trim().length > 0 ? event : null;
        case 'message_created':
          return typeof event.conversationId === 'string' && event.message !== undefined &&
            this.validMessage(event.message) && event.message.conversationId === event.conversationId &&
            typeof event.conversationKind === 'string' && typeof event.conversationName === 'string' &&
            typeof event.muted === 'boolean' ? event : null;
        case 'message_recalled':
          return typeof event.conversationId === 'string' && typeof event.messageId === 'number' &&
            this.validId(event.messageId) && typeof event.recalledBy === 'string' &&
            typeof event.recalledAt === 'string' && parseUtcIso(event.recalledAt) !== null ? event : null;
        case 'messages_hidden':
          return typeof event.conversationId === 'string' && event.messageIds !== undefined &&
            this.validIds(event.messageIds) &&
            (event.forEveryone === undefined || typeof event.forEveryone === 'boolean') ? event : null;
        case 'conversation_cleared':
          return typeof event.conversationId === 'string' && event.clearedBeforeId !== undefined &&
            this.validId(event.clearedBeforeId, true) ? event : null;
        case 'conversation_updated':
          return typeof event.conversationId === 'string' && typeof event.change === 'string' ? event : null;
        case 'conversation_read':
          return typeof event.conversationId === 'string' && typeof event.userId === 'string' &&
            typeof event.lastReadMsgId === 'number' && this.validId(event.lastReadMsgId, true) ? event : null;
        case 'presence_changed':
          return typeof event.userId === 'string' && typeof event.online === 'boolean' ? event : null;
        case 'pins_changed':
          return typeof event.conversationId === 'string' && event.conversationId.length > 0 ? event : null;
        case 'favorites_changed':
          return typeof event.messageId === 'number' && this.validId(event.messageId) &&
            typeof event.favorited === 'boolean' ? event : null;
        case 'call_incoming':
          return event.call !== undefined && this.validCall(event.call) && typeof event.muted === 'boolean' ?
            event : null;
        case 'call_accepted':
          return this.validCallId(event.callId) ? event : null;
        case 'call_signal':
          return this.validCallId(event.callId) && typeof event.kind === 'string' &&
            typeof event.data === 'string' ? event : null;
        case 'call_ended':
          return this.validCallId(event.callId) && typeof event.result === 'string' &&
            typeof event.durationSeconds === 'number' && this.validId(event.durationSeconds, true) ? event : null;
        default:
          return event;
      }
    } catch (error) {
      return null;
    }
  }

  private advanceMessageCursor(id: number): void {
    const cursor = Math.max(this.lastMessageId ?? 0, id);
    this.lastMessageId = cursor;
    for (const streamedId of this.streamedMessageIds) {
      if (streamedId <= cursor) {
        this.streamedMessageIds.delete(streamedId);
      }
    }
  }

  private async withNetworkRetry<T>(operation: () => Promise<T>): Promise<T> {
    const session = this.api.getSessionRevision();
    for (let attempt = 0; ; attempt++) {
      if (session !== this.api.getSessionRevision()) {
        throw new ApiError(0, 'session_changed', '会话已切换');
      }
      try {
        return await operation();
      } catch (error) {
        if (!(error instanceof ApiError) || error.code !== 'network_error' || attempt >= CHAT_MAX_RETRIES) {
          throw error as Error;
        }
        if (this.retryDelayMs > 0) {
          await new Promise<void>((resolve: () => void) => {
            setTimeout(() => resolve(), this.retryDelayMs);
          });
        }
      }
    }
  }

  private async fetchMessages(conversationId: string, query: ChatMessageQuery): Promise<ChatMessagePage> {
    const parameters: string[] = [];
    if (query.aroundId !== undefined) {
      parameters.push('aroundId=' + query.aroundId.toString());
    } else if (query.afterId !== undefined) {
      parameters.push('afterId=' + query.afterId.toString());
    } else if (query.beforeId !== undefined) {
      parameters.push('beforeId=' + query.beforeId.toString());
    }
    if (query.limit !== undefined) {
      parameters.push('limit=' + query.limit.toString());
    }
    const suffix = parameters.length === 0 ? '' : '?' + parameters.join('&');
    const page = await this.withNetworkRetry<ChatMessagePage>(() =>
      this.api.getJson<ChatMessagePage>(this.path(conversationId) + '/messages' + suffix));
    this.validatePage(page, conversationId);
    if (page.hasNewer !== undefined && typeof page.hasNewer !== 'boolean') {
      throw this.invalidResponse();
    }
    return { messages: page.messages, hasMore: page.hasMore, hasNewer: page.hasNewer === true };
  }

  private validatePage(page: ChatSearchPage, conversationId: string): void {
    if (!page || !Array.isArray(page.messages) || typeof page.hasMore !== 'boolean') {
      throw this.invalidResponse();
    }
    for (const message of page.messages) {
      this.validateMessage(message, conversationId);
    }
  }

  private validateConversation(conversation: ChatConversationSummary): ChatConversationSummary {
    if (!conversation || typeof conversation.id !== 'string' || typeof conversation.kind !== 'string' ||
      !this.validAvatar(conversation.avatar) || typeof conversation.name !== 'string' ||
      !this.nullableText(conversation.ownerId) ||
      (conversation.peer !== null && !this.validContact(conversation.peer)) ||
      (conversation.lastMessage !== null && (!this.validMessage(conversation.lastMessage) ||
        conversation.lastMessage.conversationId !== conversation.id)) ||
      !this.validId(conversation.memberCount, true) || !this.validId(conversation.unreadCount, true) ||
      !this.validId(conversation.lastReadMsgId, true) || typeof conversation.muted !== 'boolean' ||
      typeof conversation.myRole !== 'string' || typeof conversation.createdAt !== 'string' ||
      parseUtcIso(conversation.createdAt) === null ||
      !this.nullableUtc(conversation.lastMessageAt) ||
      (conversation.pinnedAt !== undefined && !this.nullableUtc(conversation.pinnedAt))) {
      throw this.invalidResponse();
    }
    return conversation;
  }

  private validateMessage(message: ChatMessage, conversationId: string): ChatMessage {
    if (!this.validMessage(message) || message.conversationId !== conversationId) {
      throw this.invalidResponse();
    }
    return message;
  }

  private validMessage(message: ChatMessage): boolean {
    return !!message && this.validId(message.id) && typeof message.conversationId === 'string' &&
      this.nullableText(message.senderId) && typeof message.senderName === 'string' &&
      typeof message.msgType === 'string' && typeof message.content === 'string' &&
      (message.replyToId === null || this.validId(message.replyToId)) &&
      (message.replyTo === null || this.validReply(message.replyTo)) &&
      this.nullableText(message.clientMsgId) && typeof message.createdAt === 'string' &&
      parseUtcIso(message.createdAt) !== null &&
      this.nullableUtc(message.recalledAt) && this.nullableText(message.recalledBy) &&
      (message.attachment === null || message.attachment === undefined || this.validAttachment(message.attachment)) &&
      (message.call === null || message.call === undefined || this.validCallRecord(message.call));
  }

  private validCallId(callId?: string): boolean {
    return typeof callId === 'string' && callId.length > 0 && callId.length <= 64;
  }

  private validCall(call: ChatCall): boolean {
    return !!call && this.validCallId(call.id) && typeof call.conversationId === 'string' &&
      typeof call.callerId === 'string' && typeof call.callerName === 'string' && this.validAvatar(call.callerAvatar) &&
      typeof call.calleeId === 'string' && typeof call.calleeName === 'string' && this.validAvatar(call.calleeAvatar) &&
      typeof call.state === 'string' && typeof call.ringSeconds === 'number' && Number.isFinite(call.ringSeconds);
  }

  private validateCallSession(session: ChatCallSession): ChatCallSession {
    if (!session || !this.validCall(session.call) || !Array.isArray(session.iceServers) ||
      session.iceServers.some((server: ChatIceServer): boolean => !server || !Array.isArray(server.urls) ||
        server.urls.some((url: string): boolean => typeof url !== 'string') ||
        (server.username !== undefined && typeof server.username !== 'string') ||
        (server.credential !== undefined && typeof server.credential !== 'string'))) {
      throw this.invalidResponse();
    }
    return session;
  }

  private callPath(callId: string): string {
    if (!this.validCallId(callId)) {
      throw new ApiError(0, 'invalid_call_id', '通话标识无效');
    }
    return '/chat/calls/' + encodeURIComponent(callId);
  }

  private validCallRecord(call: ChatCallRecord): boolean {
    return typeof call.result === 'string' && this.validId(call.durationSeconds, true);
  }

  private validFavorite(item: ChatFavorite): boolean {
    return !!item && this.validId(item.id) && this.validId(item.messageId) &&
      typeof item.conversationId === 'string' && typeof item.conversationKind === 'string' &&
      typeof item.conversationName === 'string' &&
      (item.senderId === undefined || this.nullableText(item.senderId)) && typeof item.senderName === 'string' &&
      typeof item.msgType === 'string' && typeof item.content === 'string' &&
      (item.attachment === null || item.attachment === undefined || this.validFavoriteAttachment(item.attachment)) &&
      typeof item.messageAt === 'string' && parseUtcIso(item.messageAt) !== null &&
      typeof item.favoritedAt === 'string' && parseUtcIso(item.favoritedAt) !== null;
  }

  // 收藏引用的文件被管理员删除后，服务端只给出 ID 与文件名，并标记为不可用。
  private validFavoriteAttachment(attachment: ChatAttachment): boolean {
    if (attachment.available === false) {
      return typeof attachment.id === 'string' && typeof attachment.name === 'string';
    }
    return this.validAttachment(attachment);
  }

  private validAttachment(attachment: ChatAttachment): boolean {
    if (attachment.thumbnailSha256 !== undefined) {
      attachment.thumbnailSha256 = chatThumbnailHash(attachment);
    }
    return this.validFileFields(attachment.id, attachment.name, attachment.size, attachment.mime, attachment.sha256) &&
      typeof attachment.available === 'boolean';
  }

  private validateUploadedFile(file: ChatUploadedFile): ChatUploadedFile {
    if (!file || !this.validFileFields(file.id, file.name, file.size, file.mime, file.sha256) ||
      !isAttachmentMessageType(file.kind) || typeof file.deduplicated !== 'boolean') {
      throw this.invalidResponse();
    }
    return file;
  }

  private validFileFields(id: string, name: string, size: number, mime: string, sha256: string): boolean {
    return typeof id === 'string' && id.trim().length > 0 && typeof name === 'string' && name.trim().length > 0 &&
      this.validId(size) && typeof mime === 'string' && mime.trim().length > 0 && isSha256Hex(sha256);
  }

  private validAvatar(avatar?: string | null): boolean {
    return avatar === undefined || avatar === null || isSha256Hex(avatar);
  }

  private validateAvatarState(state: AvatarState): AvatarState {
    if (!state || state.avatar === undefined || !this.validAvatar(state.avatar)) {
      throw this.invalidResponse();
    }
    return state;
  }

  private requireAvatarSize(data: ArrayBuffer): void {
    if (data.byteLength === 0 || data.byteLength > AVATAR_MAX_BYTES) {
      throw new ApiError(0, 'invalid_avatar_size', '头像不能为空且不能超过 256 KB');
    }
  }

  private validContact(contact: ChatContact): boolean {
    return !!contact && this.validAvatar(contact.avatar) && typeof contact.id === 'string' &&
      typeof contact.username === 'string' &&
      typeof contact.nickname === 'string' && typeof contact.online === 'boolean' &&
      this.nullableUtc(contact.lastActiveAt);
  }

  private validMember(member: ChatMember): boolean {
    return !!member && this.validAvatar(member.avatar) && typeof member.userId === 'string' &&
      typeof member.username === 'string' &&
      typeof member.nickname === 'string' && typeof member.role === 'string' &&
      typeof member.online === 'boolean' && typeof member.enabled === 'boolean';
  }

  private validReply(reply: ChatReplyPreview): boolean {
    return !!reply && this.validId(reply.id) && this.nullableText(reply.senderId) &&
      typeof reply.senderName === 'string' && typeof reply.content === 'string' && typeof reply.recalled === 'boolean';
  }

  private validId(value: number, allowZero: boolean = false): boolean {
    return Number.isSafeInteger(value) && value >= (allowZero ? 0 : 1);
  }

  private validIds(ids: number[]): boolean {
    return Array.isArray(ids) && ids.length > 0 &&
      ids.every((id: number): boolean => this.validId(id));
  }

  private nullableText(value: string | null): boolean {
    return value === null || typeof value === 'string';
  }

  private nullableUtc(value: string | null): boolean {
    return value === null || (typeof value === 'string' && parseUtcIso(value) !== null);
  }

  private messageFilePath(conversationId: string, messageId: number): string {
    if (!this.validId(messageId)) {
      throw new ApiError(0, 'invalid_message_id', '消息标识无效');
    }
    return this.path(conversationId) + `/messages/${messageId}/file`;
  }

  private favoritePath(favoriteId: number): string {
    if (!this.validId(favoriteId)) {
      throw new ApiError(0, 'invalid_favorite_id', '收藏标识无效');
    }
    return `/chat/favorites/${favoriteId}`;
  }

  private path(conversationId: string): string {
    return CONVERSATIONS + '/' + encodeURIComponent(conversationId);
  }

  private groupName(name: string): string {
    const normalized = normalizeGroupName(name);
    if (normalized === null) {
      throw new ApiError(0, 'invalid_group_name', '群名须包含 1 至 40 个字符');
    }
    return normalized;
  }

  private invalidResponse(): ApiError {
    return new ApiError(0, 'invalid_response', '聊天接口返回了无效数据');
  }
}
