import { rcp } from '@kit.RemoteCommunicationKit';
import { isSha256Hex } from '../../common/chatFiles';
import {
  InventoryActivityPage, InventoryActivityQuery, InventoryBatchItemsRequest, InventoryCategoryCreateRequest,
  InventoryCategoryPatch, InventoryChanges, InventoryCreateFamilyRequest, InventoryDissolveSpaceRequest,
  InventoryFileLookupRequest, InventoryIdsRequest, InventoryInvite, InventoryInviteRequest, InventoryItemCreateRequest,
  InventoryItemPatch, InventoryLocationCreateRequest, InventoryLocationDeleteMode, InventoryLocationPatch, InventoryMember,
  InventoryMutation, InventoryPurchaseCreateRequest, InventoryPurchasePatch, InventoryReceiveRequest,
  InventoryRenameSpaceRequest, InventorySnapshot, InventorySpace, InventorySpaceList,
  InventoryTransferItemsRequest, InventoryTransferOwnerRequest, InventoryTrash, InventoryTrashPurgeRequest,
  InventoryUploadedFile, InventoryUserHit
} from '../../models/inventoryModels';
import { ApiClient, ApiError, ApiRequestOptions, BinaryHttpResponse } from '../http/ApiClient';
import {
  validateInventoryActivityPage, validateInventoryInvites, validateInventoryMembers, validateInventoryMutation,
  validateInventorySnapshot, validateInventorySpace, validateInventorySpaceList, validateInventoryTrash,
  validateInventoryUsers
} from './inventoryResponses';

const ROOT = '/inventory';
const SPACES = ROOT + '/spaces';
const INVITES = ROOT + '/invites';
const FILES = ROOT + '/files';
const SNAPSHOT_REQUEST: ApiRequestOptions = { offloadLargeJson: true };
const PHOTO_REQUEST: ApiRequestOptions = { timeoutMs: 120000 };

function segment(value: string): string {
  if (!/^[a-zA-Z0-9-]+$/.test(value)) {
    throw new ApiError(0, 'invalid_inventory_id', '收纳数据标识无效');
  }
  return value;
}

function spacePath(spaceId: string): string {
  return SPACES + '/' + segment(spaceId);
}

function invitePath(inviteId: string): string {
  return INVITES + '/' + segment(inviteId);
}

function photoHash(sha256: string): string {
  if (!isSha256Hex(sha256)) {
    throw new ApiError(0, 'invalid_inventory_photo', '照片标识无效');
  }
  return sha256.toLowerCase();
}

export class InventoryService {
  private readonly api: ApiClient;

  constructor(api: ApiClient) {
    this.api = api;
  }

  async listSpaces(): Promise<InventorySpaceList> {
    return validateInventorySpaceList(await this.api.getJson<InventorySpaceList>(SPACES));
  }

  async createFamily(request: InventoryCreateFamilyRequest): Promise<InventorySpace> {
    return validateInventorySpace(await this.api.postJson<InventorySpace>(SPACES, request));
  }

  async renameSpace(spaceId: string, request: InventoryRenameSpaceRequest): Promise<InventorySpace> {
    return validateInventorySpace(await this.api.patchJson<InventorySpace>(spacePath(spaceId), request));
  }

  async dissolveSpace(spaceId: string, request: InventoryDissolveSpaceRequest): Promise<null> {
    await this.api.deleteJsonWithBody<void>(spacePath(spaceId), request);
    return null;
  }

  async transferOwner(spaceId: string, request: InventoryTransferOwnerRequest): Promise<InventoryMember[]> {
    return validateInventoryMembers(await this.api.postJson<InventoryMember[]>(spacePath(spaceId) + '/owner', request));
  }

  async listMembers(spaceId: string): Promise<InventoryMember[]> {
    return validateInventoryMembers(await this.api.getJson<InventoryMember[]>(spacePath(spaceId) + '/members'));
  }

  async removeMember(spaceId: string, userId: string, takeItems: boolean = false): Promise<null> {
    await this.api.deleteJson<void>(spacePath(spaceId) + '/members/' + segment(userId) + '?takeItems=' + takeItems);
    return null;
  }

