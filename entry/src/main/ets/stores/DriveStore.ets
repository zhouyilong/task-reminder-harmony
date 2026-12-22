import { AppStorageV2 } from '@kit.ArkUI';
import { calculateUploadProgress, canFallbackToOriginal, ChatFileDownload, chatFileDownload } from '../common/chatFiles';
import { CHAT_FEATURE_DRIVE, CHAT_FEATURE_DRIVE_SHARE, DRIVE_PERSONAL_KEY } from '../common/constants';
import { isDriveImageNode, normalizeDriveNodeFileName, splitDriveBatches, validateDriveNodeName } from '../common/driveLogic';
import { isSharedImageNode, sharedNodeToAttachment } from '../common/driveShareLogic';
import { Logger } from '../common/logger';
import { ChatAttachment, ChatSearchPage, PendingChatAttachment } from '../models/chatModels';
import {
  CreateDriveShareRequest, DriveChatFileQuery, DriveEventPayload, DriveImportSource, DriveMutation, DriveNode, DrivePhase,
  DriveShare, DriveSnapshot, DriveSpace, DriveUploadItem, SaveDriveShareRequest, SharedContent, SharedNode,
  UpdateDriveShareRequest
} from '../models/driveModels';
import { AppRuntime, DriveRuntime } from '../services/AppRuntime';
import { DriveService } from '../services/drive/DriveService';
import { ApiError } from '../services/http/ApiClient';

function checkedName(raw: string): string {
  const error = validateDriveNodeName(raw);
  if (error) {
    throw new ApiError(0, 'invalid_drive_name', error);
  }
  return raw.trim();
}

function requireFile(node: DriveNode): ChatAttachment {
  if (node.kind !== 'file' || node.deletedAt || !node.file?.available) {
    throw new ApiError(404, 'drive_file_unavailable', '微盘文件已被清理或删除');
  }
  return node.file;
}

function errorText(error: Error): string {
  return error instanceof ApiError ? error.message : '微盘操作失败，请重试';
}

@ObservedV2
export class DriveStore {
  @Trace phase: DrivePhase = 'idle';
  @Trace online: boolean = false;
  @Trace loadingSpaces: boolean = false;
  @Trace loadingSnapshot: boolean = false;
  @Trace error: string = '';
  @Trace spaces: DriveSpace[] = [];
  @Trace currentSpaceKey: string = '';
  @Trace currentSnapshot: DriveSnapshot | null = null;
  @Trace snapshotError: string = '';
  @Trace uploads: DriveUploadItem[] = [];
  @Trace revision: number = 0;
  @Trace fileCacheRevision: number = 0;
  @Trace dataVersion: number = 0;

  private readonly snapshots = new Map<string, DriveSnapshot>();
  private readonly requests = new Map<string, number>();
  private epoch = 0;
  private sequence = 0;
  private listSequence = 0;
  private refreshTimer = -1;
  private uploadSerial = 0;
  private uploadQueue: Promise<void> = Promise.resolve();
  private saveTarget: 'personal' | 'conversation' | null = null;

  private readonly runtime: DriveRuntime;

  constructor(runtime: DriveRuntime = AppRuntime.getInstance()) {
    this.runtime = runtime;
  }

  static obtain(): DriveStore {
    return AppStorageV2.connect(DriveStore, 'DriveStore', (): DriveStore => new DriveStore()) ?? new DriveStore();
  }

  private supported(): boolean {
    const prefs = this.runtime.getPrefs().getSnapshot();
    return this.runtime.hasActiveAccount() && prefs.chatEnabled && prefs.chatFeatures.includes(CHAT_FEATURE_DRIVE);
  }

  canShare(): boolean {
    const prefs = this.runtime.getPrefs().getSnapshot();
    return this.supported() && prefs.chatFeatures.includes(CHAT_FEATURE_DRIVE_SHARE);
  }

  getServerUrl(): string {
    return this.runtime.getPrefs().getSnapshot().serverUrl;
  }

