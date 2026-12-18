import { describe, expect, it } from '@ohos/hypium';
import {
  ActiveNotificationMeta, chatNotificationGroupName, chatNotificationId, ChatNotificationEntry, chatNotificationLabel,
  ChatNotificationTracker, dedupeNotificationKeys, fitNotificationPictureSize, formatChatNotificationText,
  isChatNotificationGroup, matchAllChatNotifications, matchChatNotificationByMessageId,
  matchChatNotificationsForConversation, parseChatNotificationMessageId, shouldAttachNotificationPicture
} from '../main/ets/common/chatNotification';
import { ChatMessage } from '../main/ets/models/chatModels';
import { ChatMessageType } from '../main/ets/models/kinds';
import { MIN_REMINDER_NOTIFICATION_ID } from '../main/ets/common/constants';
import { utf8Length } from '../main/ets/common/jsonFields';
import { buildTargetUri } from '../main/ets/common/notificationTarget';

function chatNotificationEntry(messageId: number): ChatNotificationEntry {
  return { id: chatNotificationId(messageId), label: chatNotificationLabel(messageId), messageId: messageId };
}

function groupedChatNotification(conversationId: string, messageId: number): ActiveNotificationMeta {
  return {
    id: chatNotificationId(messageId), label: chatNotificationLabel(messageId),
    groupName: chatNotificationGroupName(conversationId), wantUri: ''
  };
}

