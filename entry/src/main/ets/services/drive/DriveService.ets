import { DRIVE_DEFAULT_CHAT_FILE_PAGE, DRIVE_MAX_CHAT_FILE_PAGE } from '../../common/constants';
import { isValidDriveShareCode } from '../../common/driveShareLogic';
import { ChatSearchPage } from '../../models/chatModels';
import {
  AddDriveFilesRequest, CreateDriveFolderRequest, CreateDriveShareRequest, DriveChatFileQuery, DriveMutation, DriveNode,
  DriveNodeIds, DriveShare, DriveShareIds, DriveSnapshot, DriveSpace, ImportDriveFilesRequest, MoveDriveNodesRequest,
  RenameDriveNodeRequest, SaveDriveShareRequest, SharedContent, ShareUnlockRequest, UpdateDriveShareRequest
} from '../../models/driveModels';
import { ApiClient, ApiError, ApiRequestOptions, BinaryHttpHeaders, BinaryHttpResponse, DownloadCancelSignal } from '../http/ApiClient';
import { TransferProgressCallback } from '../../models/chatModels';
import {
  validateDriveChatFiles, validateDriveMutation, validateDriveShare, validateDriveShares, validateDriveSnapshot,
  validateDriveSpaces, validateDriveTrash, validateSharedContent, validDriveId
} from './driveResponses';

const SPACES = '/drive/spaces';
const SHARES = '/drive/shares';
const SHARED = '/drive/shared';
const PUBLIC_SHARES = '/shares';
const LARGE_JSON: ApiRequestOptions = { offloadLargeJson: true };

function shareCodeSegment(code: string): string {
  if (!isValidDriveShareCode(code)) {
    throw new ApiError(0, 'invalid_share_code', '分享码格式无效');
  }
  return code;
}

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

  downloadNodeToPath(key: string, nodeId: string, localPath: string,
    onProgress?: TransferProgressCallback, cancelSignal?: DownloadCancelSignal): Promise<BinaryHttpHeaders> {
    const options: ApiRequestOptions | undefined = onProgress === undefined && cancelSignal === undefined ? undefined :
      { onDownloadProgress: onProgress, cancelSignal: cancelSignal };
    return this.api.getBinaryToFile(nodePath(key, nodeId) + '/file', localPath, options);
  }

  // ---------- 微盘分享（v3.2.23） ----------

  async createShare(key: string, request: CreateDriveShareRequest): Promise<DriveShare> {
    return validateDriveShare(await this.api.postJson<DriveShare>(spacePath(key) + '/shares', request));
  }

  async listShares(): Promise<DriveShare[]> {
    return validateDriveShares(await this.api.getJson<DriveShare[]>(SHARES));
  }

  async updateShare(id: string, request: UpdateDriveShareRequest): Promise<DriveShare> {
    return validateDriveShare(await this.api.patchJson<DriveShare>(SHARES + '/' + segment(id), request));
  }

  async cancelShares(request: DriveShareIds): Promise<void> {
    await this.api.postJson<void>(SHARES + '/cancel', request);
  }

  async openShared(code: string, request: ShareUnlockRequest): Promise<SharedContent> {
    return validateSharedContent(await this.api.postJson<SharedContent>(
      SHARED + '/' + shareCodeSegment(code) + '/open', request, LARGE_JSON));
  }

  saveShared(key: string, request: SaveDriveShareRequest): Promise<DriveMutation> {
    return this.post(key, '/save-share', request);
  }

  downloadSharedNode(code: string, nodeId: string, token: string, thumbnail: boolean = false): Promise<BinaryHttpResponse> {
    const query = '?t=' + encodeURIComponent(token) + (thumbnail ? '&thumbnail=true' : '');
    return this.api.getBinary(PUBLIC_SHARES + '/' + shareCodeSegment(code) + '/nodes/' + segment(nodeId) + '/file' + query);
  }

  downloadSharedNodeToPath(code: string, nodeId: string, token: string, localPath: string,
    onProgress?: TransferProgressCallback, cancelSignal?: DownloadCancelSignal): Promise<BinaryHttpHeaders> {
    const query = '?t=' + encodeURIComponent(token);
    const options: ApiRequestOptions | undefined = onProgress === undefined && cancelSignal === undefined ? undefined :
      { onDownloadProgress: onProgress, cancelSignal: cancelSignal };
    return this.api.getBinaryToFile(PUBLIC_SHARES + '/' + shareCodeSegment(code) + '/nodes/' + segment(nodeId) + '/file' + query,
      localPath, options);
  }

  private async post(key: string, path: string, request: Object): Promise<DriveMutation> {
    return validateDriveMutation(await this.api.postJson<DriveMutation>(spacePath(key) + path, request));
  }
}
