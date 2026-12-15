import { describe, expect, it } from '@ohos/hypium';
import { callResultText, formatCallDuration, isMissedCallFor, isUnansweredCall } from '../main/ets/common/chatCall';
import { ChatCallRecord, ChatMessage } from '../main/ets/models/chatModels';

function callRecord(result: string, durationSeconds: number = 0): ChatCallRecord {
  return { result: result, durationSeconds: durationSeconds };
}

function callMessage(senderId: string, call: ChatCallRecord | null): ChatMessage {
  return {
    id: 7, conversationId: 'direct', senderId: senderId, senderName: '甲', msgType: 'call', content: '语音通话 未接听',
    replyToId: null, replyTo: null, clientMsgId: null, createdAt: '2026-12-15T00:00:00Z',
    recalledAt: null, recalledBy: null, call: call
  };
}

export default function chatCallTest(): void {
  describe('ChatCall', (): void => {
    it('formatsDurationsLikeTheServer', 0, (): void => {
      expect(formatCallDuration(5)).assertEqual('00:05');
      expect(formatCallDuration(125)).assertEqual('02:05');
      expect(formatCallDuration(3725)).assertEqual('1:02:05');
      expect(formatCallDuration(-3)).assertEqual('00:00');
      expect(formatCallDuration(Number.NaN)).assertEqual('00:00');
    });

    it('describesResultsFromEachSide', 0, (): void => {
      expect(callResultText(callRecord('completed', 125), true, '')).assertEqual('通话时长 02:05');
      expect(callResultText(callRecord('declined'), true, '')).assertEqual('对方已拒绝');
      expect(callResultText(callRecord('declined'), false, '')).assertEqual('已拒绝');
      expect(callResultText(callRecord('cancelled'), true, '')).assertEqual('已取消');
      expect(callResultText(callRecord('cancelled'), false, '')).assertEqual('对方已取消');
      expect(callResultText(callRecord('missed'), true, '')).assertEqual('对方无应答');
      expect(callResultText(callRecord('missed'), false, '')).assertEqual('未接听');
      expect(callResultText(callRecord('future'), false, '')).assertEqual('未接听');
      expect(callResultText(null, false, ' 语音通话 未接听 ')).assertEqual('语音通话 未接听');
      expect(callResultText(undefined, false, '')).assertEqual('语音通话');
    });

    it('treatsOnlyUnansweredCallsAsMissedForTheCallee', 0, (): void => {
      expect(isUnansweredCall(callRecord('missed'))).assertTrue();
      expect(isUnansweredCall(callRecord('cancelled'))).assertTrue();
      expect(isUnansweredCall(callRecord('declined'))).assertFalse();
      expect(isUnansweredCall(callRecord('completed', 3))).assertFalse();
      expect(isUnansweredCall(null)).assertFalse();
      expect(isMissedCallFor(callMessage('caller', callRecord('missed')), 'me')).assertTrue();
      expect(isMissedCallFor(callMessage('me', callRecord('missed')), 'me')).assertFalse();
      expect(isMissedCallFor(callMessage('caller', callRecord('completed', 9)), 'me')).assertFalse();
      expect(isMissedCallFor(callMessage('caller', null), 'me')).assertFalse();
      const text = callMessage('caller', callRecord('missed'));
      text.msgType = 'text';
      expect(isMissedCallFor(text, 'me')).assertFalse();
    });
  });
}