  async searchUsers(query: string, spaceId?: string): Promise<InventoryUserHit[]> {
    const scope = spaceId ? '&spaceId=' + segment(spaceId) : '';
    return validateInventoryUsers(await this.api.getJson<InventoryUserHit[]>(
      ROOT + '/users?q=' + encodeURIComponent(query.trim()) + scope));
  }

  async listSpaceInvites(spaceId: string): Promise<InventoryInvite[]> {
    return validateInventoryInvites(await this.api.getJson<InventoryInvite[]>(spacePath(spaceId) + '/invites'));
  }

  async sendInvites(spaceId: string, request: InventoryInviteRequest): Promise<InventoryInvite[]> {
    return validateInventoryInvites(await this.api.postJson<InventoryInvite[]>(spacePath(spaceId) + '/invites', request));
  }

  async cancelInvite(inviteId: string): Promise<null> {
    await this.api.deleteJson<void>(invitePath(inviteId));
    return null;
  }

  async acceptInvite(inviteId: string): Promise<InventorySpace> {
    return validateInventorySpace(await this.api.postJson<InventorySpace>(invitePath(inviteId) + '/accept'));
  }

  async declineInvite(inviteId: string): Promise<null> {
    await this.api.postJson<void>(invitePath(inviteId) + '/decline');
    return null;
  }

  async getSnapshot(spaceId: string): Promise<InventorySnapshot> {
    return validateInventorySnapshot(await this.api.getJson<InventorySnapshot>(spacePath(spaceId) + '/snapshot',
      SNAPSHOT_REQUEST), spaceId);
  }

  async getChanges(spaceId: string, after: number): Promise<InventoryChanges> {
    return validateInventorySnapshot(await this.api.getJson<InventoryChanges>(spacePath(spaceId) + '/changes?after=' +
      after, SNAPSHOT_REQUEST), spaceId);
  }

  createLocation(spaceId: string, request: InventoryLocationCreateRequest): Promise<InventoryMutation> {
    return this.postMutation(spaceId, '/locations', request);
  }

  async updateLocation(spaceId: string, id: string, patch: InventoryLocationPatch): Promise<InventoryMutation> {
    return validateInventoryMutation(await this.api.patchJson<InventoryMutation>(
      spacePath(spaceId) + '/locations/' + segment(id), patch));
  }

  async deleteLocation(spaceId: string, id: string,
    mode: InventoryLocationDeleteMode = 'lift'): Promise<InventoryMutation> {
    return validateInventoryMutation(await this.api.deleteJson<InventoryMutation>(
      spacePath(spaceId) + '/locations/' + segment(id) + '?mode=' + mode));
  }

  restoreLocations(spaceId: string, request: InventoryIdsRequest): Promise<InventoryMutation> {
    return this.postMutation(spaceId, '/locations/restore', request);
  }

  createCategory(spaceId: string, request: InventoryCategoryCreateRequest): Promise<InventoryMutation> {
    return this.postMutation(spaceId, '/categories', request);
  }

  async updateCategory(spaceId: string, id: string, patch: InventoryCategoryPatch): Promise<InventoryMutation> {
    return validateInventoryMutation(await this.api.patchJson<InventoryMutation>(
      spacePath(spaceId) + '/categories/' + segment(id), patch));
  }

  async deleteCategory(spaceId: string, id: string): Promise<InventoryMutation> {
    return validateInventoryMutation(await this.api.deleteJson<InventoryMutation>(
      spacePath(spaceId) + '/categories/' + segment(id)));
  }

  createItem(spaceId: string, request: InventoryItemCreateRequest): Promise<InventoryMutation> {
    return this.postMutation(spaceId, '/items', request);
  }

  async updateItem(spaceId: string, id: string, patch: InventoryItemPatch): Promise<InventoryMutation> {
    return validateInventoryMutation(await this.api.patchJson<InventoryMutation>(
      spacePath(spaceId) + '/items/' + segment(id), patch));
  }

  batchUpdateItems(spaceId: string, request: InventoryBatchItemsRequest): Promise<InventoryMutation> {
    return this.postMutation(spaceId, '/items/batch', request);
  }

  deleteItems(spaceId: string, request: InventoryIdsRequest): Promise<InventoryMutation> {
    return this.postMutation(spaceId, '/items/delete', request);
  }

