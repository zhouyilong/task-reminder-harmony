import { describe, expect, it } from '@ohos/hypium';
import { ChatVisibility, mergeChatMessages } from '../main/ets/common/chatHistory';
import { ChatMessage } from '../main/ets/models/chatModels';

function message(id: number, content: string = ''): ChatMessage {
  return {
    id: id, conversationId: 'public-lobby', senderId: null, senderName: '', msgType: 'text',
    content: content, replyToId: null, replyTo: null, clientMsgId: null,
    createdAt: '2026-12-08T12:00:00Z', recalledAt: null, recalledBy: null
  };
}

export default function chatHistoryTest(): void {
  describe('ChatHistory', () => {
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
  });
}