  private requireCurrent(epoch: number): void {
    if (epoch !== this.epoch || !this.supported()) {
      throw new ApiError(0, 'drive_unavailable', '账号已切换或微盘功能不可用');
    }
  }

  private async request<T>(run: (service: DriveService) => Promise<T>): Promise<T> {
    const epoch = this.epoch;
    this.requireCurrent(epoch);
    try {
      const result = await run(this.runtime.getDriveService());
      this.requireCurrent(epoch);
      this.online = true;
      return result;
    } catch (error) {
      if (epoch === this.epoch && error instanceof ApiError && error.code === 'network_error') {
        this.online = false;
      }
      throw error as Error;
    }
  }

  async init(forceReload: boolean = false): Promise<void> {
    if (!this.supported()) {
      this.reset();
      this.phase = 'unsupported';
      return;
    }
    if (!forceReload && (this.phase === 'loading' ||
      (this.phase === 'ready' && this.currentSnapshot && this.online && !this.error && !this.snapshotError))) {
      return;
    }
    if (this.phase !== 'ready') {
      this.phase = 'loading';
    }
    const epoch = this.epoch;
    await this.refreshSpaces();
    if (epoch !== this.epoch || this.loadingSpaces || this.error) {
      return;
    }
    const key = this.currentSpaceKey || this.spaces[0]?.key;
    if (key) {
      await this.openSpace(key, true);
    }
  }

  async refreshSpaces(): Promise<void> {
    const sequence = ++this.listSequence;
    this.loadingSpaces = true;
    this.error = '';
    try {
      const spaces = await this.request<DriveSpace[]>((service: DriveService) => service.listSpaces());
      if (sequence !== this.listSequence) {
        return;
      }
      const keys = new Set<string>();
      this.spaces = spaces.map<DriveSpace>((space: DriveSpace): DriveSpace => {
        keys.add(space.key);
        const loaded = this.snapshots.get(space.key);
        return loaded && loaded.space.version > space.version ? loaded.space : space;
      });
      // 退出群聊后连同弹窗曾加载的目录树一起清除，迟到的请求也不能恢复旧内容。
      for (const key of this.snapshots.keys()) {
        if (!keys.has(key)) {
          this.snapshots.delete(key);
        }
      }
      for (const key of this.requests.keys()) {
        if (!keys.has(key)) {
          this.requests.delete(key);
        }
      }
      const removed = this.currentSpaceKey !== '' && !keys.has(this.currentSpaceKey);
      if (removed) {
        this.currentSpaceKey = '';
        this.currentSnapshot = null;
        this.loadingSnapshot = false;
      }
      this.phase = 'ready';
      this.dataVersion++;
      if (removed && keys.has(DRIVE_PERSONAL_KEY)) {
        await this.openSpace(DRIVE_PERSONAL_KEY);
      }
    } catch (error) {
      if (sequence === this.listSequence) {
        this.error = errorText(error as Error);
        if (this.phase !== 'ready') {
          this.phase = 'error';
        }
      }
    } finally {
      if (sequence === this.listSequence) {
        this.loadingSpaces = false;
      }
    }
  }

  async openSpace(key: string, force: boolean = false): Promise<void> {
    this.currentSpaceKey = key;
    this.currentSnapshot = this.getSnapshotFor(key);
    this.snapshotError = '';
    const space = this.spaces.find((item: DriveSpace): boolean => item.key === key);
    if (!force && this.currentSnapshot && this.currentSnapshot.space.version >= (space?.version ?? 0)) {
      this.loadingSnapshot = this.requests.has(key);
      return;
    }
    await this.refreshCurrentSpace();
  }

  async refreshCurrentSpace(): Promise<void> {
    if (this.currentSpaceKey) {
      // 主视图通过 snapshotError 展示错误，弹窗直接调用 loadSnapshot 接收异常。
      await this.loadSnapshot(this.currentSpaceKey).catch(() => {});
    }
  }

