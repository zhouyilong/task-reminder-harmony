import {
  ChatAttachment, ChatConversationSummary, ChatFileLimits, ChatMessage, ChatReplyPreview, PendingChatAttachment, PendingChatStatus,
  UploadProgressSnapshot
} from '../models/chatModels';
import {
  ChatMessageType, ChatMessageTypeValue, isAttachmentMessageType, isOrdinaryChatMessageType
} from '../models/kinds';
import { DEFAULT_CHAT_FILE_MAX_BYTES, DEFAULT_CHAT_IMAGE_MAX_BYTES, MAX_FILE_NAME_CHARS } from './constants';
import { parseUtcIso } from './time';

export interface CacheFileEntry {
  name: string;
  size: number;
  mtimeMs: number;
}

export interface ImageBoxSize {
  width: number;
  height: number;
}

export function computeFittedImageSize(naturalWidth: number, naturalHeight: number, maxWidth: number,
  maxHeight: number, minWidth: number, minHeight: number): ImageBoxSize {
  if (naturalWidth <= 0 || naturalHeight <= 0 || !Number.isFinite(naturalWidth) || !Number.isFinite(naturalHeight)) {
    return { width: Math.min(196, maxWidth), height: Math.min(140, maxHeight) };
  }
  const scale = Math.min(maxWidth / naturalWidth, maxHeight / naturalHeight);
  return {
    width: Math.min(Math.floor(maxWidth), Math.max(Math.ceil(minWidth), Math.round(naturalWidth * scale))),
    height: Math.min(Math.floor(maxHeight), Math.max(Math.ceil(minHeight), Math.round(naturalHeight * scale)))
  };
}

export function calculateUploadProgress(transferredBytes: number, totalBytes: number,
  fallbackTotalBytes: number): UploadProgressSnapshot | null {
  const effectiveTotal = Number.isFinite(totalBytes) && totalBytes > 0 ? totalBytes : fallbackTotalBytes;
  if (!Number.isFinite(effectiveTotal) || effectiveTotal <= 0) {
    return null;
  }
  const transferred = Number.isFinite(transferredBytes) && transferredBytes > 0 ?
    Math.min(Math.trunc(transferredBytes), effectiveTotal) : 0;
  return {
    progress: Math.max(0, Math.min(100, Math.floor((transferred * 100) / effectiveTotal))),
    transferredBytes: transferred,
    totalBytes: effectiveTotal
  };
}

export function formatPendingAttachmentStatus(attachment: PendingChatAttachment, status: PendingChatStatus): string {
  if (status === 'queued') {
    return attachment.uploaded === null ? '等待上传' : '等待发送';
  }
  if (status === 'failed') {
    return attachment.uploaded !== null ? '发送失败' : '上传失败';
  }
  if (attachment.uploaded !== null) {
    return '发送消息中…';
  }
  if (attachment.uploadPhase === 'confirming' || attachment.uploadProgress === 100) {
    return '100% · 等待服务器确认';
  }
  return attachment.uploadProgress !== undefined ? '上传中 ' + attachment.uploadProgress.toString() + '%' : '准备上传…';
}

