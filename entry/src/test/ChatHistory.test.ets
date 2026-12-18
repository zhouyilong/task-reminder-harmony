import { describe, expect, it } from '@ohos/hypium';
import {
  addPendingChatMessage, applyChatRecall, canDeleteChatMessageForEveryone, ChatRecall, ChatVisibility,
  failedPendingChatMessages, mergeChatMessages, removeDeliveredPendingChat, removePendingChatById, setPendingChatStatus,
  updatePendingChatAttachment, updatePendingChatUploadProgress
} from '../main/ets/common/chatHistory';
import {
  ChatConversationSummary, ChatMessage, ChatUploadedFile, PendingChatAttachment, PendingChatMessage, UploadProgressSnapshot
} from '../main/ets/models/chatModels';
import { ChatConversationKind, ChatMemberRole, ChatMessageType } from '../main/ets/models/kinds';

function message(id: number, content: string = ''): ChatMessage {
  return {
    id: id, conversationId: 'public-lobby', senderId: null, senderName: '', msgType: 'text',
    content: content, replyToId: null, replyTo: null, clientMsgId: null,
    createdAt: '2026-12-08T12:00:00Z', recalledAt: null, recalledBy: null
  };
}

function pendingMessage(clientMsgId: string, conversationId: string = 'public-lobby'): PendingChatMessage {
  return {
    clientMsgId: clientMsgId, conversationId: conversationId, content: '回复', msgType: 'text', attachment: null, replyToId: 21, replyTo: null,
    createdAt: '2026-12-08T12:00:00Z', status: 'sending', errorMessage: ''
  };
}

