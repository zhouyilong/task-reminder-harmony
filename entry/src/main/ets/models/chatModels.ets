import {
  ChatCallResultValue, ChatConversationChangeValue, ChatConversationKindValue, ChatMemberRoleValue, ChatMessageTypeValue
} from './kinds';

export interface AvatarState {
  avatar: string | null;
}

export interface ChatContact {
  avatar?: string | null;
  id: string;
  username: string;
  nickname: string;
  online: boolean;
  lastActiveAt: string | null;
}

export interface ChatMember {
  avatar?: string | null;
  userId: string;
  username: string;
  nickname: string;
  role: ChatMemberRoleValue;
  online: boolean;
  enabled: boolean;
}

export interface ChatReplyPreview {
  id: number;
  senderId: string | null;
  senderName: string;
  content: string;
  recalled: boolean;
}

export interface ChatAttachment {
  id: string;
  name: string;
  size: number;
  mime: string;
  sha256: string;
  thumbnailSha256?: string | null;
  available: boolean;
}

export interface ChatUploadedFile {
  id: string;
  name: string;
  size: number;
  mime: string;
  kind: ChatMessageTypeValue;
  sha256: string;
  deduplicated: boolean;
}

export interface ChatFileLookupRequest {
  sha256: string;
  size: number;
  name: string;
}

export interface ChatFileLimits {
  imageMaxBytes: number;
  fileMaxBytes: number;
}

export type TransferProgressCallback = (transferredBytes: number, totalBytes: number) => void;
export type ChatUploadPhase = 'queued' | 'uploading' | 'confirming' | 'uploaded';

export interface UploadProgressSnapshot {
  progress: number;
  transferredBytes: number;
  totalBytes: number;
}

export interface ChatAttachmentPreparation {
  conversationId: string;
  totalCount: number;
  completedCount: number;
  kind: 'image' | 'file';
}

export interface PendingChatAttachment {
  kind: 'image' | 'file';
  name: string;
  size: number;
  localPath: string;
  sha256: string;
  uploaded: ChatUploadedFile | null;
  uploadPhase?: ChatUploadPhase;
  uploadedBytes?: number;
  uploadTotalBytes?: number;
  uploadProgress?: number; // 首个上传事件前（含秒传查询）保持 undefined。
}

export interface ChatMessage {
  id: number;
  conversationId: string;
  senderId: string | null;
  senderName: string;
  msgType: ChatMessageTypeValue;
  content: string;
  replyToId: number | null;
  replyTo: ChatReplyPreview | null;
  clientMsgId: string | null;
  createdAt: string;
  recalledAt: string | null;
  recalledBy: string | null;
  attachment?: ChatAttachment | null;
  call?: ChatCallRecord | null;
}

export interface ChatCallRecord {
  result: ChatCallResultValue;
  durationSeconds: number;
}

// 一通语音通话，只在服务端内存里。ringSeconds 是按服务端时间算好的剩余响铃秒数。
export interface ChatCall {
  id: string;
  conversationId: string;
  callerId: string;
  callerName: string;
  callerAvatar?: string | null;
  calleeId: string;
  calleeName: string;
  calleeAvatar?: string | null;
  state: string;
  ringSeconds: number;
}

export interface ChatIceServer {
  urls: string[];
  username?: string;
  credential?: string;
}

export interface ChatCallSession {
  call: ChatCall;
  iceServers: ChatIceServer[];
}

export interface ChatCallSignalRequest {
  kind: string;
  data: string;
}

export interface ChatPinnedMessage {
  message: ChatMessage;
  pinnedBy?: string | null;
  pinnedByName: string;
  pinnedAt: string;
  canUnpin: boolean;
}

// 收藏保存的是收藏时的内容快照，原消息被清理或本人删除后仍可查看。
export interface ChatFavorite {
  id: number;
  messageId: number;
  conversationId: string;
  conversationKind: ChatConversationKindValue;
  conversationName: string;
  senderId?: string | null;
  senderName: string;
  msgType: ChatMessageTypeValue;
  content: string;
  attachment?: ChatAttachment | null;
  messageAt: string;
  favoritedAt: string;
}

export interface ChatFavoritePage {
  items: ChatFavorite[];
  hasMore: boolean;
}

export interface ChatFavoriteQuery {
  q?: string;
  kind?: string;
  beforeId?: number;
  limit?: number;
}

export interface AddChatFavoriteRequest {
  conversationId: string;
  messageId: number;
}

export type PendingChatStatus = 'queued' | 'sending' | 'failed';

export interface PendingChatMessage {
  clientMsgId: string;
  conversationId: string;
  content: string;
  msgType: ChatMessageTypeValue;
  attachment: PendingChatAttachment | null;
  replyToId: number | null;
  replyTo: ChatReplyPreview | null;
  createdAt: string;
  status: PendingChatStatus;
  errorMessage: string;
}

export interface ChatConversationSummary {
  avatar?: string | null;
  id: string;
  kind: ChatConversationKindValue;
  name: string;
  ownerId: string | null;
  peer: ChatContact | null;
  memberCount: number;
  lastMessage: ChatMessage | null;
  lastMessageAt: string | null;
  unreadCount: number;
  lastReadMsgId: number;
  muted: boolean;
  myRole: ChatMemberRoleValue;
  createdAt: string;
  pinnedAt?: string | null;
}

export interface ChatConversationDetail {
  conversation: ChatConversationSummary;
  members: ChatMember[];
}

export interface ChatSearchPage {
  messages: ChatMessage[];
  hasMore: boolean;
}

export interface ChatMessagePage extends ChatSearchPage {
  hasNewer: boolean;
}

export interface HideChatMessagesRequest {
  messageIds: number[];
  forEveryone?: boolean;
}

export interface HideChatMessagesResponse {
  conversationId: string;
  messageIds: number[];
}

export interface ClearChatResponse {
  conversationId: string;
  clearedBeforeId: number;
}

export interface OpenDirectChatRequest {
  peerUserId: string;
}

export interface CreateGroupChatRequest {
  name: string;
  memberIds?: string[];
}

export interface UpdateChatConversationRequest {
  name?: string | null;
  muted?: boolean | null;
  pinned?: boolean | null;
}

export interface AddChatMembersRequest {
  userIds: string[];
}

export interface SendChatMessageRequest {
  content: string;
  replyToId?: number | null;
  clientMsgId?: string | null;
  msgType?: ChatMessageTypeValue;
  fileId?: string;
}

export interface MarkChatReadRequest {
  lastReadMsgId: number;
}

export interface MarkChatReadResponse {
  conversationId: string;
  lastReadMsgId: number;
  unreadCount: number;
}

// SSE 按 type 携带不同字段，读取事件时先检查 type 和该事件的必需字段。
export interface ChatEventPayload {
  avatar?: string | null;
  type: string;
  conversationId?: string;
  conversationKind?: ChatConversationKindValue;
  conversationName?: string;
  muted?: boolean;
  message?: ChatMessage;
  messageId?: number;
  messageIds?: number[];
  forEveryone?: boolean;
  clearedBeforeId?: number;
  recalledBy?: string;
  recalledAt?: string;
  change?: ChatConversationChangeValue;
  userId?: string;
  userName?: string;
  lastReadMsgId?: number;
  online?: boolean;
  favorited?: boolean;
  call?: ChatCall;
  callId?: string;
  kind?: string;
  data?: string;
  result?: string;
  durationSeconds?: number;
}
