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