export default function chatHistoryTest(): void {
  describe('ChatHistory', () => {
    it('keepsTheIdAndReplyWhenRetryingPendingMessages', 0, (): void => {
      const first = pendingMessage('first');
      const original = addPendingChatMessage([], first);
      const queue = addPendingChatMessage(original, pendingMessage('second'));
      expect(addPendingChatMessage(queue, first).length).assertEqual(2);
      const failed = setPendingChatStatus(queue, 'first', 'failed', '连接中断');
      expect(queue[0].status).assertEqual('sending');
      expect(failed[0].errorMessage).assertEqual('连接中断');
      expect(failedPendingChatMessages(failed).length).assertEqual(1);
      expect(failedPendingChatMessages(failed)[0].clientMsgId).assertEqual('first');
      const retry = setPendingChatStatus(failed, 'first', 'sending');
      expect(retry[0].clientMsgId).assertEqual('first');
      expect(retry[0].replyToId).assertEqual(21);
      expect(retry[0].createdAt).assertEqual(first.createdAt);
      expect(retry[0].errorMessage).assertEqual('');
      expect(failedPendingChatMessages(retry).length).assertEqual(0);
    });

    it('tracksQueuedUploadsImmutablyAndResetsUnfinishedRetries', 0, (): void => {
      const pending = pendingMessage('photo');
      pending.msgType = 'image';
      pending.attachment = {
        kind: 'image', name: '照片.png', size: 190, localPath: '/sandbox/image', sha256: 'a'.repeat(64), uploaded: null
      };
      const queued = setPendingChatStatus([pending, pendingMessage('text')], 'photo', 'queued');
      expect(queued[0].status).assertEqual('queued');
      expect(queued[0].attachment?.uploadPhase).assertEqual('queued');
      expect(queued[0].attachment?.uploadedBytes).assertEqual(0);
      expect(queued[0].attachment?.uploadTotalBytes).assertEqual(190);
      const sending = setPendingChatStatus(queued, 'photo', 'sending');
      expect(sending[0].status).assertEqual('sending');
      expect(sending[0].attachment?.uploadPhase).assertEqual('uploading');
      const snapshot: UploadProgressSnapshot = { progress: 50, transferredBytes: 100, totalBytes: 200 };
      const uploading = updatePendingChatUploadProgress(sending, 'photo', snapshot);
      expect(sending[0].attachment?.uploadProgress === undefined).assertTrue();
      expect(uploading[0].attachment?.uploadProgress).assertEqual(50);
      expect(uploading[0].attachment?.uploadedBytes).assertEqual(100);
      expect(uploading[0].attachment?.uploadTotalBytes).assertEqual(200);
      expect(uploading[1] === sending[1]).assertTrue();
      expect(updatePendingChatUploadProgress(uploading, 'photo', snapshot) === uploading).assertTrue();
      const moreBytes: UploadProgressSnapshot = { progress: 50, transferredBytes: 101, totalBytes: 200 };
      const advanced = updatePendingChatUploadProgress(uploading, 'photo', moreBytes);
      expect(advanced[0].attachment?.uploadedBytes).assertEqual(101);
      expect(uploading[0].attachment?.uploadedBytes).assertEqual(100);
      expect(updatePendingChatUploadProgress(uploading, 'missing', snapshot) === uploading).assertTrue();
      expect(updatePendingChatUploadProgress(uploading, 'text', snapshot) === uploading).assertTrue();
      const complete: UploadProgressSnapshot = { progress: 100, transferredBytes: 200, totalBytes: 200 };
      const confirming = updatePendingChatUploadProgress(uploading, 'photo', complete);
      expect(confirming[0].attachment?.uploadPhase).assertEqual('confirming');
      const override = updatePendingChatUploadProgress(confirming, 'photo', complete, 'uploading');
      expect(override[0].attachment?.uploadPhase).assertEqual('uploading');
      const failed = setPendingChatStatus(confirming, 'photo', 'failed', '连接中断');
      expect(failed[0].attachment === confirming[0].attachment).assertTrue();
      const retry = setPendingChatStatus(failed, 'photo', 'queued');
      expect(retry[0].errorMessage).assertEqual('');
      expect(retry[0].attachment?.uploadPhase).assertEqual('queued');
      expect(retry[0].attachment?.uploadProgress === undefined).assertTrue();
      expect(retry[0].attachment?.uploadedBytes).assertEqual(0);
      expect(retry[0].attachment?.uploadTotalBytes).assertEqual(190);
    });

    it('preservesUploadedAttachmentsAndTheMessageIdDuringRetry', 0, (): void => {
      const pending = pendingMessage('file-message');
      pending.msgType = 'file';
      const sha256 = 'a'.repeat(64);
      const attachment: PendingChatAttachment = {
        kind: 'file', name: '报告.zip', size: 7, localPath: '/sandbox/file', sha256: sha256, uploaded: null
      };
      pending.attachment = attachment;
      const uploaded: ChatUploadedFile = {
        id: 'file-id', name: attachment.name, size: attachment.size, mime: 'application/octet-stream',
        kind: 'file', sha256: sha256, deduplicated: true
      };
      const finished: PendingChatAttachment = {
        kind: 'file', name: attachment.name, size: attachment.size, localPath: attachment.localPath,
        sha256: sha256, uploaded: uploaded
      };
      const queue = addPendingChatMessage([], pending);
      const cached = updatePendingChatAttachment(queue, 'file-message', finished);
      expect(queue[0].attachment?.uploaded).assertNull();
      expect(cached[0].status).assertEqual('sending');
      const failed = setPendingChatStatus(cached, 'file-message', 'failed', '消息发送失败');
      expect(failed[0].attachment?.uploaded === uploaded).assertTrue();
      const queued = setPendingChatStatus(failed, 'file-message', 'queued');
      expect(queued[0].attachment?.uploadPhase).assertEqual('uploaded');
      const retry = setPendingChatStatus(queued, 'file-message', 'sending');
      expect(retry[0].attachment?.uploadPhase).assertEqual('uploaded');
      expect(retry[0].attachment?.uploadProgress).assertEqual(100);
      expect(retry[0].attachment?.uploadedBytes).assertEqual(7);
      expect(retry[0].attachment?.uploadTotalBytes).assertEqual(7);
      const late: UploadProgressSnapshot = { progress: 20, transferredBytes: 2, totalBytes: 10 };
      expect(updatePendingChatUploadProgress(retry, 'file-message', late) === retry).assertTrue();
      expect(retry[0].attachment?.uploaded?.id).assertEqual('file-id');
      expect(retry[0].attachment?.localPath).assertEqual('/sandbox/file');
      expect(retry[0].msgType).assertEqual('file');
      expect(retry[0].clientMsgId).assertEqual('file-message');
      expect(updatePendingChatAttachment(queue, 'missing', finished) === queue).assertTrue();
    });

    it('clearsTheAttachmentAndTheContentOfReferencesOnRecall', 0, (): void => {
      const original = message(31, '报告.jpg');
      original.msgType = 'image';
      original.attachment = {
        id: 'file-id', name: original.content, size: 31, mime: 'image/jpeg',
        sha256: 'a'.repeat(64), available: true
      };
      const reply = message(32, '收到');
      reply.replyToId = 31;
      reply.replyTo = { id: 31, senderId: null, senderName: '用户', content: '[图片]', recalled: false };
      const recall: ChatRecall = { recalledAt: '2026-12-08T12:01:00Z', recalledBy: 'user' };
      const recalled = applyChatRecall(original, recall);
      const updatedReply = applyChatRecall(reply, undefined, true);
      expect(recalled.content).assertEqual('');
      expect(recalled.attachment).assertNull();
      expect(recalled.recalledBy).assertEqual('user');
      expect(original.attachment?.id).assertEqual('file-id');
      expect(updatedReply.replyTo?.recalled).assertTrue();
      expect(updatedReply.replyTo?.content).assertEqual('');
      expect(updatedReply.content).assertEqual('收到');
      expect(reply.replyTo?.recalled).assertFalse();
    });

    it('removesOnlyTheMatchingReceiptFromItsConversation', 0, (): void => {
      const queue: PendingChatMessage[] = [pendingMessage('same'), pendingMessage('same', 'other')];
      const delivered = message(22);
      expect(removeDeliveredPendingChat(queue, delivered).length).assertEqual(2);
      delivered.clientMsgId = 'same';
      const remaining = removeDeliveredPendingChat(queue, delivered);
      expect(remaining.length).assertEqual(1);
      expect(remaining[0].conversationId).assertEqual('other');
      expect(removeDeliveredPendingChat(remaining, delivered).length).assertEqual(1);
      expect(removePendingChatById(remaining, 'same').length).assertEqual(0);
    });

    it('mergesOutOfOrderPagesAndKeepsTheNewestTwoHundred', 0, () => {
      const history: ChatMessage[] = [];
      for (let id = 2; id <= 201; id++) {
        history.push(message(id));
      }
      const merged = mergeChatMessages(history, [message(202), message(1), message(201, 'updated')], 200);
      expect(merged.length).assertEqual(200);
      expect(merged[0].id).assertEqual(3);
      expect(merged[198].content).assertEqual('updated');
      expect(merged[199].id).assertEqual(202);
      const older = mergeChatMessages(merged, [message(2), message(1)], 0);
      expect(older.length).assertEqual(202);
      expect(older[0].id).assertEqual(1);
      expect(older[201].id).assertEqual(202);
    });

    it('retainsHiddenIdsAndDoesNotRollBackTheClearCutoff', 0, () => {
      const visibility = new ChatVisibility();
      visibility.hide([3, 8], 0);
      expect(visibility.isVisible(3)).assertFalse();
      expect(visibility.isVisible(4)).assertTrue();
      visibility.hide([], 5);
      visibility.hide([2, 8], 3);
      expect(visibility.clearedBeforeId).assertEqual(5);
      expect(visibility.isVisible(4)).assertFalse();
      expect(visibility.isVisible(5)).assertFalse();
      expect(visibility.isVisible(6)).assertTrue();
      expect(visibility.isVisible(8)).assertFalse();
    });

    it('checksDeleteForEveryoneEligibilityAcrossRolesTypesAndTransfer', 0, (): void => {
      const makeConv = (kind: string, myRole: string): ChatConversationSummary => {
        return {
          id: 'c1', kind: kind, name: '会话', ownerId: null, peer: null, memberCount: 2,
          lastMessage: null, lastMessageAt: null, unreadCount: 0, lastReadMsgId: 0, muted: false,
          myRole: myRole, createdAt: '2026-12-08T12:00:00Z'
        };
      };
      const mine = message(10, 'hi');
      mine.senderId = 'u1';
      const others = message(11, 'hello');
      others.senderId = 'u2';

      const direct = makeConv(ChatConversationKind.DIRECT, ChatMemberRole.MEMBER);
      expect(canDeleteChatMessageForEveryone(mine, 'u1', direct)).assertTrue();
      expect(canDeleteChatMessageForEveryone(others, 'u1', direct)).assertFalse();

      const groupOwner = makeConv(ChatConversationKind.GROUP, ChatMemberRole.OWNER);
      expect(canDeleteChatMessageForEveryone(others, 'u1', groupOwner)).assertTrue();

      const groupMember = makeConv(ChatConversationKind.GROUP, ChatMemberRole.MEMBER);
      expect(canDeleteChatMessageForEveryone(others, 'u1', groupMember)).assertFalse();

      const transfer = makeConv(ChatConversationKind.TRANSFER, ChatMemberRole.MEMBER);
      expect(canDeleteChatMessageForEveryone(mine, 'u1', transfer)).assertFalse();

      const sys = message(12, '系统');
      sys.senderId = 'u1';
      sys.msgType = ChatMessageType.SYSTEM;
      expect(canDeleteChatMessageForEveryone(sys, 'u1', groupOwner)).assertFalse();

      const call = message(13, '通话');
      call.senderId = 'u1';
      call.msgType = ChatMessageType.CALL;
      expect(canDeleteChatMessageForEveryone(call, 'u1', groupOwner)).assertFalse();

      const recalled = message(14, '');
      recalled.senderId = 'u1';
      recalled.recalledAt = '2026-12-08T12:01:00Z';
      expect(canDeleteChatMessageForEveryone(recalled, 'u1', groupOwner)).assertFalse();
    });
  });
}
