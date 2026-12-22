import { chatThumbnailHash, isSha256Hex } from '../../common/chatFiles';
import { DRIVE_KIND_FILE, DRIVE_KIND_FOLDER, DRIVE_MAX_CHAT_FILE_PAGE, DRIVE_MAX_NODES } from '../../common/constants';
import { isValidDriveShareCode } from '../../common/driveShareLogic';
import { parseUtcIso } from '../../common/time';
import { ChatAttachment, ChatMessage, ChatSearchPage } from '../../models/chatModels';
import {
  DriveEventPayload, DriveMutation, DriveNode, DriveShare, DriveSnapshot, DriveSpace, SharedContent, SharedInfo,
  SharedNode
} from '../../models/driveModels';
import { isAttachmentMessageType } from '../../models/kinds';
import { ApiError } from '../http/ApiClient';

function invalidResponse(): ApiError {
  return new ApiError(0, 'invalid_drive_response', '服务器返回的微盘数据无效');
}

export function validDriveId(value: string): boolean {
  return typeof value === 'string' && /^[a-zA-Z0-9_-]+$/.test(value);
}

function count(value: number): boolean {
  return Number.isSafeInteger(value) && value >= 0;
}

function text(value: string): boolean {
  return typeof value === 'string' && value.trim().length > 0;
}

function optionalText(value?: string | null): boolean {
  return value === undefined || value === null || typeof value === 'string';
}

function timestamp(value: string): boolean {
  return typeof value === 'string' && parseUtcIso(value) !== null;
}

function validSpace(space: DriveSpace): boolean {
  return !!space && validDriveId(space.key) && typeof space.name === 'string' && optionalText(space.conversationKind) &&
    (space.avatar === undefined || space.avatar === null || isSha256Hex(space.avatar)) &&
    count(space.version) && count(space.usedBytes) && count(space.quotaBytes) && count(space.fileCount);
}

export function validateDriveSpaces(spaces: DriveSpace[]): DriveSpace[] {
  if (!Array.isArray(spaces)) {
    throw invalidResponse();
  }
  const seen = new Set<string>();
  for (const space of spaces) {
    if (!validSpace(space) || seen.has(space.key)) {
      throw invalidResponse();
    }
    seen.add(space.key);
  }
  return spaces;
}

function validFile(file?: ChatAttachment | null, size?: number): boolean {
  if (!file || !text(file.id) || !text(file.name) || typeof file.available !== 'boolean') {
    return false;
  }
  // 文件被清理后 LEFT JOIN 取不到元数据，保留节点名称和大小，禁止用残留摘要预览。
  if (!file.available) {
    file.size = size ?? (count(file.size) ? file.size : 0);
    file.mime = typeof file.mime === 'string' ? file.mime : '';
    file.sha256 = isSha256Hex(file.sha256) ? file.sha256 : '';
    file.thumbnailSha256 = null;
    return true;
  }
  if (!count(file.size) || file.size === 0 || (size !== undefined && file.size !== size) ||
    !text(file.mime) || !isSha256Hex(file.sha256)) {
    return false;
  }
  file.thumbnailSha256 = chatThumbnailHash(file);
  return true;
}

function validNode(node: DriveNode): boolean {
  if (!node || !validDriveId(node.id) || !text(node.name) || !count(node.size) ||
    (node.parentId !== undefined && node.parentId !== null && !validDriveId(node.parentId)) ||
    typeof node.canManage !== 'boolean' || !optionalText(node.createdBy) || typeof node.createdByName !== 'string' ||
    !timestamp(node.createdAt) || !timestamp(node.updatedAt) || !optionalText(node.deletedByName) ||
    (node.deletedAt !== undefined && node.deletedAt !== null && !timestamp(node.deletedAt))) {
    return false;
  }
  const source = node.source;
  if (source !== undefined && source !== null &&
    (!validDriveId(source.conversationId) || !count(source.messageId) || source.messageId === 0)) {
    return false;
  }
  return node.kind === DRIVE_KIND_FOLDER ? node.file === undefined || node.file === null :
    node.kind === DRIVE_KIND_FILE && validFile(node.file, node.size);
}

function validateNodes(nodes: DriveNode[]): DriveNode[] {
  if (!Array.isArray(nodes) || nodes.length > DRIVE_MAX_NODES) {
    throw invalidResponse();
  }
  const seen = new Set<string>();
  for (const node of nodes) {
    if (!validNode(node) || seen.has(node.id)) {
      throw invalidResponse();
    }
    seen.add(node.id);
  }
  return nodes;
}

export function validateDriveSnapshot(snapshot: DriveSnapshot, key: string): DriveSnapshot {
  if (!snapshot || !validSpace(snapshot.space) || snapshot.space.key !== key) {
    throw invalidResponse();
  }
  validateNodes(snapshot.nodes);
  return snapshot;
}