  getSnapshotFor(key: string): DriveSnapshot | null {
    return this.snapshots.get(key) ?? null;
  }

  async loadSnapshot(key: string): Promise<DriveSnapshot> {
    const sequence = ++this.sequence;
    this.requests.set(key, sequence);
    if (key === this.currentSpaceKey) {
      this.loadingSnapshot = true;
      this.snapshotError = '';
    }
    try {
      const snapshot = await this.request<DriveSnapshot>((service: DriveService) => service.snapshot(key));
      if (this.requests.get(key) !== sequence) {
        throw new ApiError(0, 'drive_request_changed', '微盘请求已更新');
      }
      this.snapshots.set(key, snapshot);
      this.spaces = this.spaces.map<DriveSpace>((space: DriveSpace): DriveSpace =>
        space.key === key && space.version <= snapshot.space.version ? snapshot.space : space);
      if (key === this.currentSpaceKey) {
        this.currentSnapshot = snapshot;
        this.snapshotError = '';
      }
      this.dataVersion++;
      return snapshot;
    } catch (error) {
      if (this.requests.get(key) === sequence) {
        if (error instanceof ApiError && (error.statusCode === 403 || error.statusCode === 404)) {
          this.snapshots.delete(key);
          if (key === this.currentSpaceKey) {
            this.currentSnapshot = null;
          }
          this.dataVersion++;
          this.refreshSpaces().catch(() => {});
        }
        if (key === this.currentSpaceKey) {
          this.snapshotError = errorText(error as Error);
        }
      }
      throw error as Error;
    } finally {
      if (this.requests.get(key) === sequence) {
        this.requests.delete(key);
        if (key === this.currentSpaceKey) {
          this.loadingSnapshot = false;
        }
      }
    }
  }

  private async write(key: string, run: (service: DriveService) => Promise<DriveMutation>): Promise<DriveMutation> {
    const epoch = this.epoch;
    const mutation = await this.request<DriveMutation>(run);
    this.requireCurrent(epoch);
    this.revision++;
    if (key === this.currentSpaceKey && (this.currentSnapshot?.space.version ?? -1) < mutation.version) {
      // 服务器已提交，后续刷新失败不能让调用方重复提交。
      await this.refreshCurrentSpace();
      this.requireCurrent(epoch);
    } else if (key !== this.currentSpaceKey) {
      this.invalidateSnapshot(key, mutation.version);
      this.scheduleSpaces();
    }
    return mutation;
  }

  createFolder(key: string, parentId: string | null, name: string): Promise<DriveMutation> {
    return this.write(key, (service: DriveService) =>
      service.createFolder(key, { parentId: parentId, name: checkedName(name) }));
  }

  renameNode(key: string, nodeId: string, name: string): Promise<DriveMutation> {
    return this.write(key, (service: DriveService) => service.renameNode(key, nodeId, { name: checkedName(name) }));
  }

  private async batches<T>(key: string, items: T[],
    run: (service: DriveService, batch: T[]) => Promise<DriveMutation>): Promise<void> {
    const epoch = this.epoch;
    for (const batch of splitDriveBatches<T>(items)) {
      this.requireCurrent(epoch);
      await this.write(key, (service: DriveService) => run(service, batch));
    }
  }

  moveNodes(key: string, ids: string[], parentId: string | null): Promise<void> {
    return this.batches<string>(key, ids, (service: DriveService, batch: string[]) =>
      service.moveNodes(key, { ids: batch, parentId: parentId }));
  }

  deleteNodes(key: string, ids: string[]): Promise<void> {
    return this.batches<string>(key, ids, (service: DriveService, batch: string[]) =>
      service.deleteNodes(key, { ids: batch }));
  }

  importFiles(key: string, parentId: string | null, sources: DriveImportSource[]): Promise<void> {
    return this.batches<DriveImportSource>(key, sources, (service: DriveService, batch: DriveImportSource[]) =>
      service.importFiles(key, { parentId: parentId, sources: batch }));
  }

