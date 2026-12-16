import { DRIVE_DEFAULT_CHAT_FILE_PAGE, DRIVE_MAX_CHAT_FILE_PAGE } from '../../common/constants';
import { ChatSearchPage } from '../../models/chatModels';
import {
  AddDriveFilesRequest, CreateDriveFolderRequest, DriveChatFileQuery, DriveMutation, DriveNode, DriveNodeIds,
  DriveSnapshot, DriveSpace, ImportDriveFilesRequest, MoveDriveNodesRequest, RenameDriveNodeRequest
} from '../../models/driveModels';
import { ApiClient, ApiError, ApiRequestOptions, BinaryHttpHeaders, BinaryHttpResponse } from '../http/ApiClient';
import {
  validateDriveChatFiles, validateDriveMutation, validateDriveSnapshot, validateDriveSpaces, validateDriveTrash,
  validDriveId
} from './driveResponses';

const SPACES = '/drive/spaces';
const LARGE_JSON: ApiRequestOptions = { offloadLargeJson: true };

function segment(id: string): string {
  if (!validDriveId(id)) {
    throw new ApiError(0, 'invalid_drive_id', '微盘标识无效');
  }
  return id;
}

function spacePath(key: string): string {
  return SPACES + '/' + segment(key);
}

function nodePath(key: string, nodeId: string): string {
  return spacePath(key) + '/nodes/' + segment(nodeId);
}

function chatFileQuery(query: DriveChatFileQuery): string {
  const params: string[] = [];
  const keyword = query.q?.trim();
  if (keyword) {
    // 与桌面端一致，空格使用 %20，特殊字符使用百分号编码。
    const encoded = encodeURIComponent(keyword).replace(/[!'()*]/g, (char: string): string =>
      '%' + char.charCodeAt(0).toString(16).toUpperCase());
    params.push('q=' + encoded);
  }
  if (query.kind) {
    params.push('kind=' + query.kind);
  }
  if (query.beforeId !== undefined && Number.isSafeInteger(query.beforeId) && query.beforeId > 0) {
    params.push('beforeId=' + query.beforeId);
  }
  if (query.limit !== undefined) {
    const limit = Number.isFinite(query.limit) ? Math.trunc(query.limit) : DRIVE_DEFAULT_CHAT_FILE_PAGE;
    params.push('limit=' + Math.min(DRIVE_MAX_CHAT_FILE_PAGE, Math.max(1, limit)));
  }
  return params.length > 0 ? '?' + params.join('&') : '';
}

export class DriveService {
  private readonly api: ApiClient;

  constructor(api: ApiClient) {
    this.api = api;
  }

  async listSpaces(): Promise<DriveSpace[]> {
    return validateDriveSpaces(await this.api.getJson<DriveSpace[]>(SPACES));
  }

  async snapshot(key: string): Promise<DriveSnapshot> {
    return validateDriveSnapshot(await this.api.getJson<DriveSnapshot>(spacePath(key) + '/snapshot', LARGE_JSON), key);
  }

  createFolder(key: string, request: CreateDriveFolderRequest): Promise<DriveMutation> {
    return this.post(key, '/folders', request);
  }

  addFiles(key: string, request: AddDriveFilesRequest): Promise<DriveMutation> {
    return this.post(key, '/files', request);
  }

  importFiles(key: string, request: ImportDriveFilesRequest): Promise<DriveMutation> {
    return this.post(key, '/import', request);
  }

  async renameNode(key: string, nodeId: string, request: RenameDriveNodeRequest): Promise<DriveMutation> {
    return validateDriveMutation(await this.api.patchJson<DriveMutation>(nodePath(key, nodeId), request));
  }

  moveNodes(key: string, request: MoveDriveNodesRequest): Promise<DriveMutation> {
    return this.post(key, '/nodes/move', request);
  }

  deleteNodes(key: string, request: DriveNodeIds): Promise<DriveMutation> {
    return this.post(key, '/nodes/delete', request);
  }

  async trash(key: string): Promise<DriveNode[]> {
    return validateDriveTrash(await this.api.getJson<DriveNode[]>(spacePath(key) + '/trash', LARGE_JSON));
  }

  restoreNodes(key: string, request: DriveNodeIds): Promise<DriveMutation> {
    return this.post(key, '/trash/restore', request);
  }

  purgeNodes(key: string, request: DriveNodeIds): Promise<DriveMutation> {
    return this.post(key, '/trash/purge', request);
  }

  async chatFiles(key: string, query: DriveChatFileQuery): Promise<ChatSearchPage> {
    const path = spacePath(key) + '/chat-files' + chatFileQuery(query);
    return validateDriveChatFiles(await this.api.getJson<ChatSearchPage>(path), key);
  }

  downloadNode(key: string, nodeId: string, thumbnail: boolean = false): Promise<BinaryHttpResponse> {
    return this.api.getBinary(nodePath(key, nodeId) + '/file' + (thumbnail ? '?thumbnail=true' : ''));
  }

  downloadNodeToPath(key: string, nodeId: string, localPath: string): Promise<BinaryHttpHeaders> {
    return this.api.getBinaryToFile(nodePath(key, nodeId) + '/file', localPath);
  }

  private async post(key: string, path: string, request: Object): Promise<DriveMutation> {
    return validateDriveMutation(await this.api.postJson<DriveMutation>(spacePath(key) + path, request));
  }
}
