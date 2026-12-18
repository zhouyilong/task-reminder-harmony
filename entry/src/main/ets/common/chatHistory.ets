import {
  ChatConversationSummary, ChatMessage, ChatReplyPreview, ChatUploadPhase, PendingChatAttachment, PendingChatMessage,
  PendingChatStatus, UploadProgressSnapshot
} from '../models/chatModels';
import { ChatConversationKind, ChatMemberRole, isOrdinaryChatMessageType } from '../models/kinds';

export interface ChatRecall {
  recalledAt: string;
  recalledBy: string | null;
}

export function canDeleteChatMessageForEveryone(message: ChatMessage, currentUserId: string,
  conversation: ChatConversationSummary | null): boolean {
  if (conversation === null || conversation.kind === ChatConversationKind.TRANSFER || message.recalledAt !== null) {
    return false;
  }
  if (!isOrdinaryChatMessageType(message.msgType)) {
    return false;
  }
  if (message.senderId !== null && message.senderId === currentUserId) {
    return true;
  }
  return conversation.kind === ChatConversationKind.GROUP && conversation.myRole === ChatMemberRole.OWNER;
}

export function recallChatReply(reply: ChatReplyPreview): ChatReplyPreview {
  return {
    id: reply.id, senderId: reply.senderId, senderName: reply.senderName, content: '', recalled: true
  };
}

export function applyChatRecall(message: ChatMessage, recall?: ChatRecall, replyRecalled: boolean = false): ChatMessage {
  if (recall === undefined && (!replyRecalled || message.replyTo === null || (message.replyTo.recalled && message.replyTo.content.length === 0))) {
    return message;
  }
  return {
    id: message.id,
    conversationId: message.conversationId,
    senderId: message.senderId,
    senderName: message.senderName,
    msgType: message.msgType,
    content: recall === undefined ? message.content : '',
    attachment: recall === undefined ? message.attachment : null,
    replyToId: message.replyToId,
    replyTo: replyRecalled && message.replyTo !== null ? recallChatReply(message.replyTo) : message.replyTo,
    clientMsgId: message.clientMsgId,
    createdAt: message.createdAt,
    recalledAt: recall?.recalledAt ?? message.recalledAt,
    recalledBy: recall === undefined ? message.recalledBy : recall.recalledBy
  };
}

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
  let attachment = queue[index].attachment;
  if (status !== 'failed' && attachment !== null) {
    const phase: ChatUploadPhase = status === 'queued' ? 'queued' : 'uploading';
    attachment = attachment.uploaded !== null ?
      withUploadProgress(attachment, 'uploaded', attachment.size, attachment.size, 100) :
      withUploadProgress(attachment, phase, 0, attachment.size, undefined);
  }
  return replacePendingChatMessage(queue, index, attachment, status, status === 'failed' ? errorMessage : '');
}

function withUploadProgress(attachment: PendingChatAttachment, phase: ChatUploadPhase, transferred: number,
  total: number, progress: number | undefined): PendingChatAttachment {
  return {
    kind: attachment.kind, name: attachment.name, size: attachment.size, localPath: attachment.localPath,
    sha256: attachment.sha256, uploaded: attachment.uploaded, uploadPhase: phase,
    uploadedBytes: transferred, uploadTotalBytes: total, uploadProgress: progress
  };
}

export function updatePendingChatUploadProgress(queue: PendingChatMessage[], clientMsgId: string,
  snapshot: UploadProgressSnapshot, phase?: ChatUploadPhase): PendingChatMessage[] {
  const index = queue.findIndex((item: PendingChatMessage): boolean => item.clientMsgId === clientMsgId);
  if (index < 0) {
    return queue;
  }
  const item = queue[index];
  const attachment = item.attachment;
  if (attachment === null || attachment.uploaded !== null) {
    return queue;
  }
  const nextPhase = phase ?? (snapshot.progress >= 100 ? 'confirming' : 'uploading');
  if (attachment.uploadPhase === nextPhase && attachment.uploadProgress === snapshot.progress &&
    attachment.uploadedBytes === snapshot.transferredBytes && attachment.uploadTotalBytes === snapshot.totalBytes) {
    return queue;
  }
  const updated = withUploadProgress(attachment, nextPhase, snapshot.transferredBytes, snapshot.totalBytes,
    snapshot.progress);
  return replacePendingChatMessage(queue, index, updated, item.status, item.errorMessage);
}

export function updatePendingChatAttachment(queue: PendingChatMessage[], clientMsgId: string,
  attachment: PendingChatAttachment): PendingChatMessage[] {
  const index = queue.findIndex((item: PendingChatMessage): boolean => item.clientMsgId === clientMsgId);
  if (index < 0) {
    return queue;
  }
  return replacePendingChatMessage(queue, index, attachment, queue[index].status, queue[index].errorMessage);
}

function replacePendingChatMessage(queue: PendingChatMessage[], index: number,
  attachment: PendingChatAttachment | null, status: PendingChatStatus, errorMessage: string): PendingChatMessage[] {
  const item = queue[index];
  const updated: PendingChatMessage = {
    clientMsgId: item.clientMsgId,
    conversationId: item.conversationId,
    content: item.content,
    msgType: item.msgType,
    attachment: attachment,
    replyToId: item.replyToId,
    replyTo: item.replyTo,
    createdAt: item.createdAt,
    status: status,
    errorMessage: errorMessage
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