  loadTrash(key: string): Promise<DriveNode[]> {
    return this.request<DriveNode[]>((service: DriveService) => service.trash(key));
  }

  restoreNodes(key: string, ids: string[]): Promise<void> {
    return this.batches<string>(key, ids, (service: DriveService, batch: string[]) =>
      service.restoreNodes(key, { ids: batch }));
  }

  purgeNodes(key: string, ids: string[]): Promise<void> {
    return this.batches<string>(key, ids, (service: DriveService, batch: string[]) =>
      service.purgeNodes(key, { ids: batch }));
  }

  loadChatFiles(key: string, query: DriveChatFileQuery): Promise<ChatSearchPage> {
    return this.request<ChatSearchPage>((service: DriveService) => service.chatFiles(key, query));
  }

  uploadUris(key: string, parentId: string | null, uris: string[]): Promise<void> {
    const epoch = this.epoch;
    const files = this.runtime.getChatFileManager();
    const sources = uris.slice();
    const items = sources.map<DriveUploadItem>((uri: string): DriveUploadItem => {
      return {
        id: 'drive-upload-' + (++this.uploadSerial), key: key, name: normalizeDriveNodeFileName(files.nameFromUri(uri)),
        size: 0, progress: null, error: ''
      };
    });
    this.uploads = this.uploads.concat(items);
    const queue = this.uploadQueue.then(async (): Promise<void> => {
      for (let i = 0; i < items.length && epoch === this.epoch; i++) {
        await this.uploadOne(epoch, items[i], parentId, sources[i]);
      }
    });
    this.uploadQueue = queue.catch(() => {});
    return queue;
  }

  private async uploadOne(epoch: number, item: DriveUploadItem, parentId: string | null, uri: string): Promise<void> {
    const runtime = this.runtime;
    const files = runtime.getChatFileManager();
    const limits = runtime.getPrefs().getSnapshot().chatFileLimits;
    let localPath = '';
    try {
      this.requireCurrent(epoch);
      this.updateUpload(item, 0);
      // 暂存时逐块检查文件上限，图片也按文件额度上传。
      const staged = await files.stageUriForUpload(uri, limits, 'file', item.name);
      localPath = staged.localPath;
      this.requireCurrent(epoch);
      item.size = staged.size;
      this.updateUpload(item, 0);
      const pending: PendingChatAttachment = {
        kind: 'file', name: item.name, size: staged.size, localPath: localPath, sha256: staged.sha256, uploaded: null
      };
      const saved = await files.uploadStagedFile(pending, limits, (sent: number, total: number): void => {
        if (epoch === this.epoch) {
          this.updateUpload(item, calculateUploadProgress(sent, total, staged.size)?.progress ?? 0);
        }
      });
      this.requireCurrent(epoch);
      this.fileCacheRevision++;
      await this.write(item.key, (service: DriveService) =>
        service.addFiles(item.key, { parentId: parentId, files: [{ fileId: saved.id, name: item.name }] }));
      if (epoch === this.epoch) {
        this.dismissUpload(item.id);
      }
    } catch (error) {
      if (epoch === this.epoch) {
        if (error instanceof ApiError && error.code === 'network_error') {
          this.online = false;
        }
        this.updateUpload(item, null, errorText(error as Error));
      }
    } finally {
      if (localPath) {
        files.cleanupStagedFile(localPath);
      }
    }
  }

  private updateUpload(item: DriveUploadItem, progress: number | null, error: string = ''): void {
    this.uploads = this.uploads.map<DriveUploadItem>((row: DriveUploadItem): DriveUploadItem => {
      if (row.id !== item.id) {
        return row;
      }
      return { id: item.id, key: item.key, name: item.name, size: item.size, progress: progress, error: error };
    });
  }

  dismissUpload(id: string): void {
    this.uploads = this.uploads.filter((item: DriveUploadItem): boolean => item.id !== id);
  }

