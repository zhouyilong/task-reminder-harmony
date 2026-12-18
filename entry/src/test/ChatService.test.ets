import { describe, expect, it } from '@ohos/hypium';
import { rcp } from '@kit.RemoteCommunicationKit';
import { AVATAR_MAX_BYTES } from '../main/ets/common/constants';
import { AddChatFavoriteRequest, AvatarState, ChatAttachment, ChatCall, ChatCallSession, ChatCallSignalRequest,
  ChatContact, ChatConversationDetail,
  ChatConversationSummary, ChatMember, ChatEventPayload, ChatFavorite, ChatFavoritePage, ChatFileLookupRequest,
  ChatMessage, ChatMessagePage, ChatPinnedMessage, ChatUploadedFile, HideChatMessagesResponse, SendChatMessageRequest,
  UpdateChatConversationRequest } from '../main/ets/models/chatModels';
import { ChatService } from '../main/ets/services/chat/ChatService';
import { ApiClient, ApiError, ApiRequestOptions, BinaryHttpHeaders, BinaryHttpResponse } from '../main/ets/services/http/ApiClient';

const TEST_CONVERSATION = 'chat-test';
const TEST_SHA256 = '1a'.repeat(32);

function chatServiceMessage(id: number, clientMsgId: string | null = null): ChatMessage {
  return {
    id: id, conversationId: TEST_CONVERSATION, senderId: 'user', senderName: '用户', msgType: 'text', content: '消息',
    replyToId: null, replyTo: null, clientMsgId: clientMsgId, createdAt: '2027-01-01T00:00:00Z',
    recalledAt: null, recalledBy: null
  };
}

function avatarConversation(): ChatConversationSummary {
  return {
    id: TEST_CONVERSATION, kind: 'group', name: '测试群', ownerId: 'u', peer: null, memberCount: 2,
    lastMessage: null, lastMessageAt: null, unreadCount: 0, lastReadMsgId: 0, muted: false, myRole: 'owner',
    createdAt: '2026-12-01T12:00:00Z', avatar: TEST_SHA256
  };
}

async function expectChatError<T>(request: Promise<T>, code: string): Promise<void> {
  let actual = '';
  try {
    await request;
  } catch (error) {
    actual = (error as ApiError).code;
  }
  expect(actual).assertEqual(code);
}

class ChatTestApiClient extends ApiClient {
  readonly paths: string[] = [];
  readonly sentIds: string[] = [];
  response: Object | null = [];
  postBody: Object | undefined = undefined;
  postOptions: ApiRequestOptions | undefined = undefined;
  fileFields: rcp.MultipartFormFields | undefined = undefined;
  downloadPath = '';
  failureStatus = 0;
  failures = 0;
  failureCode = 'network_error';
  resetOnFailure = false;

  binaryMime = '';
  binaryBody: ArrayBuffer | null = null;

  async putBinaryJson<T>(path: string, data: ArrayBuffer, contentType: string): Promise<T> {
    this.paths.push('PUT ' + path);
    this.binaryBody = data;
    this.binaryMime = contentType;
    return this.takeResponse<T>();
  }

  async deleteJson<T>(path: string): Promise<T> {
    this.paths.push('DELETE ' + path);
    return this.takeResponse<T>();
  }

  async putJson<T>(path: string, _body: Object): Promise<T> {
    this.paths.push('PUT ' + path);
    return this.takeResponse<T>();
  }

  patchBody: Object | undefined = undefined;

  async patchJson<T>(path: string, body: Object): Promise<T> {
    this.paths.push('PATCH ' + path);
    this.patchBody = body;
    return this.takeResponse<T>();
  }

  async getJson<T>(path: string): Promise<T> {
    this.paths.push(path);
    return this.takeResponse<T>();
  }

  async postJson<T>(path: string, body?: Object, options?: ApiRequestOptions): Promise<T> {
    this.paths.push(path);
    this.postBody = body;
    this.postOptions = options;
    if (body !== undefined && path.endsWith('/messages')) {
      this.sentIds.push((body as SendChatMessageRequest).clientMsgId ?? '');
    }
    return this.takeResponse<T>();
  }