export default function chatNotificationTest(): void {
  describe('ChatNotification', () => {
    it('recallsOnlyOnePublishedMessageAndSuppressesLatePublications', 0, (): void => {
      const tracker = new ChatNotificationTracker();
      const revision = tracker.getClearRevision('room');
      tracker.recordPublished('room', chatNotificationEntry(2));
      tracker.recordPublished('room', chatNotificationEntry(3));
      expect(tracker.consumeMessage('room', 3)?.label).assertEqual('chat:3');
      expect(tracker.consumeMessage('room', 3)).assertNull();
      expect(tracker.consumeMessage('room', 4)).assertNull();
      expect(tracker.shouldSuppress('room', 4, revision)).assertTrue();
      expect(tracker.recordPublished('room', chatNotificationEntry(4), revision)).assertFalse();
      expect(tracker.shouldSuppress('other', 4)).assertFalse();
      expect(tracker.shouldSuppress('room', 2, revision)).assertFalse();
      expect(tracker.consumeConversation('room')[0].messageId).assertEqual(2);
      tracker.consumeConversation('room', 4);
      expect(tracker.shouldSuppress('room', 4)).assertTrue();
      tracker.reset();
      expect(tracker.shouldSuppress('room', 4)).assertFalse();
    });

    it('matchesOnlyTheExactMessageInItsConversation', 0, (): void => {
      const match = groupedChatNotification('a', 8);
      const legacy: ActiveNotificationMeta = {
        id: 0, label: 'chat:8', groupName: '', wantUri: buildTargetUri({ kind: 'chat', id: 'a' })
      };
      const active = [match, match, groupedChatNotification('b', 8), groupedChatNotification('a', 7), legacy];
      const keys = matchChatNotificationByMessageId(active, 'a', 8);
      expect(keys.length).assertEqual(2);
      expect(keys[0].label).assertEqual('chat:8');
      expect(keys[1].id).assertEqual(0);
      expect(matchChatNotificationByMessageId(active, 'b', 7).length).assertEqual(0);
      expect(matchChatNotificationByMessageId(active, 'a', 0).length).assertEqual(0);
    });

    it('fitsPicturesWithoutEnlargingSmallImages', 0, (): void => {
      expect(fitNotificationPictureSize(1000, 500).width).assertEqual(360);
      expect(fitNotificationPictureSize(1000, 500).height).assertEqual(180);
      expect(fitNotificationPictureSize(200, 400, 100).width).assertEqual(50);
      expect(fitNotificationPictureSize(32, 24).width).assertEqual(32);
      expect(fitNotificationPictureSize(1, 5000).width).assertEqual(1);
      expect(fitNotificationPictureSize(0, 0).height).assertEqual(1);
    });

    it('requiresAnAvailableImageAttachment', 0, (): void => {
      const message: ChatMessage = {
        id: 4, conversationId: 'a', senderId: 'sender', senderName: '用户', msgType: ChatMessageType.IMAGE,
        content: 'photo.png', replyToId: null, replyTo: null, clientMsgId: null,
        createdAt: '2026-12-14T00:00:00Z', recalledAt: null, recalledBy: null
      };
      expect(shouldAttachNotificationPicture(message)).assertFalse();
      message.attachment = {
        id: 'photo', name: 'photo.png', size: 30, mime: 'image/png', sha256: 'a'.repeat(64), available: false
      };
      expect(shouldAttachNotificationPicture(message)).assertFalse();
      message.attachment.available = true;
      expect(shouldAttachNotificationPicture(message)).assertTrue();
      expect(shouldAttachNotificationPicture(message, true)).assertTrue();
      expect(shouldAttachNotificationPicture(message, false)).assertFalse();
      message.msgType = ChatMessageType.FILE;
      expect(shouldAttachNotificationPicture(message)).assertFalse();
    });

    it('hidesChatMessageContentByDefaultAndKeepsMissedCallText', 0, (): void => {
      const textMsg: ChatMessage = {
        id: 5, conversationId: 'a', senderId: 's', senderName: '甲', msgType: ChatMessageType.TEXT,
        content: '机密\n正文', replyToId: null, replyTo: null, clientMsgId: null,
        createdAt: '2026-12-16T00:00:00Z', recalledAt: null, recalledBy: null
      };
      expect(formatChatNotificationText(textMsg, false)).assertEqual('发来新消息');
      expect(formatChatNotificationText(textMsg, true)).assertEqual('机密 正文');

      textMsg.msgType = ChatMessageType.IMAGE;
      expect(formatChatNotificationText(textMsg, false)).assertEqual('发来新消息');
      expect(formatChatNotificationText(textMsg, true)).assertEqual('[图片]');

      textMsg.msgType = ChatMessageType.FILE;
      textMsg.attachment = {
        id: 'f1', name: '周报.pdf', size: 12, mime: 'application/pdf', sha256: 'a'.repeat(64), available: true
      };
      expect(formatChatNotificationText(textMsg, false)).assertEqual('发来新消息');
      expect(formatChatNotificationText(textMsg, true)).assertEqual('[文件] 周报.pdf');

      textMsg.msgType = ChatMessageType.CALL;
      expect(formatChatNotificationText(textMsg, false)).assertEqual('未接来电');
      expect(formatChatNotificationText(textMsg, true)).assertEqual('未接来电');
    });

    it('reservesPositiveIdsBelowTheReminderRange', 0, () => {
      const maxChatId = MIN_REMINDER_NOTIFICATION_ID - 1;
      expect(chatNotificationId(1)).assertEqual(1);
      expect(chatNotificationId(maxChatId)).assertEqual(maxChatId);
      expect(chatNotificationId(MIN_REMINDER_NOTIFICATION_ID)).assertEqual(1);
      expect(chatNotificationId(MIN_REMINDER_NOTIFICATION_ID * 2) > 0).assertTrue();
      expect(chatNotificationId(Number.MAX_SAFE_INTEGER) <= maxChatId).assertTrue();
      expect(chatNotificationId(0)).assertEqual(1);
      expect(chatNotificationId(-1)).assertEqual(1);
    });

    it('roundTripsOnlyCanonicalPositiveMessageLabels', 0, () => {
      expect(chatNotificationLabel(123)).assertEqual('chat:123');
      expect(parseChatNotificationMessageId(chatNotificationLabel(Number.MAX_SAFE_INTEGER)))
        .assertEqual(Number.MAX_SAFE_INTEGER);
      const invalidLabels: string[] = [
        '', 'task:1', 'recurring:1', 'chat:', 'chat:0', 'chat:-1', 'chat:+1', 'chat:01', 'chat:1.5',
        'chat:1e2', 'chat: 1', 'chat:1 ', 'chat:1\n', 'chat:9007199254740992'
      ];
      for (const label of invalidLabels) {
        expect(parseChatNotificationMessageId(label)).assertNull();
      }
      expect(parseChatNotificationMessageId()).assertNull();
    });

    it('keepsGroupNamesWithinTheUtf8ByteLimit', 0, () => {
      expect(chatNotificationGroupName('public-lobby')).assertEqual('chat:public-lobby');
      const boundaryId = '群'.repeat(63) + '😀'.repeat(2);
      const boundaryGroup = chatNotificationGroupName(boundaryId);
      expect(boundaryGroup).assertEqual('chat:' + boundaryId);
      expect(utf8Length(boundaryGroup)).assertEqual(202);
      const longId = boundaryId + 'a';
      const hashedGroup = chatNotificationGroupName(longId);
      expect(hashedGroup.startsWith('chat:h:')).assertTrue();
      expect(utf8Length(hashedGroup) <= 202).assertTrue();
      expect(chatNotificationGroupName(longId)).assertEqual(hashedGroup);
      expect(chatNotificationGroupName(boundaryId + 'b') === hashedGroup).assertFalse();
      expect(isChatNotificationGroup(hashedGroup)).assertTrue();
      expect(isChatNotificationGroup('task:12')).assertFalse();
      expect(isChatNotificationGroup()).assertFalse();
      expect(matchChatNotificationsForConversation([groupedChatNotification(longId, 123)], longId).length)
        .assertEqual(1);
    });

    it('clearsOnlyTheSelectedConversationWithLegacyWantUriFallback', 0, () => {
      const conversationId = '群 &/名';
      const selected = groupedChatNotification(conversationId, 1);
      const other = groupedChatNotification('another', MIN_REMINDER_NOTIFICATION_ID);
      const legacy: ActiveNotificationMeta = {
        id: 0, label: 'chat:200000', groupName: '', wantUri: buildTargetUri({ kind: 'chat', id: conversationId })
      };
      other.wantUri = legacy.wantUri;
      const legacyOther: ActiveNotificationMeta = {
        id: 2, label: 'chat:2', groupName: '', wantUri: buildTargetUri({ kind: 'chat', id: 'another' })
      };
      const missingLegacyLabel: ActiveNotificationMeta = { id: 3, label: '', groupName: '', wantUri: legacy.wantUri };
      const task: ActiveNotificationMeta = {
        id: MIN_REMINDER_NOTIFICATION_ID, label: '', groupName: '', wantUri: buildTargetUri({ kind: 'task', id: conversationId })
      };
      const recurring: ActiveNotificationMeta = {
        id: MIN_REMINDER_NOTIFICATION_ID + 1, label: '', groupName: '',
        wantUri: buildTargetUri({ kind: 'recurring', id: conversationId })
      };
      const reservedReminderId: ActiveNotificationMeta = {
        id: MIN_REMINDER_NOTIFICATION_ID + 2, label: selected.label, groupName: selected.groupName, wantUri: legacy.wantUri
      };
      const active: ActiveNotificationMeta[] = [
        selected, other, legacy, legacy, legacyOther, missingLegacyLabel, task, recurring, reservedReminderId
      ];
      const matches = matchChatNotificationsForConversation(active, conversationId);
      expect(matches.length).assertEqual(2);
      expect(matches[0].label).assertEqual(selected.label);
      expect(matches[1].id).assertEqual(0);
      expect(matches[1].label).assertEqual(legacy.label);
      expect(other.id).assertEqual(selected.id);
      const all = matchAllChatNotifications(active);
      expect(all.length).assertEqual(4);
      expect(all[1].label).assertEqual(other.label);
      expect(all[2].label).assertEqual(legacy.label);
      expect(all[3].label).assertEqual(legacyOther.label);
      expect(dedupeNotificationKeys([selected, other, selected, legacy]).length).assertEqual(3);
    });

    it('includesTheReadBoundaryAndKeepsUnreadOrUnidentifiableMessages', 0, () => {
      const unread = groupedChatNotification('room', 11);
      const boundary = groupedChatNotification('room', 10);
      const legacy: ActiveNotificationMeta = {
        id: 9, label: 'chat:9', groupName: '', wantUri: buildTargetUri({ kind: 'chat', id: 'room' })
      };
      const missingLabel: ActiveNotificationMeta = { id: 8, label: '', groupName: boundary.groupName, wantUri: '' };
      const active = [unread, boundary, legacy, missingLabel, groupedChatNotification('different-room', 1)];
      const matches = matchChatNotificationsForConversation(active, 'room', 10);
      expect(matches.length).assertEqual(2);
      expect(matches[0].label).assertEqual(boundary.label);
      expect(matches[1].label).assertEqual(legacy.label);
      expect(matchChatNotificationsForConversation(active, 'room', 0).length).assertEqual(0);
      expect(matchChatNotificationsForConversation(active, 'room').length).assertEqual(4);
    });

    it('suppressesPublishingOnlyForTheActiveConversation', 0, () => {
      const tracker = new ChatNotificationTracker();
      tracker.setActiveConversation('room');
      expect(tracker.getActiveConversationId()).assertEqual('room');
      expect(tracker.shouldSuppress('', 1)).assertTrue();
      expect(tracker.shouldSuppress('room', 1)).assertTrue();
      expect(tracker.recordPublished('room', chatNotificationEntry(1))).assertFalse();
      expect(tracker.recordPublished('other', chatNotificationEntry(2))).assertTrue();
      tracker.setActiveConversation(null);
      expect(tracker.getActiveConversationId()).assertEqual('');
      expect(tracker.shouldSuppress('room', 1)).assertFalse();
      expect(tracker.consumeConversation('room').length).assertEqual(0);
      expect(tracker.consumeConversation('other').length).assertEqual(1);
    });

    it('rejectsAnInFlightPublicationAfterViewingAndLeavingAConversation', 0, () => {
      const tracker = new ChatNotificationTracker();
      const revision = tracker.getClearRevision('room');
      const otherRevision = tracker.getClearRevision('other');
      expect(tracker.shouldSuppress('room', 5, revision)).assertFalse();
      expect(tracker.recordPublished('room', chatNotificationEntry(4), revision)).assertTrue();
      tracker.setActiveConversation('room');
      const cleared = tracker.consumeConversation('room');
      expect(cleared.length).assertEqual(1);
      expect(cleared[0].messageId).assertEqual(4);
      tracker.setActiveConversation(null);
      // Runtime cancels the system notification when recording the completed publication fails.
      expect(tracker.recordPublished('room', chatNotificationEntry(5), revision)).assertFalse();
      expect(tracker.consumeConversation('room').length).assertEqual(0);
      expect(tracker.recordPublished('other', chatNotificationEntry(6), otherRevision)).assertTrue();
      expect(tracker.recordPublished('room', chatNotificationEntry(7), tracker.getClearRevision('room'))).assertTrue();
    });

    it('advancesReadWatermarksMonotonicallyWithoutInvalidatingNewerPublications', 0, () => {
      const tracker = new ChatNotificationTracker();
      const revision = tracker.getClearRevision('room');
      tracker.recordPublished('room', chatNotificationEntry(10), revision);
      tracker.recordPublished('room', chatNotificationEntry(12), revision);
      const cleared = tracker.consumeConversation('room', 10);
      expect(cleared.length).assertEqual(1);
      expect(cleared[0].messageId).assertEqual(10);
      expect(tracker.getClearRevision('room')).assertEqual(revision);
      expect(tracker.recordPublished('room', chatNotificationEntry(10), revision)).assertFalse();
      expect(tracker.recordPublished('room', chatNotificationEntry(13), revision)).assertTrue();
      expect(tracker.consumeConversation('room', 9).length).assertEqual(0);
      expect(tracker.getReadWatermark('room')).assertEqual(10);
      expect(tracker.getReadWatermark('other')).assertEqual(0);
      expect(tracker.consumeConversation('room', 12)[0].messageId).assertEqual(12);
      expect(tracker.consumeConversation('room')[0].messageId).assertEqual(13);
    });

    it('invalidatesInFlightPublicationsAndResetsAccountState', 0, () => {
      const tracker = new ChatNotificationTracker();
      const unreadRevision = tracker.getClearRevision('untracked');
      tracker.consumeConversation('room', 1);
      tracker.recordPublished('room', chatNotificationEntry(2));
      tracker.recordPublished('other', chatNotificationEntry(3));
      tracker.setActiveConversation('room');
      const roomRevision = tracker.getClearRevision('room');
      expect(tracker.consumeAll().length).assertEqual(2);
      expect(tracker.getClearRevision('room')).assertEqual(roomRevision + 1);
      expect(tracker.shouldSuppress('untracked', 4, unreadRevision)).assertTrue();
      expect(tracker.consumeAll().length).assertEqual(0);
      const revisionBeforeReset = tracker.getClearRevision('room');
      tracker.reset();
      expect(tracker.getActiveConversationId()).assertEqual('');
      expect(tracker.getReadWatermark('room')).assertEqual(0);
      expect(tracker.shouldSuppress('room', 1)).assertFalse();
      expect(tracker.shouldSuppress('room', 1, revisionBeforeReset)).assertTrue();
    });
  });
}