  async resolveNodeImageHash(spaceKey: string, node: DriveNode, preferThumbnail: boolean): Promise<string> {
    const epoch = this.epoch;
    this.requireCurrent(epoch);
    const file = requireFile(node);
    if (!isDriveImageNode(node)) {
      throw new ApiError(0, 'not_image', '该文件不支持图片预览');
    }
    const target = chatFileDownload(file, preferThumbnail);
    if (target.thumbnail && (this.getCachedFilePath(target.sha256) || !this.getCachedFilePath(file.sha256))) {
      try {
        await this.download(spaceKey, node.id, target);
        return target.sha256;
      } catch (error) {
        this.requireCurrent(epoch);
        if (!(error instanceof ApiError) || !canFallbackToOriginal(error.statusCode, error.code)) {
          throw error as Error;
        }
      }
    }
    await this.ensureNodeFile(spaceKey, node);
    return file.sha256;
  }

  async ensureNodeFile(spaceKey: string, node: DriveNode): Promise<string> {
    return this.download(spaceKey, node.id, chatFileDownload(requireFile(node)));
  }

  // ---------- 微盘分享（v3.2.23） ----------

  async createShare(key: string, ids: string[], expiresInDays: number | null,
    password: string | null): Promise<DriveShare> {
    const req: CreateDriveShareRequest = {
      ids: ids,
      expiresInDays: expiresInDays,
      password: password
    };
    return this.request<DriveShare>((service: DriveService) => service.createShare(key, req));
  }

  async listShares(): Promise<DriveShare[]> {
    return this.request<DriveShare[]>((service: DriveService) => service.listShares());
  }

  async updateShare(id: string, patch: UpdateDriveShareRequest): Promise<DriveShare> {
    return this.request<DriveShare>((service: DriveService) => service.updateShare(id, patch));
  }

  async cancelShares(ids: string[]): Promise<void> {
    for (const batch of splitDriveBatches(ids)) {
      await this.request<void>((service: DriveService) => service.cancelShares({ ids: batch }));
    }
  }

  async openShared(code: string, password: string): Promise<SharedContent> {
    const trimmed = password.trim().toLowerCase();
    return this.request<SharedContent>((service: DriveService) =>
      service.openShared(code, { password: trimmed.length > 0 ? trimmed : null }));
  }

  async saveShared(key: string, parentId: string | null, code: string, password: string,
    ids: string[]): Promise<DriveMutation> {
    const trimmed = password.trim().toLowerCase();
    const req: SaveDriveShareRequest = {
      code: code,
      password: trimmed.length > 0 ? trimmed : null,
      ids: ids,
      parentId: parentId
    };
    return this.write(key, (service: DriveService) => service.saveShared(key, req));
  }

  async resolveSharedImageHash(code: string, token: string, node: SharedNode,
    preferThumbnail: boolean): Promise<string> {
    const epoch = this.epoch;
    this.requireCurrent(epoch);
    if (!isSharedImageNode(node)) {
      throw new ApiError(0, 'not_image', '该文件不支持图片预览');
    }
    const attachment = sharedNodeToAttachment(node);
    const target = chatFileDownload(attachment, preferThumbnail);
    if (target.thumbnail && (this.getCachedFilePath(target.sha256) || !this.getCachedFilePath(attachment.sha256))) {
      try {
        await this.downloadShared(code, token, node.id, target);
        return target.sha256;
      } catch (error) {
        this.requireCurrent(epoch);
        if (!(error instanceof ApiError) || !canFallbackToOriginal(error.statusCode, error.code)) {
          throw error as Error;
        }
      }
    }
    await this.ensureSharedNodeFile(code, token, node);
    return attachment.sha256;
  }

  async ensureSharedNodeFile(code: string, token: string, node: SharedNode): Promise<string> {
    if (node.kind !== 'file' || node.sha256.length === 0) {
      throw new ApiError(404, 'drive_file_unavailable', '分享文件已被清理或删除');
    }
    return this.downloadShared(code, token, node.id, chatFileDownload(sharedNodeToAttachment(node)));
  }

