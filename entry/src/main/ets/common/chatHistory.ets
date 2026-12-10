import { ChatMessage, PendingChatMessage, PendingChatStatus } from '../models/chatModels';

export class ChatVisibility {
  private cutoff = 0;
  private readonly hiddenIds = new Set<number>();

  get clearedBeforeId(): number {
    return this.cutoff;
  }

  hide(ids: number[], clearedBeforeId: number): void {
    if (clearedBeforeId > this.cutoff) {
      this.cutoff = clearedBeforeId;
      for (const id of this.hiddenIds) {
        if (id <= this.cutoff) {
          this.hiddenIds.delete(id);
        }
      }
    }
    for (const id of ids) {
      if (id > this.cutoff) {
        this.hiddenIds.add(id);
      }
    }
  }

  isVisible(id: number): boolean {
    return id > this.cutoff && !this.hiddenIds.has(id);
  }
}

export function mergeChatMessages(current: ChatMessage[], incoming: ChatMessage[], limit: number): ChatMessage[] {
  const byId = new Map<number, ChatMessage>();
  for (const message of current) {
    byId.set(message.id, message);
  }
  for (const message of incoming) {
    byId.set(message.id, message);
  }
  const ordered = Array.from(byId.values()).sort((left: ChatMessage, right: ChatMessage): number => left.id - right.id);
  return limit > 0 && ordered.length > limit ? ordered.slice(-limit) : ordered;
}

export function addPendingChatMessage(queue: PendingChatMessage[], message: PendingChatMessage): PendingChatMessage[] {
  return queue.some((item: PendingChatMessage): boolean => item.clientMsgId === message.clientMsgId) ?
    queue : queue.concat([message]);
}

export function setPendingChatStatus(queue: PendingChatMessage[], clientMsgId: string,
  status: PendingChatStatus, errorMessage: string = ''): PendingChatMessage[] {
  const index = queue.findIndex((item: PendingChatMessage): boolean => item.clientMsgId === clientMsgId);
  if (index < 0) {
    return queue;
  }
  const item = queue[index];
  const updated: PendingChatMessage = {
    clientMsgId: item.clientMsgId,
    conversationId: item.conversationId,
    content: item.content,
    replyToId: item.replyToId,
    replyTo: item.replyTo,
    createdAt: item.createdAt,
    status: status,
    errorMessage: status === 'sending' ? '' : errorMessage
  };
  const next = queue.slice();
  next[index] = updated;
  return next;
}

export function removePendingChatById(queue: PendingChatMessage[], clientMsgId: string): PendingChatMessage[] {
  const updated = queue.filter((message: PendingChatMessage): boolean => message.clientMsgId !== clientMsgId);
  return updated.length === queue.length ? queue : updated;
}

export function removeDeliveredPendingChat(queue: PendingChatMessage[], delivered: ChatMessage): PendingChatMessage[] {
  const id = delivered.clientMsgId;
  if (id === null) {
    return queue;
  }
  const updated = queue.filter((message: PendingChatMessage): boolean =>
    message.clientMsgId !== id || message.conversationId !== delivered.conversationId);
  return updated.length === queue.length ? queue : updated;
}

export function failedPendingChatMessages(queue: PendingChatMessage[]): PendingChatMessage[] {
  return queue.filter((message: PendingChatMessage): boolean => message.status === 'failed');
}
