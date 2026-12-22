import { ChatAttachment } from './chatModels';
import { ChatConversationKindValue } from './kinds';

export interface DriveSpace {
  key: string;
  name: string;
  conversationKind?: ChatConversationKindValue | null;
  avatar?: string | null;
  fileCount: number;
  usedBytes: number;
  quotaBytes: number;
  version: number;
}

export interface DriveSource {
  conversationId: string;
  messageId: number;
}

export interface DriveNode {
  id: string;
  parentId?: string | null;
  kind: 'folder' | 'file';
  name: string;
  size: number;
  file?: ChatAttachment | null;
  createdBy?: string | null;
  createdByName: string;
  createdAt: string;
  updatedAt: string;
  canManage: boolean;
  source?: DriveSource | null;
  deletedAt?: string | null;
  deletedByName?: string | null;
}

export interface DriveSnapshot {
  space: DriveSpace;
  nodes: DriveNode[];
}

export interface DriveMutation {
  version: number;
  ids: string[];
}

export interface DriveEventPayload {
  key: string;
  version: number;
}

export interface CreateDriveFolderRequest {
  parentId: string | null;
  name: string;
}

export interface DriveUploadedFile {
  fileId: string;
  name: string;
}

export interface AddDriveFilesRequest {
  parentId: string | null;
  files: DriveUploadedFile[];
}

export interface DriveImportMessageSource extends DriveSource {
  type: 'message';
}

export interface DriveImportFavoriteSource {
  type: 'favorite';
  favoriteId: number;
}

export interface DriveImportNodeSource {
  type: 'node';
  spaceKey: string;
  nodeId: string;
}

export type DriveImportSource = DriveImportMessageSource | DriveImportFavoriteSource | DriveImportNodeSource;

export interface ImportDriveFilesRequest {
  parentId: string | null;
  sources: DriveImportSource[];
}

export interface RenameDriveNodeRequest {
  name: string;
}

export interface DriveNodeIds {
  ids: string[];
}

export interface MoveDriveNodesRequest extends DriveNodeIds {
  parentId: string | null;
}

export interface DriveChatFileQuery {
  q?: string;
  kind?: '' | 'image' | 'file';
  beforeId?: number;
  limit?: number;
}

export type DrivePhase = 'idle' | 'loading' | 'unsupported' | 'ready' | 'error';
export type DriveSortKey = 'time' | 'name' | 'size';

export interface DriveUploadItem {
  id: string;
  key: string;
  name: string;
  size: number;
  progress: number | null;
  error: string;
}

// ---------- 微盘分享（v3.2.23） ----------

export type DriveShareStatus = 'active' | 'expired' | 'invalid';

export interface DriveShare {
  id: string;
  code: string;
  url?: string | null;
  spaceKey: string;
  spaceName: string;
  title: string;
  itemCount: number;
  liveCount: number;
  folder: boolean;
  password?: string | null;
  expiresAt?: string | null;
  createdAt: string;
  status: string;
  viewCount: number;
  downloadCount: number;
  saveCount: number;
}

export interface CreateDriveShareRequest {
  ids: string[];
  expiresInDays: number | null;
  password: string | null;
}

// 省略字段表示不改，显式 null 表示改为永久 / 取消提取码。
export interface UpdateDriveShareRequest {
  expiresInDays?: number | null;
  password?: string | null;
}

export interface DriveShareIds {
  ids: string[];
}

export interface ShareUnlockRequest {
  password: string | null;
}

export interface SharedInfo {
  code: string;
  title: string;
  sharerName: string;
  createdAt: string;
  expiresAt?: string | null;
  needsPassword: boolean;
  status: string;
}

export interface SharedNode {
  id: string;
  parentId?: string | null;
  kind: 'folder' | 'file';
  name: string;
  size: number;
  mime: string;
  sha256: string;
  thumbnailSha256?: string | null;
  updatedAt: string;
}

export interface SharedContent {
  info: SharedInfo;
  nodes: SharedNode[];
  token: string;
  own?: boolean;
}

export interface SaveDriveShareRequest {
  code: string;
  password: string | null;
  ids: string[];
  parentId: string | null;
}

export interface ParsedShareLink {
  code: string;
  password: string;
}
