import { ChatMessage } from '../models/chatModels';
import { ChatMessageType } from '../models/kinds';
import { AvatarImageSize } from './avatarCrop';
import { MIN_REMINDER_NOTIFICATION_ID } from './constants';
import { utf8Length } from './jsonFields';
import { buildTargetUri } from './notificationTarget';

const CHAT_NOTIFICATION_PREFIX = 'chat:';
const MAX_NOTIFICATION_GROUP_BYTES = 202;
const CHAT_MESSAGE_LABEL = /^chat:[1-9][0-9]*$/;

export interface ChatNotificationKey {
  id: number;
  label: string;
}

export interface ChatNotificationEntry extends ChatNotificationKey {
  messageId: number;
}

export interface ActiveNotificationMeta extends ChatNotificationKey {
  groupName: string;
  wantUri: string;
}

export function fitNotificationPictureSize(width: number, height: number, maxEdge: number = 360): AvatarImageSize {
  if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0 || !Number.isFinite(maxEdge)) {
    return { width: 1, height: 1 };
  }
  const scale = Math.min(1, Math.max(1, Math.floor(maxEdge)) / Math.max(width, height));
  return { width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale)) };
}

export function shouldAttachNotificationPicture(message: ChatMessage, showContent: boolean = true): boolean {
  return showContent && message.msgType === ChatMessageType.IMAGE && message.attachment?.available === true;
}

export function formatChatNotificationText(message: ChatMessage, showContent: boolean): string {
  if (message.msgType === ChatMessageType.CALL) {
    return '未接来电';
  }
  if (!showContent) {
    return '发来新消息';
  }
  if (message.msgType === ChatMessageType.IMAGE) {
    return '[图片]';
  }
  if (message.msgType === ChatMessageType.FILE) {
    const fileName = (message.attachment?.name ?? message.content).trim();
    return fileName.length > 0 ? `[文件] ${fileName.slice(0, 60)}` : '[文件]';
  }
  const singleLine = message.content.replace(/[\r\n]+/g, ' ').trim();
  if (singleLine.length === 0) {
    return '发来新消息';
  }
  return singleLine.length > 80 ? singleLine.slice(0, 80) + '…' : singleLine;
}

export function chatNotificationId(messageId: number): number {
  if (!Number.isSafeInteger(messageId) || messageId <= 0) {
    return 1;
  }
  return (messageId - 1) % (MIN_REMINDER_NOTIFICATION_ID - 1) + 1;
}

export function chatNotificationLabel(messageId: number): string {
  return CHAT_NOTIFICATION_PREFIX + messageId;
}

export function parseChatNotificationMessageId(label?: string): number | null {
  if (label === undefined || !CHAT_MESSAGE_LABEL.test(label)) {
    return null;
  }
  const messageId = Number(label.slice(CHAT_NOTIFICATION_PREFIX.length));
  return Number.isSafeInteger(messageId) && chatNotificationLabel(messageId) === label ? messageId : null;
}

export function chatNotificationGroupName(conversationId: string): string {
  const group = CHAT_NOTIFICATION_PREFIX + conversationId;
  if (utf8Length(group) <= MAX_NOTIFICATION_GROUP_BYTES) {
    return group;
  }
  // FNV-1a-128, processing both bytes of each UTF-16 code unit.
  let hash = 0x6c62272e07bb014262b821756295c58dn;
  const prime = 0x1000000000000000000013bn;
  for (let index = 0; index < conversationId.length; index++) {
    const code = conversationId.charCodeAt(index);
    hash = BigInt.asUintN(128, (hash ^ BigInt(code & 0xff)) * prime);
    hash = BigInt.asUintN(128, (hash ^ BigInt(code >>> 8)) * prime);
  }
  return `${CHAT_NOTIFICATION_PREFIX}h:${hash.toString(16).padStart(32, '0')}`;
}

export function isChatNotificationGroup(groupName?: string): boolean {
  return groupName?.startsWith(CHAT_NOTIFICATION_PREFIX) === true;
}

export function dedupeNotificationKeys(keys: ChatNotificationKey[]): ChatNotificationKey[] {
  const seen = new Set<string>();
  const result: ChatNotificationKey[] = [];
  for (const key of keys) {
    const signature = `${key.id}:${key.label}`;
    if (!seen.has(signature)) {
      seen.add(signature);
      result.push({ id: key.id, label: key.label });
    }
  }
  return result;
}

function isChatNotificationId(id: number): boolean {
  // The previous message-ID mapping could produce ID 0.
  return Number.isInteger(id) && id >= 0 && id < MIN_REMINDER_NOTIFICATION_ID;
}