  restoreItems(spaceId: string, request: InventoryIdsRequest): Promise<InventoryMutation> {
    return this.postMutation(spaceId, '/items/restore', request);
  }

  transferItems(spaceId: string, request: InventoryTransferItemsRequest): Promise<InventoryMutation> {
    return this.postMutation(spaceId, '/items/transfer', request);
  }

  // ---------- 采购（v3.2.24） ----------

  createPurchase(spaceId: string, request: InventoryPurchaseCreateRequest): Promise<InventoryMutation> {
    return this.postMutation(spaceId, '/purchases', request);
  }

  async updatePurchase(spaceId: string, purchaseId: string, patch: InventoryPurchasePatch): Promise<InventoryMutation> {
    return validateInventoryMutation(await this.api.patchJson<InventoryMutation>(
      spacePath(spaceId) + '/purchases/' + segment(purchaseId), patch));
  }

  deletePurchases(spaceId: string, request: InventoryIdsRequest): Promise<InventoryMutation> {
    return this.postMutation(spaceId, '/purchases/delete', request);
  }

  receivePurchases(spaceId: string, request: InventoryReceiveRequest): Promise<InventoryMutation> {
    return this.postMutation(spaceId, '/purchases/receive', request);
  }

  async loadTrash(spaceId: string): Promise<InventoryTrash> {
    return validateInventoryTrash(await this.api.getJson<InventoryTrash>(spacePath(spaceId) + '/trash', SNAPSHOT_REQUEST));
  }

  async purgeTrash(spaceId: string, request: InventoryTrashPurgeRequest): Promise<null> {
    await this.api.postJson<void>(spacePath(spaceId) + '/trash/purge', request);
    return null;
  }

  async loadActivities(spaceId: string, query: InventoryActivityQuery = {}): Promise<InventoryActivityPage> {
    const params: string[] = [];
    if (query.before !== undefined) {
      params.push('before=' + query.before);
    }
    if (query.targetId) {
      params.push('targetId=' + segment(query.targetId));
    }
    if (query.actorId) {
      params.push('actorId=' + segment(query.actorId));
    }
    const suffix = params.length > 0 ? '?' + params.join('&') : '';
    return validateInventoryActivityPage(await this.api.getJson<InventoryActivityPage>(
      spacePath(spaceId) + '/activities' + suffix));
  }

  async lookupFile(request: InventoryFileLookupRequest): Promise<InventoryUploadedFile | null> {
    try {
      return this.validateUploadedFile(await this.api.postJson<InventoryUploadedFile>(FILES + '/lookup', request));
    } catch (error) {
      if (error instanceof ApiError && error.statusCode === 404) {
        return null;
      }
      throw error as Error;
    }
  }

  async uploadFile(filePath: string, sha256: string, mime: string): Promise<InventoryUploadedFile> {
    const hash = photoHash(sha256);
    const extension = mime === 'image/webp' ? '.webp' : '.jpg';
    const file: rcp.FormFieldFileValue = { contentOrPath: filePath, remoteFileName: hash + extension, contentType: mime };
    const fields: rcp.MultipartFormFields = { 'sha256': hash, 'file': file };
    return this.validateUploadedFile(await this.api.postFileMultipartJson<InventoryUploadedFile>(FILES, fields,
      PHOTO_REQUEST));
  }

  downloadFile(spaceId: string, sha256: string): Promise<BinaryHttpResponse> {
    return this.api.getBinary(spacePath(spaceId) + '/files/' + photoHash(sha256), PHOTO_REQUEST);
  }

  private async postMutation(spaceId: string, path: string, request: Object): Promise<InventoryMutation> {
    return validateInventoryMutation(await this.api.postJson<InventoryMutation>(spacePath(spaceId) + path, request));
  }

  private validateUploadedFile(file: InventoryUploadedFile | null): InventoryUploadedFile {
    if (!file || typeof file.sha256 !== 'string' || !isSha256Hex(file.sha256) || !Number.isSafeInteger(file.size) ||
      file.size <= 0 || typeof file.mime !== 'string' || typeof file.deduplicated !== 'boolean') {
      throw new ApiError(0, 'invalid_inventory_response', '服务器返回的照片信息无效');
    }
    return file;
  }
}
