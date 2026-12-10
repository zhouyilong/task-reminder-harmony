import { describe, expect, it } from '@ohos/hypium';
import { ChatEventPayload, ChatMessage, ChatMessagePage, SendChatMessageRequest } from '../main/ets/models/chatModels';
import { ChatService } from '../main/ets/services/chat/ChatService';
import { ApiClient, ApiError } from '../main/ets/services/http/ApiClient';

const TEST_CONVERSATION = 'chat-test';

function chatServiceMessage(id: number, clientMsgId: string | null = null): ChatMessage {
  return {
    id: id, conversationId: TEST_CONVERSATION, senderId: 'user', senderName: '用户', msgType: 'text', content: '消息',
    replyToId: null, replyTo: null, clientMsgId: clientMsgId, createdAt: '2027-01-01T00:00:00Z',
    recalledAt: null, recalledBy: null
  };
}

class ChatTestApiClient extends ApiClient {
  readonly paths: string[] = [];
  readonly sentIds: string[] = [];
  response: Object = [];
  failures = 0;
  failureCode = 'network_error';
  resetOnFailure = false;

  async getJson<T>(path: string): Promise<T> {
    this.paths.push(path);
    return this.takeResponse<T>();
  }

  async postJson<T>(path: string, body?: Object): Promise<T> {
    this.paths.push(path);
    if (body !== undefined && path.endsWith('/messages')) {
      this.sentIds.push((body as SendChatMessageRequest).clientMsgId ?? '');
    }
    return this.takeResponse<T>();
  }

  private takeResponse<T>(): T {
    if (this.failures > 0) {
      this.failures--;
      if (this.resetOnFailure) {
        this.resetSession();
      }
      throw new ApiError(0, this.failureCode, '请求失败');
    }
    return this.response as T;
  }
}

export default function chatServiceTest(): void {
  describe('ChatService', (): void => {
    it('keepsTheClientIdAcrossTwoSendRetries', 0, async (): Promise<void> => {
      const api = new ChatTestApiClient();
      api.failures = 2;
      api.response = chatServiceMessage(1, 'pending-id');
      const request: SendChatMessageRequest = { content: '消息', clientMsgId: 'pending-id', replyToId: null };
      const sent = await new ChatService(api, 0).sendMessage(TEST_CONVERSATION, request);
      expect(sent.id).assertEqual(1);
      expect(api.sentIds.join(',')).assertEqual('pending-id,pending-id,pending-id');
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
  });
}