export function matchChatNotificationsForConversation(active: ActiveNotificationMeta[], conversationId: string,
  upToMessageId?: number): ChatNotificationKey[] {
  if (conversationId.length === 0) {
    return [];
  }
  const group = chatNotificationGroupName(conversationId);
  const uri = buildTargetUri({ kind: 'chat', id: conversationId });
  const matches = active.filter((notification: ActiveNotificationMeta): boolean => {
    if (!isChatNotificationId(notification.id)) {
      return false;
    }
    const messageId = parseChatNotificationMessageId(notification.label);
    const belongsToConversation = notification.groupName === group ||
      (!isChatNotificationGroup(notification.groupName) && messageId !== null && notification.wantUri === uri);
    return belongsToConversation &&
      (upToMessageId === undefined || (messageId !== null && messageId <= upToMessageId));
  });
  return dedupeNotificationKeys(matches);
}

export function matchChatNotificationByMessageId(active: ActiveNotificationMeta[], conversationId: string,
  messageId: number): ChatNotificationKey[] {
  if (!Number.isSafeInteger(messageId) || messageId <= 0) {
    return [];
  }
  const label = chatNotificationLabel(messageId);
  return matchChatNotificationsForConversation(active.filter((item: ActiveNotificationMeta): boolean =>
    item.label === label), conversationId);
}

export function matchAllChatNotifications(active: ActiveNotificationMeta[]): ChatNotificationKey[] {
  const matches = active.filter((notification: ActiveNotificationMeta): boolean =>
    isChatNotificationId(notification.id) &&
    (isChatNotificationGroup(notification.groupName) || parseChatNotificationMessageId(notification.label) !== null));
  return dedupeNotificationKeys(matches);
}

class ChatNotificationState {
  readonly entries = new Map<number, ChatNotificationEntry>();
  readonly recalledMessageIds = new Set<number>();
  readWatermark = 0;
  clearRevision: number;

  constructor(clearRevision: number) {
    this.clearRevision = clearRevision;
  }
}

export class ChatNotificationTracker {
  private activeConversationId = '';
  private defaultClearRevision = 0;
  private readonly states = new Map<string, ChatNotificationState>();

  setActiveConversation(conversationId: string | null): void {
    this.activeConversationId = conversationId ?? '';
  }

  getActiveConversationId(): string {
    return this.activeConversationId;
  }

  getClearRevision(conversationId: string): number {
    return this.states.get(conversationId)?.clearRevision ?? this.defaultClearRevision;
  }

  getReadWatermark(conversationId: string): number {
    return this.states.get(conversationId)?.readWatermark ?? 0;
  }

  shouldSuppress(conversationId: string, messageId: number, startRevision?: number): boolean {
    return conversationId.length === 0 || conversationId === this.activeConversationId ||
      this.states.get(conversationId)?.recalledMessageIds.has(messageId) === true ||
      messageId <= this.getReadWatermark(conversationId) ||
      (startRevision !== undefined && startRevision !== this.getClearRevision(conversationId));
  }

  recordPublished(conversationId: string, entry: ChatNotificationEntry, startRevision?: number): boolean {
    if (this.shouldSuppress(conversationId, entry.messageId, startRevision)) {
      return false;
    }
    this.getState(conversationId).entries.set(entry.messageId, entry);
    return true;
  }

  consumeMessage(conversationId: string, messageId: number): ChatNotificationEntry | null {
    if (!conversationId || !Number.isSafeInteger(messageId) || messageId <= 0) {
      return null;
    }
    const state = this.getState(conversationId);
    if (messageId > state.readWatermark) {
      state.recalledMessageIds.add(messageId);
    }
    const entry = state.entries.get(messageId);
    state.entries.delete(messageId);
    return entry ?? null;
  }

  consumeConversation(conversationId: string, upToMessageId?: number): ChatNotificationEntry[] {
    const state = this.getState(conversationId);
    if (upToMessageId === undefined) {
      state.clearRevision++;
      const entries = Array.from(state.entries.values());
      state.entries.clear();
      return entries;
    }
    state.readWatermark = Math.max(state.readWatermark, upToMessageId);
    for (const id of state.recalledMessageIds) {
      if (id <= state.readWatermark) {
        state.recalledMessageIds.delete(id);
      }
    }
    const consumed: ChatNotificationEntry[] = [];
    for (const entry of state.entries.values()) {
      if (entry.messageId <= upToMessageId) {
        consumed.push(entry);
        state.entries.delete(entry.messageId);
      }
    }
    return consumed;
  }

  consumeAll(): ChatNotificationEntry[] {
    this.defaultClearRevision++;
    const consumed: ChatNotificationEntry[] = [];
    for (const state of this.states.values()) {
      state.clearRevision++;
      for (const entry of state.entries.values()) {
        consumed.push(entry);
      }
      state.entries.clear();
    }
    return consumed;
  }

  reset(): void {
    this.activeConversationId = '';
    // Keep revisions newer than any publication that began before the reset.
    this.defaultClearRevision++;
    for (const state of this.states.values()) {
      this.defaultClearRevision = Math.max(this.defaultClearRevision, state.clearRevision + 1);
    }
    this.states.clear();
  }

  private getState(conversationId: string): ChatNotificationState {
    let state = this.states.get(conversationId);
    if (state === undefined) {
      state = new ChatNotificationState(this.defaultClearRevision);
      this.states.set(conversationId, state);
    }
    return state;
  }
}