  binaryOptions: ApiRequestOptions | undefined = undefined;

  async getBinary(path: string, options?: ApiRequestOptions): Promise<BinaryHttpResponse> {
    this.binaryOptions = options;
    this.paths.push(path);
    return this.takeResponse<BinaryHttpResponse>();
  }

  async postFileMultipartJson<T>(path: string, fields: rcp.MultipartFormFields, options?: ApiRequestOptions): Promise<T> {
    this.paths.push(path);
    this.fileFields = fields;
    this.postOptions = options;
    options?.onUploadProgress?.(8192, 54000000);
    return this.takeResponse<T>();
  }

  async getBinaryToFile(path: string, localPath: string): Promise<BinaryHttpHeaders> {
    this.paths.push(path);
    this.downloadPath = localPath;
    return this.takeResponse<BinaryHttpHeaders>();
  }

  private takeResponse<T>(): T {
    if (this.failures > 0) {
      this.failures--;
      if (this.resetOnFailure) {
        this.resetSession();
      }
      throw new ApiError(this.failureStatus, this.failureCode, '请求失败');
    }
    return this.response as T;
  }
}

export default function chatServiceTest(): void {
  describe('ChatService', (): void => {
    it('validatesOptionalAvatarHashesOnContactsPeersGroupsAndMembers', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api);
      const contact: ChatContact = { id: 'u', username: 'u', nickname: '用户', online: true, lastActiveAt: null };
      api.response = [contact];
      expect((await chat.listContacts()).length).assertEqual(1);
      contact.avatar = null;
      expect((await chat.listContacts())[0].avatar).assertNull();
      contact.avatar = TEST_SHA256;
      expect((await chat.listContacts())[0].avatar).assertEqual(TEST_SHA256);
      contact.avatar = TEST_SHA256.toUpperCase();
      await expectChatError(chat.listContacts(), 'invalid_response');
      const group = avatarConversation();
      group.peer = contact;
      api.response = [group];
      await expectChatError(chat.listConversations(), 'invalid_response');
      group.peer = null;
      group.avatar = 'a'.repeat(63);
      await expectChatError(chat.listConversations(), 'invalid_response');
      group.avatar = null;
      const member: ChatMember = {
        userId: 'u', username: 'u', nickname: '用户', role: 'future', online: true, enabled: true, avatar: TEST_SHA256
      };
      const detail: ChatConversationDetail = { conversation: group, members: [member] };
      api.response = detail;
      expect((await chat.getConversation(group.id)).members[0].role).assertEqual('future');
      member.avatar = 'g'.repeat(64);
      await expectChatError(chat.getConversation(group.id), 'invalid_response');
    });

    it('parsesUserAndGroupAvatarEventsAndRetainsFutureChanges', 0, (): void => {
      const chat = new ChatService(new ChatTestApiClient());
      const event: ChatEventPayload = { type: 'user_avatar_changed', userId: 'u', avatar: TEST_SHA256 };
      expect(chat.parseEvent(JSON.stringify(event))?.avatar).assertEqual(TEST_SHA256);
      event.avatar = null;
      expect(chat.parseEvent(JSON.stringify(event))?.avatar).assertNull();
      event.avatar = undefined;
      expect(chat.parseEvent(JSON.stringify(event))?.userId).assertEqual('u');
      event.avatar = TEST_SHA256.toUpperCase();
      expect(chat.parseEvent(JSON.stringify(event))).assertNull();
      event.avatar = null;
      event.userId = '  ';
      expect(chat.parseEvent(JSON.stringify(event))).assertNull();
      const change: ChatEventPayload = {
        type: 'conversation_updated', conversationId: TEST_CONVERSATION, change: 'avatar_changed'
      };
      expect(chat.parseEvent(JSON.stringify(change))?.change).assertEqual('avatar_changed');
      change.change = 'future_change';
      expect(chat.parseEvent(JSON.stringify(change))?.change).assertEqual('future_change');
    });

    it('uploadsRawBytesRemovesAndDownloadsAvatars', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api);
      const data = new ArrayBuffer(AVATAR_MAX_BYTES);
      const state: AvatarState = { avatar: TEST_SHA256 };
      api.response = state;
      expect((await chat.getMyAvatar()).avatar).assertEqual(TEST_SHA256);
      expect((await chat.setMyAvatar(data, 'image/jpeg')).avatar).assertEqual(TEST_SHA256);
      expect(api.binaryBody === data).assertTrue();
      expect(api.binaryMime).assertEqual('image/jpeg');
      state.avatar = null;
      expect((await chat.removeMyAvatar()).avatar).assertNull();
      const group = avatarConversation();
      api.response = group;
      expect((await chat.setGroupAvatar('a/b', data, 'image/webp')).avatar).assertEqual(TEST_SHA256);
      expect(api.binaryMime).assertEqual('image/webp');
      group.avatar = null;
      expect((await chat.removeGroupAvatar('a/b')).avatar).assertNull();
      const binary: BinaryHttpResponse = { data: data, contentType: 'image/jpeg', contentSha256: '' };
      api.response = binary;
      expect((await chat.downloadAvatar(TEST_SHA256)).data === data).assertTrue();
      expect(api.binaryOptions?.maxResponseBytes).assertEqual(AVATAR_MAX_BYTES);
      expect(api.paths.join(',')).assertEqual('/chat/avatar,PUT /chat/avatar,DELETE /chat/avatar,' +
        'PUT /chat/conversations/a%2Fb/avatar,DELETE /chat/conversations/a%2Fb/avatar,/chat/avatars/' + TEST_SHA256);
    });

    it('rejectsInvalidAvatarRequestsAndResponses', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api);
      await expectChatError(chat.setMyAvatar(new ArrayBuffer(0), 'image/png'), 'invalid_avatar_size');
      await expectChatError(chat.setGroupAvatar('a', new ArrayBuffer(AVATAR_MAX_BYTES + 1), 'image/jpeg'),
        'invalid_avatar_size');
      await expectChatError(chat.downloadAvatar(TEST_SHA256.toUpperCase()), 'invalid_avatar');
      expect(api.paths.length).assertEqual(0);
      const state: AvatarState = { avatar: 'invalid' };
      api.response = state;
      await expectChatError(chat.getMyAvatar(), 'invalid_response');
      await expectChatError(chat.removeMyAvatar(), 'invalid_response');
    });

    it('keepsTheClientIdAcrossTwoSendRetries', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      api.failures = 2;
      api.response = chatServiceMessage(1, 'pending-id');
      const request: SendChatMessageRequest = { content: '消息', clientMsgId: 'pending-id', replyToId: null };
      const sent = await new ChatService(api, 0).sendMessage(TEST_CONVERSATION, request);
      expect(sent.id).assertEqual(1);
      expect(api.sentIds.join(',')).assertEqual('pending-id,pending-id,pending-id');
    });

    it('sendsOnlyAttachmentMessagesWithTheExplicitTypeAndFileId', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api, 0);
      const legacy = chatServiceMessage(1);
      api.response = legacy;
      const text: SendChatMessageRequest = {
        msgType: 'text', fileId: 'unused', content: '\n 原文  \n', clientMsgId: 'text'
      };
      await chat.sendMessage(TEST_CONVERSATION, text);
      expect(JSON.stringify(api.postBody)).assertEqual('{"content":" 原文","clientMsgId":"text"}');

      legacy.msgType = 'image';
      const image: SendChatMessageRequest = {
        msgType: 'image', fileId: ' image-id ', content: '../目录/报告.jpg', clientMsgId: 'image', replyToId: 1
      };
      await chat.sendMessage(TEST_CONVERSATION, image);
      const sent = api.postBody as SendChatMessageRequest;
      expect(sent.content).assertEqual('报告.jpg');
      expect(sent.fileId).assertEqual('image-id');
      expect(sent.msgType).assertEqual('image');
      expect(sent.replyToId).assertEqual(1);

      legacy.msgType = 'file';
      const file: SendChatMessageRequest = { msgType: 'file', fileId: 'file-id', content: '.报告.zip', clientMsgId: 'file' };
      await chat.sendMessage(TEST_CONVERSATION, file);
      expect((api.postBody as SendChatMessageRequest).content).assertEqual('报告.zip');
      expect((api.postBody as SendChatMessageRequest).msgType).assertEqual('file');
      file.fileId = '   ';
      let failureCode = '';
      try {
        await chat.sendMessage(TEST_CONVERSATION, file);
      } catch (error) {
        failureCode = (error as ApiError).code;
      }
      expect(failureCode).assertEqual('missing_file');
      expect(api.paths.length).assertEqual(3);
    });

    it('validatesAttachmentFieldsForImageAndFileMessagesAndKeepsLegacyMessages', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api);
      const image = chatServiceMessage(1);
      image.msgType = 'image';
      const attachment: ChatAttachment = {
        id: 'attachment', name: '报告.jpg', size: 140, mime: 'image/jpeg', sha256: TEST_SHA256, available: true
      };
      image.attachment = attachment;
      const file = chatServiceMessage(2);
      file.msgType = 'file';
      file.attachment = {
        id: 'expired', name: '报告.zip', size: 2048, mime: 'application/octet-stream',
        sha256: TEST_SHA256, available: false
      };
      const recalled = chatServiceMessage(3);
      recalled.msgType = 'image';
      recalled.attachment = null;
      const legacy = chatServiceMessage(4);
      const page: ChatMessagePage = { messages: [image, file, recalled, legacy], hasMore: false, hasNewer: false };
      api.response = page;
      expect((await chat.listMessages(TEST_CONVERSATION)).messages.length).assertEqual(4);
      expect((await chat.listMessages(TEST_CONVERSATION)).messages[1].attachment?.available).assertFalse();
      attachment.sha256 = TEST_SHA256.toUpperCase();
      let failureCode = '';
      try {
        await chat.listMessages(TEST_CONVERSATION);
      } catch (error) {
        failureCode = (error as ApiError).code;
      }
      expect(failureCode).assertEqual('invalid_response');
      const event: ChatEventPayload = {
        type: 'message_created', conversationId: TEST_CONVERSATION, conversationKind: 'group',
        conversationName: '测试群', muted: false, message: image
      };
      expect(chat.parseEvent(JSON.stringify(event))).assertNull();
      attachment.sha256 = TEST_SHA256;
      attachment.size = 0;
      expect(chat.parseEvent(JSON.stringify(event))).assertNull();
      attachment.size = 140;
      expect(chat.parseEvent(JSON.stringify(event))?.message?.attachment?.id).assertEqual('attachment');
    });

    it('keepsImageMessagesWhenOptionalThumbnailMetadataIsMalformed', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api);
      const image = chatServiceMessage(8);
      image.msgType = 'image';
      const hash = 'bc'.repeat(32);
      image.attachment = {
        id: 'photo', name: 'photo.png', size: 999, mime: 'image/png', sha256: TEST_SHA256,
        thumbnailSha256: hash, available: true
      };
      const page: ChatMessagePage = { messages: [image], hasMore: false, hasNewer: false };
      api.response = page;
      expect((await chat.listMessages(TEST_CONVERSATION)).messages[0].attachment?.thumbnailSha256).assertEqual(hash);
      const event: ChatEventPayload = {
        type: 'message_created', conversationId: TEST_CONVERSATION, conversationKind: 'group',
        conversationName: '测试群', muted: false, message: image
      };
      const payload = JSON.stringify(event);
      expect(chat.parseEvent(payload)?.message?.attachment?.thumbnailSha256).assertEqual(hash);
      const legacy = chat.parseEvent(payload.replace('"' + hash + '"', '42'))?.message?.attachment;
      expect(legacy?.sha256).assertEqual(TEST_SHA256);
      expect(legacy?.thumbnailSha256).assertNull();
    });

    it('looksUpUploadsAndDownloadsUsingTheChatFileRoutes', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api, 0);
      const lookup: ChatFileLookupRequest = { name: '../报告.zip', size: 21, sha256: TEST_SHA256 };
      api.failures = 1;
      api.failureStatus = 404;
      expect(await chat.lookupFile(lookup)).assertNull();
      expect(api.paths[0]).assertEqual('/chat/files/lookup');
      expect((api.postBody as ChatFileLookupRequest).name).assertEqual('报告.zip');
      const response: ChatUploadedFile = {
        id: 'file-id', name: '报告.zip', size: 21, mime: 'application/octet-stream',
        kind: 'file', sha256: TEST_SHA256, deduplicated: false
      };
      api.response = response;
      expect((await chat.uploadFile('/sandbox/file.part', '../报告.zip', TEST_SHA256)).id).assertEqual('file-id');
      expect(api.paths[1]).assertEqual('/chat/files');
      expect(api.fileFields?.['sha256']).assertEqual(TEST_SHA256);
      const file = api.fileFields?.['file'] as rcp.FormFieldFileValue;
      expect(file.contentOrPath).assertEqual('/sandbox/file.part');
      expect(file.remoteFileName).assertEqual('报告.zip');
      expect(file.contentType).assertEqual('application/octet-stream');
      expect(api.postOptions === undefined).assertTrue();
      const binary: BinaryHttpResponse = { data: new ArrayBuffer(21), contentType: response.mime,
        contentSha256: TEST_SHA256 };
      api.response = binary;
      expect((await chat.downloadMessageFile('群/聊', 23)).data.byteLength).assertEqual(21);
      expect(api.paths[2]).assertEqual('/chat/conversations/%E7%BE%A4%2F%E8%81%8A/messages/23/file');
      await chat.downloadMessageFile('群/聊', 23, true);
      expect(api.paths[3]).assertEqual(api.paths[2] + '?thumbnail=true');
      await chat.downloadMessageFile('群/聊', 23);
      expect(api.paths[4]).assertEqual(api.paths[2]);
    });

    it('streamsLargeFilesAndForwardsTransferredBytesBeforeTotalBytes', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api, 0);
      const response: ChatUploadedFile = {
        id: 'large-id', name: '大文件.zip', size: 51 * 1024 * 1024, mime: 'application/octet-stream',
        kind: 'file', sha256: TEST_SHA256, deduplicated: false
      };
      api.response = response;
      let transferred = 0;
      let total = 0;
      const onProgress = (transferredBytes: number, totalBytes: number): void => {
        transferred = transferredBytes;
        total = totalBytes;
      };
      const uploaded = await chat.uploadFile('/sandbox/large.part', response.name, TEST_SHA256, response.size, onProgress);
      expect(uploaded.id).assertEqual('large-id');
      expect(api.postOptions?.onUploadProgress === onProgress).assertTrue();
      expect(transferred).assertEqual(8192);
      expect(total).assertEqual(54000000);
      const file = api.fileFields?.['file'] as rcp.FormFieldFileValue;
      expect(file.contentOrPath).assertEqual('/sandbox/large.part');
      expect(file.remoteFileName).assertEqual('大文件.zip');
      expect(api.fileFields?.['sha256']).assertEqual(TEST_SHA256);
      const headers: BinaryHttpHeaders = { contentType: response.mime, contentSha256: TEST_SHA256 };
      api.response = headers;
      expect((await chat.downloadMessageFileToPath(TEST_CONVERSATION, 5, '/sandbox/download.part')).contentSha256)
        .assertEqual(TEST_SHA256);
      expect(api.paths.join(',')).assertEqual('/chat/files,/chat/conversations/chat-test/messages/5/file');
      expect(api.downloadPath).assertEqual('/sandbox/download.part');
    });

    it('validatesTypingWireFieldsAndReportsWithoutRetry', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api, 0);
      const valid = '{"type":"typing","conversationId":"public-lobby","userId":"user","userName":"甲"}';
      expect(chat.parseEvent(valid)?.userName).assertEqual('甲');
      expect(chat.parseEvent(valid.replace('"甲"', '20'))).assertNull();
      expect(chat.parseEvent(valid.replace('"user"', '" "'))).assertNull();
      expect(chat.parseEvent(valid.replace('"public-lobby"', 'null'))).assertNull();
      const future = '{"type":"future_event","conversationId":"public-lobby"}';
      expect(chat.parseEvent(future)?.type).assertEqual('future_event');

      api.failures = 2;
      api.failureStatus = 401;
      let failureStatus = 0;
      try {
        await chat.reportTyping(TEST_CONVERSATION);
      } catch (error) {
        failureStatus = (error as ApiError).statusCode;
      }
      expect(failureStatus).assertEqual(401);
      expect(api.paths.join(',')).assertEqual('/chat/conversations/chat-test/typing');
      expect(api.postOptions?.retryUnauthorized).assertFalse();
    });

    it('boundsRetriesAndDoesNotRetryGroupCreationOrOtherErrors', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api, 0);
      api.failures = 5;
      let failureCode = '';
      try {
        await chat.listContacts();
      } catch (error) {
        failureCode = (error as ApiError).code;
      }
      expect(failureCode).assertEqual('network_error');
      expect(api.paths.length).assertEqual(3);
      try {
        await chat.createGroup('群聊');
      } catch (error) {
        failureCode = (error as ApiError).code;
      }
      expect(failureCode).assertEqual('network_error');
      expect(api.paths.length).assertEqual(4);
      api.failureCode = 'forbidden';
      try {
        await chat.listConversations();
      } catch (error) {
        failureCode = (error as ApiError).code;
      }
      expect(failureCode).assertEqual('forbidden');
      expect(api.paths.length).assertEqual(5);
    });

    it('doesNotRetryAcrossAccountSessions', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      api.failures = 1;
      api.resetOnFailure = true;
      let failureCode = '';
      try {
        await new ChatService(api, 0).listContacts();
      } catch (error) {
        failureCode = (error as ApiError).code;
      }
      expect(failureCode).assertEqual('session_changed');
      expect(api.paths.length).assertEqual(1);
    });

    it('fillsAnAfterIdGapWithoutRedeliveringMessagesAlreadySeenViaSse', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api, 0);
      chat.setActiveConversation(TEST_CONVERSATION, 10);
      const event: ChatEventPayload = { type: 'message_created', message: chatServiceMessage(13) };
      expect(chat.recordEvent(event)).assertTrue();
      const page: ChatMessagePage = { messages: [chatServiceMessage(12), chatServiceMessage(13)],
        hasMore: false, hasNewer: false };
      api.response = page;
      const received: number[] = [];
      await chat.catchUpActiveConversation((message: ChatMessage): boolean => {
        received.push(message.id);
        return true;
      });
      expect(api.paths[0]).assertEqual('/chat/conversations/chat-test/messages?afterId=10&limit=100');
      expect(received.join(',')).assertEqual('12');
      expect(chat.recordEvent(event)).assertFalse();
    });

    it('acceptsCallRecordsAndConversationPins', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api, 0);
      const call = chatServiceMessage(40);
      call.msgType = 'call';
      call.call = { result: 'missed', durationSeconds: 0 };
      const page: ChatMessagePage = { messages: [call], hasMore: false, hasNewer: false };
      api.response = page;
      expect((await chat.listMessages(TEST_CONVERSATION)).messages[0].call?.result).assertEqual('missed');
      call.call = { result: 'completed', durationSeconds: -1 };
      await expectChatError(chat.listMessages(TEST_CONVERSATION), 'invalid_response');
      call.call = null;
      expect((await chat.listMessages(TEST_CONVERSATION)).messages.length).assertEqual(1);

      const pinned = avatarConversation();
      pinned.pinnedAt = '2026-12-15T08:00:00Z';
      api.response = pinned;
      const updated = await chat.updateConversation(TEST_CONVERSATION, { pinned: true });
      expect(updated.pinnedAt).assertEqual('2026-12-15T08:00:00Z');
      expect((api.patchBody as UpdateChatConversationRequest).pinned).assertTrue();
      await chat.updateConversation(TEST_CONVERSATION, { muted: true });
      expect((api.patchBody as UpdateChatConversationRequest).pinned === undefined).assertTrue();
      pinned.pinnedAt = 'yesterday';
      await expectChatError(chat.updateConversation(TEST_CONVERSATION, { pinned: true }), 'invalid_response');
    });

    it('listsAndTogglesPinnedMessages', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api, 0);
      const pin: ChatPinnedMessage = {
        message: chatServiceMessage(8), pinnedBy: null, pinnedByName: '甲', pinnedAt: '2026-12-15T08:00:00Z',
        canUnpin: true
      };
      api.response = [pin];
      expect((await chat.listPins(TEST_CONVERSATION))[0].message.id).assertEqual(8);
      expect(api.paths[0]).assertEqual('/chat/conversations/chat-test/pins');
      pin.message.conversationId = 'other';
      await expectChatError(chat.listPins(TEST_CONVERSATION), 'invalid_response');
      await chat.setPin(TEST_CONVERSATION, 8, true);
      await chat.setPin(TEST_CONVERSATION, 8, false);
      expect(api.paths.slice(-2).join(','))
        .assertEqual('PUT /chat/conversations/chat-test/messages/8/pin,DELETE /chat/conversations/chat-test/messages/8/pin');
      await expectChatError(chat.setPin(TEST_CONVERSATION, 0, true), 'invalid_message_id');
    });

    it('pagesFavoritesAndRoutesFavoriteFiles', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api, 0);
      const favorite: ChatFavorite = {
        id: 5, messageId: 9, conversationId: TEST_CONVERSATION, conversationKind: 'group', conversationName: '测试群',
        senderId: 'u', senderName: '甲', msgType: 'file', content: '报告.zip',
        attachment: { id: 'f', name: '报告.zip', size: 0, mime: '', sha256: '', available: false },
        messageAt: '2026-12-15T08:00:00Z', favoritedAt: '2026-12-15T09:00:00Z'
      };
      const page: ChatFavoritePage = { items: [favorite], hasMore: true };
      api.response = page;
      expect((await chat.listFavorites({ q: ' 报告  周报 ', kind: 'file', beforeId: 20, limit: 500 })).hasMore)
        .assertTrue();
      expect(api.paths[0]).assertEqual('/chat/favorites?q=' + encodeURIComponent('报告 周报') +
        '&kind=file&beforeId=20&limit=100');
      await chat.listFavorites({ kind: 'call' });
      expect(api.paths[1]).assertEqual('/chat/favorites?limit=30');
      favorite.messageAt = 'bad';
      await expectChatError(chat.listFavorites(), 'invalid_response');
      favorite.messageAt = '2026-12-15T08:00:00Z';

      api.response = favorite;
      expect((await chat.addFavorite(TEST_CONVERSATION, 9)).id).assertEqual(5);
      expect((api.postBody as AddChatFavoriteRequest).messageId).assertEqual(9);
      await expectChatError(chat.addFavorite(TEST_CONVERSATION, 10), 'invalid_response');
      await chat.removeFavorite(5);
      expect(api.paths[api.paths.length - 1]).assertEqual('DELETE /chat/favorites/5');
      const binary: BinaryHttpResponse = { data: new ArrayBuffer(3), contentType: 'image/jpeg', contentSha256: '' };
      api.response = binary;
      await chat.downloadFavoriteFile(5, true);
      expect(api.paths[api.paths.length - 1]).assertEqual('/chat/favorites/5/file?thumbnail=true');
      await expectChatError(chat.downloadFavoriteFile(0), 'invalid_favorite_id');
    });

    it('routesCallSignalingAndValidatesSessions', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api, 0);
      const call: ChatCall = {
        id: 'call-1', conversationId: TEST_CONVERSATION, callerId: 'a', callerName: '甲', callerAvatar: null,
        calleeId: 'b', calleeName: '乙', state: 'ringing', ringSeconds: 45
      };
      const session: ChatCallSession = { call: call, iceServers: [{ urls: ['turn:t:3478'], username: 'u', credential: 'c' }] };
      api.response = session;
      expect((await chat.startCall(TEST_CONVERSATION)).iceServers.length).assertEqual(1);
      expect((await chat.acceptCall('call-1')).call.id).assertEqual('call-1');
      await chat.signalCall('call-1', 'offer', '{}');
      expect((api.postBody as ChatCallSignalRequest).kind).assertEqual('offer');
      await chat.hangUpCall('call-1');
      expect(await chat.pingCall('call-1')).assertTrue();
      expect(api.paths.join(',')).assertEqual('/chat/conversations/chat-test/calls,/chat/calls/call-1/accept,' +
        '/chat/calls/call-1/signal,/chat/calls/call-1/hangup,/chat/calls/call-1/ping');
      api.failures = 1;
      api.failureStatus = 404;
      api.failureCode = 'not_found';
      expect(await chat.pingCall('call-1')).assertFalse();
      await expectChatError(chat.signalCall('call-1', 'bye', '{}'), 'invalid_call_signal');
      await expectChatError(chat.signalCall('call-1', 'offer', 'x'.repeat(64 * 1024 + 1)), 'invalid_call_signal');
      session.iceServers = [{ urls: [] }];
      session.call.ringSeconds = Number.NaN;
      await expectChatError(chat.startCall(TEST_CONVERSATION), 'invalid_response');
      api.response = null;
      expect(await chat.ringingCall()).assertNull();
    });

    it('validatesCallEvents', 0, (): void => {
      const chat = new ChatService(new ChatTestApiClient(), 0);
      const incoming = '{"type":"call_incoming","muted":false,"call":{"id":"c1","conversationId":"d","callerId":"a",' +
        '"callerName":"甲","calleeId":"b","calleeName":"乙","state":"ringing","ringSeconds":44}}';
      expect(chat.parseEvent(incoming)?.call?.id).assertEqual('c1');
      expect(chat.parseEvent(incoming.replace('"muted":false,', ''))).assertNull();
      expect(chat.parseEvent('{"type":"call_accepted","callId":"c1"}')?.callId).assertEqual('c1');
      expect(chat.parseEvent('{"type":"call_accepted"}')).assertNull();
      expect(chat.parseEvent('{"type":"call_signal","callId":"c1","kind":"offer","data":"{}"}')?.kind).assertEqual('offer');
      expect(chat.parseEvent('{"type":"call_signal","callId":"c1","kind":"offer"}')).assertNull();
      expect(chat.parseEvent('{"type":"call_ended","callId":"c1","result":"missed","durationSeconds":0}')?.result)
        .assertEqual('missed');
      expect(chat.parseEvent('{"type":"call_ended","callId":"c1","result":"missed","durationSeconds":-1}')).assertNull();
    });

    it('validatesPinAndFavoriteEvents', 0, (): void => {
      const chat = new ChatService(new ChatTestApiClient(), 0);
      expect(chat.parseEvent('{"type":"pins_changed","conversationId":"c"}')?.conversationId).assertEqual('c');
      expect(chat.parseEvent('{"type":"pins_changed","conversationId":""}')).assertNull();
      expect(chat.parseEvent('{"type":"favorites_changed","messageId":3,"favorited":false}')?.favorited).assertFalse();
      expect(chat.parseEvent('{"type":"favorites_changed","messageId":0,"favorited":true}')).assertNull();
      expect(chat.parseEvent('{"type":"favorites_changed","messageId":3}')).assertNull();
    });

    it('sendsForEveryoneOnlyWhenRequestedAndValidatesHiddenEvents', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      const chat = new ChatService(api, 0);
      const hideResponse: HideChatMessagesResponse = { conversationId: TEST_CONVERSATION, messageIds: [7] };
      api.response = hideResponse;
      await chat.hideMessages(TEST_CONVERSATION, [7]);
      expect(JSON.stringify(api.postBody)).assertEqual('{"messageIds":[7]}');
      await chat.hideMessages(TEST_CONVERSATION, [7], true);
      expect(JSON.stringify(api.postBody)).assertEqual('{"messageIds":[7],"forEveryone":true}');

      expect(chat.parseEvent('{"type":"messages_hidden","conversationId":"c","messageIds":[7]}')?.forEveryone === undefined)
        .assertTrue();
      expect(chat.parseEvent('{"type":"messages_hidden","conversationId":"c","messageIds":[7],"forEveryone":true}')?.forEveryone)
        .assertTrue();
      expect(chat.parseEvent('{"type":"messages_hidden","conversationId":"c","messageIds":[7],"forEveryone":"yes"}'))
        .assertNull();
    });
  });
}