// Rust str::trim follows Unicode White_Space, which differs from ECMAScript trim.
function trimFileNameWhitespace(value: string): string {
  return value.replace(/^[\u0009-\u000d \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+|[\u0009-\u000d \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+$/g,
    '');
}

export function splitCodePoints(value: string): string[] {
  const codePoints: string[] = [];
  let index = 0;
  while (index < value.length) {
    const codePoint = value.codePointAt(index) ?? 0;
    const step = codePoint > 0xffff ? 2 : 1;
    codePoints.push(value.slice(index, index + step));
    index += step;
  }
  return codePoints;
}

export function normalizeFileName(raw: string): string {
  const base = raw.slice(Math.max(raw.lastIndexOf('/'), raw.lastIndexOf('\\')) + 1);
  const visible = splitCodePoints(base).filter((char: string): boolean => {
    const code = char.charCodeAt(0);
    return code >= 32 && (code < 127 || code > 159);
  }).join('');
  const cleaned = trimFileNameWhitespace(trimFileNameWhitespace(visible).replace(/^\.+|\.+$/g, ''));
  const chars = splitCodePoints(cleaned);
  if (chars.length === 0) {
    return '未命名文件';
  }
  if (chars.length <= MAX_FILE_NAME_CHARS) {
    return cleaned;
  }
  const dot = cleaned.lastIndexOf('.');
  const extension = dot < 0 ? '' : cleaned.slice(dot + 1);
  const extensionLength = splitCodePoints(extension).length;
  if (extensionLength > 0 && extensionLength <= 16) {
    return chars.slice(0, MAX_FILE_NAME_CHARS - extensionLength - 1).join('') + '.' + extension;
  }
  return chars.slice(0, MAX_FILE_NAME_CHARS).join('');
}

export function normalizeChatFileLimits(value?: ChatFileLimits | null): ChatFileLimits {
  const image = value?.imageMaxBytes ?? 0;
  const file = value?.fileMaxBytes ?? 0;
  return {
    imageMaxBytes: Number.isSafeInteger(image) && image > 0 ? image : DEFAULT_CHAT_IMAGE_MAX_BYTES,
    fileMaxBytes: Number.isSafeInteger(file) && file > 0 ? file : DEFAULT_CHAT_FILE_MAX_BYTES
  };
}

export function isSha256Hex(value: string): boolean {
  return typeof value === 'string' && value.length === 64 && /^[0-9a-f]+$/.test(value);
}

export interface ChatFileDownload {
  sha256: string;
  size?: number;
  thumbnail: boolean;
  available: boolean;
}

export function chatThumbnailHash(attachment: ChatAttachment): string | null {
  const hash = attachment.thumbnailSha256;
  return typeof hash === 'string' && isSha256Hex(hash) && hash !== attachment.sha256 ? hash : null;
}

export function chatFileDownload(attachment: ChatAttachment, preferThumbnail: boolean = false): ChatFileDownload {
  const hash = preferThumbnail ? chatThumbnailHash(attachment) : null;
  if (hash !== null && attachment.available) {
    // 服务端只声明原文件的大小，缩略图按自己的摘要校验。
    return { sha256: hash, thumbnail: true, available: true };
  }
  return { sha256: attachment.sha256, size: attachment.size, thumbnail: false, available: attachment.available };
}

// 不同消息的缩略图与原图可能内容相同。缓存按内容复用，请求状态则区分路由和大小校验规则。
export function chatDownloadKey(target: ChatFileDownload): string {
  return target.thumbnail ? 'thumbnail:' + target.sha256 : target.sha256;
}

export function canFallbackToOriginal(status: number, code: string): boolean {
  return status === 400 || status === 404 || status === 405 || status === 410 || status >= 500 ||
    code === 'chat_file_integrity' || code === 'invalid_response';
}

export function formatFileSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) {
    return '0 B';
  }
  if (bytes < 1024) {
    return `${Math.round(bytes)} B`;
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`;
  }
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
}

export function isImageFileName(name: string): boolean {
  const dot = name.lastIndexOf('.');
  return dot > 0 && ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'].includes(name.slice(dot + 1).toLowerCase());
}

function matchesBytes(head: Uint8Array, bytes: number[], offset: number = 0): boolean {
  return head.length >= offset + bytes.length &&
    bytes.every((byte: number, index: number): boolean => head[offset + index] === byte);
}

export function detectImageMime(head: Uint8Array): string | null {
  if (matchesBytes(head, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) {
    return 'image/png';
  }
  if (matchesBytes(head, [0xff, 0xd8, 0xff])) {
    return 'image/jpeg';
  }
  if (matchesBytes(head, [0x47, 0x49, 0x46, 0x38]) && (head[4] === 0x37 || head[4] === 0x39) && head[5] === 0x61) {
    return 'image/gif';
  }
  if (matchesBytes(head, [0x52, 0x49, 0x46, 0x46]) && matchesBytes(head, [0x57, 0x45, 0x42, 0x50], 8)) {
    return 'image/webp';
  }
  if (head.length >= 26 && matchesBytes(head, [0x42, 0x4d])) {
    return 'image/bmp';
  }
  return null;
}

export function resolveAttachmentKind(name: string, size: number, limits: ChatFileLimits,
  head?: Uint8Array): 'image' | 'file' {
  const isImage = head === undefined ? isImageFileName(name) : detectImageMime(head) !== null;
  return isImage && size > 0 && size <= limits.imageMaxBytes ? 'image' : 'file';
}

export function validateAttachmentSize(kind: 'image' | 'file', size: number, limits: ChatFileLimits): string {
  if (!Number.isSafeInteger(size) || size <= 0) {
    return '不能发送空文件';
  }
  const max = kind === 'image' ? Math.min(limits.imageMaxBytes, limits.fileMaxBytes) : limits.fileMaxBytes;
  if (size > max) {
    return `${kind === 'image' ? '图片' : '文件'}不能超过 ${formatFileSize(max)}`;
  }
  return '';
}

export function canForwardChatMessage(message: ChatMessage, canSendFiles: boolean): boolean {
  if (message.recalledAt !== null) {
    return false;
  }
  if (message.msgType === ChatMessageType.TEXT) {
    return message.content.trim().length > 0;
  }
  return isAttachmentMessageType(message.msgType) && canSendFiles && message.attachment?.available === true;
}

export function canPinOrFavoriteChatMessage(message: ChatMessage): boolean {
  return message.recalledAt === null && isOrdinaryChatMessageType(message.msgType);
}

function conversationActivityTime(conversation: ChatConversationSummary): number {
  return parseUtcIso(conversation.lastMessageAt ?? conversation.createdAt)?.getTime() ?? 0;
}

// 置顶的在最前（置顶之间仍按最近消息），其余最近有消息的排在前面。
export function sortChatConversations(conversations: ChatConversationSummary[]): ChatConversationSummary[] {
  return conversations.slice().sort((left: ChatConversationSummary, right: ChatConversationSummary): number =>
    Number(Boolean(right.pinnedAt)) - Number(Boolean(left.pinnedAt)) ||
    conversationActivityTime(right) - conversationActivityTime(left) || left.id.localeCompare(right.id));
}

export function formatChatDraftPreview(draft: string): string {
  return draft.replace(/\s+/g, ' ').trim();
}

export function filterForwardConversations(conversations: ChatConversationSummary[],
  keyword: string): ChatConversationSummary[] {
  const query = keyword.trim().toLowerCase();
  if (query.length === 0) {
    return conversations.slice();
  }
  return conversations.filter((conversation: ChatConversationSummary): boolean =>
    conversation.name.toLowerCase().includes(query) ||
    conversation.peer?.nickname.toLowerCase().includes(query) === true ||
    conversation.peer?.username.toLowerCase().includes(query) === true);
}

export function formatChatMessageSummary(msgType: ChatMessageTypeValue, content: string): string {
  const oneLine = formatChatDraftPreview(content);
  switch (msgType) {
    case ChatMessageType.TEXT:
    case ChatMessageType.SYSTEM:
      return oneLine;
    case ChatMessageType.IMAGE:
      return '[图片]';
    case ChatMessageType.FILE:
      return '[文件] ' + oneLine;
    case ChatMessageType.CALL:
      return '[' + oneLine + ']';
    default:
      return '[暂不支持的消息]';
  }
}

export function toChatReplyPreview(message: ChatMessage): ChatReplyPreview {
  const recalled = Boolean(message.recalledAt);
  return {
    id: message.id,
    senderId: message.senderId,
    senderName: message.senderName,
    content: recalled ? '' : message.msgType === ChatMessageType.TEXT ? message.content :
      formatChatMessageSummary(message.msgType, message.content),
    recalled: recalled
  };
}

export function formatTypingText(names: string[], isDirect: boolean): string {
  if (names.length === 0) {
    return '';
  }
  if (isDirect) {
    return '对方正在输入…';
  }
  const namesText = names.slice(0, 2).join('、');
  return names.length <= 2 ? `${namesText} 正在输入…` : `${namesText} 等 ${names.length} 人正在输入…`;
}

export function selectCacheFilesToPrune(entries: CacheFileEntry[], maxBytes: number, keepName: string): string[] {
  let total = entries.reduce((sum: number, entry: CacheFileEntry): number => sum + entry.size, 0);
  const sorted = entries.slice().sort((left: CacheFileEntry, right: CacheFileEntry): number =>
    left.mtimeMs - right.mtimeMs || left.name.localeCompare(right.name));
  const removed: string[] = [];
  for (const entry of sorted) {
    if (total <= maxBytes) {
      break;
    }
    if (entry.name !== keepName) {
      removed.push(entry.name);
      total -= entry.size;
    }
  }
  return removed;
}