  private async downloadShared(code: string, token: string, nodeId: string,
    target: ChatFileDownload): Promise<string> {
    const epoch = this.epoch;
    this.requireCurrent(epoch);
    const cached = this.getCachedFilePath(target.sha256);
    const path = await this.runtime.getChatFileManager().ensureSharedNodeFile(code, token, nodeId, target);
    this.requireCurrent(epoch);
    if (!cached) {
      this.fileCacheRevision++;
    }
    return path;
  }

  private async download(key: string, nodeId: string, target: ChatFileDownload): Promise<string> {
    const epoch = this.epoch;
    this.requireCurrent(epoch);
    const cached = this.getCachedFilePath(target.sha256);
    const path = await this.runtime.getChatFileManager().ensureDriveNodeFile(key, nodeId, target);
    this.requireCurrent(epoch);
    if (!cached) {
      this.fileCacheRevision++;
    }
    return path;
  }

  getCachedFilePath(sha256: string): string | null {
    return this.runtime.getChatFileManager().getCachedFilePath(sha256);
  }

  getPreferredTargetSpace(conversationId: string | null): string {
    const target = this.saveTarget ?? this.runtime.getPrefs().getSnapshot().driveSaveTarget;
    return conversationId && target === 'conversation' ? conversationId : DRIVE_PERSONAL_KEY;
  }

  rememberTargetSpace(key: string): void {
    this.saveTarget = key === DRIVE_PERSONAL_KEY ? 'personal' : 'conversation';
    this.runtime.getPrefs().setDriveSaveTarget(this.saveTarget).catch(() => {
      Logger.warn('DriveStore', '保存微盘存入位置失败');
    });
  }

  private invalidateSnapshot(key: string, version: number): void {
    const cached = this.snapshots.get(key);
    if (!cached || cached.space.version < version) {
      this.requests.delete(key);
      this.snapshots.delete(key);
      this.dataVersion++;
    }
  }

  handleDriveEvent(event: DriveEventPayload | null): void {
    if ((this.phase === 'idle' && !this.currentSpaceKey && !this.snapshots.size) || this.phase === 'unsupported') {
      return;
    }
    this.revision++;
    this.scheduleSpaces();
    if (event === null) {
      this.online = true;
      this.snapshots.clear();
      if (this.currentSnapshot) {
        this.snapshots.set(this.currentSpaceKey, this.currentSnapshot);
      }
      this.requests.clear();
      this.dataVersion++;
      this.refreshCurrentSpace().catch(() => {});
    } else if (event.key !== this.currentSpaceKey) {
      this.invalidateSnapshot(event.key, event.version);
    } else if (!this.currentSnapshot || this.currentSnapshot.space.version < event.version) {
      this.refreshCurrentSpace().catch(() => {});
    }
  }

  handleConversationsChanged(): void {
    if (this.phase === 'ready' || this.phase === 'error') {
      this.scheduleSpaces();
    }
  }

  private scheduleSpaces(): void {
    clearTimeout(this.refreshTimer);
    this.refreshTimer = setTimeout((): void => {
      this.refreshTimer = -1;
      this.refreshSpaces().catch(() => {});
    }, 400);
  }

  reset(): void {
    this.epoch++;
    this.listSequence++;
    clearTimeout(this.refreshTimer);
    this.refreshTimer = -1;
    this.uploadQueue = Promise.resolve();
    this.requests.clear();
    this.snapshots.clear();
    this.saveTarget = null;
    this.phase = 'idle';
    this.online = false;
    this.loadingSpaces = false;
    this.loadingSnapshot = false;
    this.error = '';
    this.spaces = [];
    this.currentSpaceKey = '';
    this.currentSnapshot = null;
    this.snapshotError = '';
    this.uploads = [];
    this.revision++;
    this.fileCacheRevision++;
    this.dataVersion++;
  }
}