export function validateDriveMutation(mutation: DriveMutation): DriveMutation {
  if (!mutation || !count(mutation.version) || !Array.isArray(mutation.ids) || !mutation.ids.every(validDriveId)) {
    throw invalidResponse();
  }
  return mutation;
}

export function validateDriveTrash(nodes: DriveNode[]): DriveNode[] {
  return validateNodes(nodes);
}

function validChatFile(message: ChatMessage, key: string): boolean {
  if (!message || message.conversationId !== key || !count(message.id) || message.id === 0 ||
    !isAttachmentMessageType(message.msgType) || !timestamp(message.createdAt) || message.recalledAt !== null ||
    message.recalledBy !== null || !optionalText(message.senderId) || typeof message.senderName !== 'string' ||
    typeof message.content !== 'string' || !optionalText(message.clientMsgId) ||
    (message.call !== undefined && message.call !== null) ||
    (message.replyToId !== null && (!count(message.replyToId) || message.replyToId === 0))) {
    return false;
  }
  const reply = message.replyTo;
  return (reply === null || (!!reply && count(reply.id) && reply.id > 0 && optionalText(reply.senderId) &&
    typeof reply.senderName === 'string' && typeof reply.content === 'string' && typeof reply.recalled === 'boolean')) &&
    validFile(message.attachment);
}

export function validateDriveChatFiles(page: ChatSearchPage, key: string): ChatSearchPage {
  if (!page || !Array.isArray(page.messages) || page.messages.length > DRIVE_MAX_CHAT_FILE_PAGE ||
    typeof page.hasMore !== 'boolean' || !page.messages.every((message: ChatMessage): boolean =>
    validChatFile(message, key))) {
    throw invalidResponse();
  }
  return page;
}

export function parseDriveEvent(raw: string): DriveEventPayload | null {
  try {
    const event = JSON.parse(raw) as DriveEventPayload | null;
    if (event && validDriveId(event.key) && count(event.version)) {
      return { key: event.key, version: event.version };
    }
  } catch (error) {
    return null;
  }
  return null;
}

function validShare(share: DriveShare): boolean {
  return !!share && validDriveId(share.id) && isValidDriveShareCode(share.code) &&
    optionalText(share.url) && validDriveId(share.spaceKey) && typeof share.spaceName === 'string' &&
    typeof share.title === 'string' && count(share.itemCount) && count(share.liveCount) &&
    typeof share.folder === 'boolean' && optionalText(share.password) &&
    (share.expiresAt === undefined || share.expiresAt === null || timestamp(share.expiresAt)) &&
    timestamp(share.createdAt) && typeof share.status === 'string' &&
    count(share.viewCount) && count(share.downloadCount) && count(share.saveCount);
}

export function validateDriveShare(share: DriveShare): DriveShare {
  if (!validShare(share)) {
    throw invalidResponse();
  }
  return share;
}

export function validateDriveShares(shares: DriveShare[]): DriveShare[] {
  if (!Array.isArray(shares)) {
    throw invalidResponse();
  }
  const seen = new Set<string>();
  for (const share of shares) {
    if (!validShare(share) || seen.has(share.id)) {
      throw invalidResponse();
    }
    seen.add(share.id);
  }
  return shares;
}

function validSharedInfo(info: SharedInfo): boolean {
  return !!info && isValidDriveShareCode(info.code) && typeof info.title === 'string' &&
    typeof info.sharerName === 'string' && timestamp(info.createdAt) &&
    (info.expiresAt === undefined || info.expiresAt === null || timestamp(info.expiresAt)) &&
    typeof info.needsPassword === 'boolean' && typeof info.status === 'string';
}

function validSharedNode(node: SharedNode): boolean {
  if (!node || !validDriveId(node.id) || !text(node.name) || !count(node.size) ||
    (node.parentId !== undefined && node.parentId !== null && !validDriveId(node.parentId)) ||
    typeof node.mime !== 'string' || typeof node.sha256 !== 'string' ||
    !timestamp(node.updatedAt)) {
    return false;
  }
  if (node.kind === DRIVE_KIND_FOLDER) {
    return true;
  }
  if (node.kind !== DRIVE_KIND_FILE) {
    return false;
  }
  if (node.sha256.length > 0 && !isSha256Hex(node.sha256)) {
    return false;
  }
  if (node.thumbnailSha256 !== undefined && node.thumbnailSha256 !== null && !isSha256Hex(node.thumbnailSha256)) {
    node.thumbnailSha256 = null;
  }
  return true;
}

export function validateSharedContent(content: SharedContent): SharedContent {
  if (!content || !validSharedInfo(content.info) || !Array.isArray(content.nodes) ||
    content.nodes.length > DRIVE_MAX_NODES || typeof content.token !== 'string' || content.token.length === 0) {
    throw invalidResponse();
  }
  const seen = new Set<string>();
  for (const node of content.nodes) {
    if (!validSharedNode(node) || seen.has(node.id)) {
      throw invalidResponse();
    }
    seen.add(node.id);
  }
  return content;
}
