import { ChatMessage } from '../models/chatModels';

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
