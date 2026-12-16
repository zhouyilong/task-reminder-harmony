import { describe, expect, it } from '@ohos/hypium';
import { ChatFileDownload } from '../main/ets/common/chatFiles';
import { AppPrefs, AppPrefsSnapshot } from '../main/ets/data/prefs/AppPrefs';
import {
  ChatAttachment, ChatFileLimits, ChatMessage, ChatSearchPage, ChatUploadedFile, PendingChatAttachment,
  TransferProgressCallback
} from '../main/ets/models/chatModels';
import { DriveRuntime } from '../main/ets/services/AppRuntime';
import { ChatFileManager, StagedUploadFile } from '../main/ets/services/chat/ChatFileManager';
import { ChatService } from '../main/ets/services/chat/ChatService';
import { DriveStore } from '../main/ets/stores/DriveStore';
import {
  AddDriveFilesRequest, DriveImportFavoriteSource, DriveImportMessageSource, DriveImportNodeSource, DriveMutation, DriveNode, DriveNodeIds,
  DriveSnapshot, DriveSpace
} from '../main/ets/models/driveModels';
import {
  parseDriveEvent, validateDriveChatFiles, validateDriveMutation, validateDriveSnapshot, validateDriveSpaces,
  validateDriveTrash
} from '../main/ets/services/drive/driveResponses';
import { DriveService } from '../main/ets/services/drive/DriveService';
import {
  ApiClient, ApiError, ApiRequestOptions, BinaryHttpHeaders, BinaryHttpResponse
} from '../main/ets/services/http/ApiClient';
import { SseLineParser } from '../main/ets/services/sync/sseParser';

const TIME = '2026-12-01T12:00:00.000Z';
const HASH = 'ab'.repeat(32);
const THUMB = 'cd'.repeat(32);
const ROOT = '/drive/spaces/c1';

function space(): DriveSpace {
  return {
    key: 'c1', name: '项目', conversationKind: 'group', fileCount: 1, usedBytes: 17, quotaBytes: 0, version: 1
  };
}

function attachment(): ChatAttachment {
  return {
    id: 'f1', name: '图.png', size: 17, mime: 'image/png', sha256: HASH, thumbnailSha256: THUMB, available: true
  };
}

function fileNode(file: ChatAttachment = attachment()): DriveNode {
  return {
    id: 'n1', parentId: null, kind: 'file', name: '图.png', file: file, size: 17, createdByName: '甲',
    createdAt: TIME, updatedAt: TIME, canManage: true, source: { conversationId: 'c1', messageId: 2 }
  };
}

function page(): ChatSearchPage {
  const message: ChatMessage = {
    id: 2, conversationId: 'c1', senderId: 'u1', senderName: '甲', msgType: 'image', content: '图.png',
    replyToId: null, replyTo: null, clientMsgId: null, createdAt: TIME, recalledAt: null, recalledBy: null,
    attachment: attachment()
  };
  return { messages: [message], hasMore: true };
}

function invalid(check: () => void): void {
  let code = '';
  try {
    check();
  } catch (error) {
    code = error instanceof ApiError ? error.code : 'unexpected';
  }
  expect(code).assertEqual('invalid_drive_response');
}

class DriveTestApi extends ApiClient {
  path = '';
  method = '';
  body = '';
  offload = false;
  localPath = '';
  response: Object = [];

  async getJson<T>(path: string, options?: ApiRequestOptions): Promise<T> {
    this.path = path;
    this.offload = options?.offloadLargeJson === true;
    return this.response as T;
  }

  async postJson<T>(path: string, body?: Object): Promise<T> {
    this.path = path;
    this.method = 'POST';
    this.body = JSON.stringify(body);
    return this.response as T;
  }

  async patchJson<T>(path: string, body: Object): Promise<T> {
    this.path = path;
    this.method = 'PATCH';
    this.body = JSON.stringify(body);
    return this.response as T;
  }

  async getBinary(path: string): Promise<BinaryHttpResponse> {
    this.path = path;
    return { data: new ArrayBuffer(17), contentType: 'image/png', contentSha256: HASH };
  }

  async getBinaryToFile(path: string, localPath: string): Promise<BinaryHttpHeaders> {
    this.path = path;
    this.localPath = localPath;
    return { contentType: 'image/png', contentSha256: HASH };
  }
}

class DriveTestPrefs extends AppPrefs {
  enabled = true;
  target: 'personal' | 'conversation' = 'conversation';

  getSnapshot(): AppPrefsSnapshot {
    const prefs = super.getSnapshot();
    prefs.chatEnabled = this.enabled;
    prefs.chatFeatures = ['chat.drive'];
    prefs.driveSaveTarget = this.target;
    return prefs;
  }

  async setDriveSaveTarget(target: 'personal' | 'conversation'): Promise<void> {
    this.target = target;
  }
}

class StoreService extends DriveService {
  status = 200;
  reads = 0;
  version = 1;
  added: string[] = [];
  batches: number[] = [];

  async listSpaces(): Promise<DriveSpace[]> {
    const personal = space();
    personal.key = 'personal';
    return [personal, space()];
  }

  async snapshot(key: string): Promise<DriveSnapshot> {
    this.reads++;
    if (this.status !== 200) {
      throw new ApiError(this.status, this.status === 0 ? 'network_error' : 'forbidden', '请求失败');
    }
    const info = space();
    info.key = key;
    info.version = this.version;
    return { space: info, nodes: [fileNode()] };
  }

  async addFiles(key: string, request: AddDriveFilesRequest): Promise<DriveMutation> {
    this.added.push(request.files[0].fileId);
    return { ids: ['n1'], version: ++this.version };
  }

  async deleteNodes(key: string, request: DriveNodeIds): Promise<DriveMutation> {
    this.batches.push(request.ids.length);
    return { ids: request.ids, version: ++this.version };
  }
}

class StoreFiles extends ChatFileManager {
  calls: string[] = [];

  nameFromUri(uri: string): string {
    return uri;
  }

  async stageUriForUpload(uri: string, limits: ChatFileLimits, preferredKind?: 'image' | 'file',
    preferredName?: string): Promise<StagedUploadFile> {
    this.calls.push('stage-' + preferredKind + '-' + preferredName);
    return { localPath: uri, name: uri, kind: 'file', size: 17, sha256: HASH, mime: 'image/png' };
  }

  async uploadStagedFile(file: PendingChatAttachment, limits: ChatFileLimits,
    onProgress?: TransferProgressCallback): Promise<ChatUploadedFile> {
    onProgress?.(8, 17);
    if (file.name === 'bad') {
      throw new ApiError(400, 'failed', '上传失败');
    }
    return {
      id: 'saved-' + file.name, name: file.name, kind: 'image', size: 17, mime: 'image/png', sha256: HASH,
      deduplicated: true
    };
  }

  cleanupStagedFile(path: string): void {
    this.calls.push('clean-' + path);
  }

  async ensureDriveNodeFile(key: string, nodeId: string, target: ChatFileDownload): Promise<string> {
    this.calls.push(target.thumbnail ? 'thumbnail' : 'original');
    if (target.thumbnail) {
      throw new ApiError(404, 'not_found', '缩略图不存在');
    }
    return 'cache/' + target.sha256;
  }
}

class StoreRuntime implements DriveRuntime {
  prefs = new DriveTestPrefs();
  service = new StoreService(new ApiClient());
  files = new StoreFiles(new ChatService(new ApiClient()), this.service);

  hasActiveAccount(): boolean {
    return true;
  }

  getPrefs(): AppPrefs {
    return this.prefs;
  }

  getDriveService(): DriveService {
    return this.service;
  }

  getChatFileManager(): ChatFileManager {
    return this.files;
  }
}

export default function driveServiceTest(): void {
  describe('DriveService', (): void => {
    it('loadsSpaceSnapshotAndTrashWithLargeJsonOffload', 0, async (): Promise<void> => {
      const api = new DriveTestApi();
      const service = new DriveService(api);
      api.response = [space()];
      expect((await service.listSpaces())[0].key).assertEqual('c1');
      expect(api.path).assertEqual('/drive/spaces');
      const snapshot: DriveSnapshot = { space: space(), nodes: [fileNode()] };
      api.response = snapshot;
      expect((await service.snapshot('c1')).nodes[0].file?.thumbnailSha256).assertEqual(THUMB);
      expect(api.path).assertEqual(ROOT + '/snapshot');
      expect(api.offload).assertTrue();
      const deleted = fileNode();
      deleted.deletedAt = TIME;
      deleted.deletedByName = '乙';
      api.response = [deleted];
      expect((await service.trash('c1'))[0].deletedByName).assertEqual('乙');
      expect(api.path).assertEqual(ROOT + '/trash');
      expect(new AppPrefs().getSnapshot().driveSaveTarget).assertEqual('conversation');
    });

    it('usesTypedRequestsForAllMutationsAndTaggedImportSources', 0, async (): Promise<void> => {
      const api = new DriveTestApi();
      const service = new DriveService(api);
      const mutation: DriveMutation = { ids: ['n1'], version: 2 };
      api.response = mutation;
      expect((await service.createFolder('c1', { parentId: null, name: '目录' })).version).assertEqual(2);
      expect(api.path).assertEqual(ROOT + '/folders');
      expect(api.body).assertEqual('{"parentId":null,"name":"目录"}');
      await service.addFiles('c1', { parentId: 'n1', files: [{ fileId: 'f1', name: '图.png' }] });
      expect(api.path).assertEqual(ROOT + '/files');
      expect(api.body).assertEqual('{"parentId":"n1","files":[{"fileId":"f1","name":"图.png"}]}');
      const message: DriveImportMessageSource = { type: 'message', conversationId: 'c1', messageId: 2 };
      const favorite: DriveImportFavoriteSource = { type: 'favorite', favoriteId: 3 };
      const source: DriveImportNodeSource = { type: 'node', spaceKey: 'personal', nodeId: 'n2' };
      await service.importFiles('c1', { parentId: null, sources: [message, favorite, source] });
      expect(api.path).assertEqual(ROOT + '/import');
      expect(api.body).assertEqual('{"parentId":null,"sources":[{"type":"message","conversationId":"c1","messageId":2},' +
        '{"type":"favorite","favoriteId":3},{"type":"node","spaceKey":"personal","nodeId":"n2"}]}');
      await service.renameNode('c1', 'n1', { name: '新名' });
      expect(api.path).assertEqual(ROOT + '/nodes/n1');
      expect(api.method).assertEqual('PATCH');
      expect(api.body).assertEqual('{"name":"新名"}');
      await service.moveNodes('c1', { ids: ['n1'], parentId: null });
      expect(api.path).assertEqual(ROOT + '/nodes/move');
      expect(api.body).assertEqual('{"ids":["n1"],"parentId":null}');
      await service.deleteNodes('c1', { ids: ['n1'] });
      expect(api.path).assertEqual(ROOT + '/nodes/delete');
      await service.restoreNodes('c1', { ids: ['n1'] });
      expect(api.path).assertEqual(ROOT + '/trash/restore');
      await service.purgeNodes('c1', { ids: ['n1'] });
      expect(api.path).assertEqual(ROOT + '/trash/purge');
      expect(api.method).assertEqual('POST');
      expect(api.body).assertEqual('{"ids":["n1"]}');
    });

    it('encodesSearchAndValidatesConversationScope', 0, async (): Promise<void> => {
      const api = new DriveTestApi();
      const service = new DriveService(api);
      api.response = page();
      const result = await service.chatFiles('c1', { q: ' A +图* ', kind: 'image', beforeId: 8, limit: 101 });
      expect(api.path).assertEqual(ROOT + '/chat-files?q=A%20%2B%E5%9B%BE%2A&kind=image&beforeId=8&limit=100');
      expect(result.messages[0].attachment?.sha256).assertEqual(HASH);
      await service.chatFiles('c1', { q: ' ', kind: '' });
      expect(api.path).assertEqual(ROOT + '/chat-files');
      invalid(() => { validateDriveChatFiles(result, 'c2'); });
      result.messages[0].attachment = null;
      invalid(() => { validateDriveChatFiles(result, 'c1'); });
    });

    it('downloadsThumbnailsOriginalsAndLargeFiles', 0, async (): Promise<void> => {
      const api = new DriveTestApi();
      const service = new DriveService(api);
      await service.downloadNode('c1', 'n1', true);
      expect(api.path).assertEqual(ROOT + '/nodes/n1/file?thumbnail=true');
      await service.downloadNode('c1', 'n1', false);
      expect(api.path).assertEqual(ROOT + '/nodes/n1/file');
      await service.downloadNodeToPath('personal', 'n1', 'cache.part');
      expect(api.path).assertEqual('/drive/spaces/personal/nodes/n1/file');
      expect(api.localPath).assertEqual('cache.part');
    });

    it('rejectsMalformedResponsesAndCrossSpaceSnapshots', 0, (): void => {
      const badSpace = space();
      badSpace.usedBytes = -1;
      invalid(() => { validateDriveSpaces([badSpace]); });
      invalid(() => { validateDriveMutation({ version: 1.1, ids: [] }); });
      invalid(() => { validateDriveMutation({ version: 1, ids: [''] }); });
      const snapshot: DriveSnapshot = { space: space(), nodes: [fileNode()] };
      invalid(() => { validateDriveSnapshot(snapshot, 'personal'); });
      snapshot.nodes[0].source = { conversationId: 'c1', messageId: 0 };
      invalid(() => { validateDriveSnapshot(snapshot, 'c1'); });
      const file = attachment();
      file.sha256 = 'bad';
      invalid(() => { validateDriveTrash([fileNode(file)]); });
      const folder = fileNode();
      folder.kind = 'folder';
      invalid(() => { validateDriveTrash([folder]); });
      folder.file = null;
      expect(validateDriveTrash([folder]).length).assertEqual(1);
    });

    it('normalizesThumbnailsAndAcceptsCleanedFilesWithoutMimeOrHash', 0, (): void => {
      const file = attachment();
      file.thumbnailSha256 = HASH;
      expect(validateDriveTrash([fileNode(file)])[0].file?.thumbnailSha256).assertNull();
      file.thumbnailSha256 = 'bad';
      expect(validateDriveTrash([fileNode(file)])[0].file?.thumbnailSha256).assertNull();
      file.available = false;
      file.mime = '';
      file.sha256 = '';
      file.thumbnailSha256 = THUMB;
      const snapshot: DriveSnapshot = { space: space(), nodes: [fileNode(file)] };
      expect(validateDriveSnapshot(snapshot, 'c1').nodes[0].file?.available).assertFalse();
      expect(file.thumbnailSha256).assertNull();
      const files = page();
      files.messages[0].attachment = file;
      expect(validateDriveChatFiles(files, 'c1').messages[0].attachment?.available).assertFalse();
      file.id = '';
      invalid(() => { validateDriveTrash([fileNode(file)]); });
    });

    it('parsesDriveFramesAndRejectsUnsafeVersions', 0, (): void => {
      const parser = new SseLineParser();
      parser.pushText('event: drive\ndata: {"key":"public-');
      const frame = parser.pushText('lobby","version":42}\n\n')[0];
      expect(frame.event).assertEqual('drive');
      expect(parseDriveEvent(frame.data)?.key).assertEqual('public-lobby');
      expect(parseDriveEvent(frame.data)?.version).assertEqual(42);
      for (const raw of ['{', 'null', '{"key":"","version":0}', '{"key":"c","version":-1}',
        '{"key":"c","version":9007199254740992}', '{"key":"c","version":"1"}']) {
        expect(parseDriveEvent(raw)).assertNull();
      }
    });
  });

  describe('DriveStore', (): void => {
    it('keepsPickerAndCurrentSpaceSeparateAndInvalidatesOlderVersions', 0, async (): Promise<void> => {
      const runtime = new StoreRuntime();
      const store = new DriveStore(runtime);
      runtime.prefs.enabled = false;
      await store.init();
      expect(store.phase).assertEqual('unsupported');
      expect(runtime.service.reads).assertEqual(0);
      runtime.prefs.enabled = true;
      await store.init();
      expect(store.phase).assertEqual('ready');
      await store.loadSnapshot('c1');
      expect(store.currentSnapshot?.space.key).assertEqual('personal');
      store.handleDriveEvent({ key: 'c1', version: 1 });
      expect(store.getSnapshotFor('c1')?.space.version).assertEqual(1);
      store.handleDriveEvent({ key: 'c1', version: 2 });
      expect(store.getSnapshotFor('c1')).assertNull();
      store.handleDriveEvent(null);
      expect(runtime.service.reads).assertEqual(3);
      store.reset();
    });

    it('preservesOfflineDataButDropsForbiddenAndLateSnapshots', 0, async (): Promise<void> => {
      const runtime = new StoreRuntime();
      const store = new DriveStore(runtime);
      await store.init();
      await store.openSpace('c1');
      runtime.service.status = 0;
      await store.refreshCurrentSpace();
      expect(store.online).assertFalse();
      expect(store.currentSnapshot?.space.key).assertEqual('c1');
      runtime.service.status = 403;
      await store.refreshCurrentSpace();
      expect(store.currentSnapshot).assertNull();
      expect(store.getSnapshotFor('c1')).assertNull();
      expect(store.snapshotError).assertEqual('请求失败');
      runtime.service.status = 200;
      const late = store.refreshCurrentSpace();
      store.reset();
      await late;
      expect(store.phase).assertEqual('idle');
      expect(store.currentSnapshot).assertNull();
      expect(store.getSnapshotFor('c1')).assertNull();
    });

    it('refreshesVersionsAfterBatchesAndRemembersOnlyTargetType', 0, async (): Promise<void> => {
      const runtime = new StoreRuntime();
      const store = new DriveStore(runtime);
      await store.init();
      const ids: string[] = [];
      for (let i = 0; i < 101; i++) {
        ids.push('n' + i);
      }
      await store.deleteNodes('personal', ids);
      expect(runtime.service.batches.join(',')).assertEqual('100,1');
      expect(store.currentSnapshot?.space.version).assertEqual(3);
      store.rememberTargetSpace('personal');
      expect(store.getPreferredTargetSpace('c1')).assertEqual('personal');
      store.rememberTargetSpace('c1');
      expect(runtime.prefs.target).assertEqual('conversation');
      expect(store.getPreferredTargetSpace('c2')).assertEqual('c2');
      expect(store.getPreferredTargetSpace(null)).assertEqual('personal');
      store.reset();
    });

    it('serializesUploadsAndCleansBothSuccessfulAndFailedStaging', 0, async (): Promise<void> => {
      const runtime = new StoreRuntime();
      const store = new DriveStore(runtime);
      await store.init();
      const first = store.uploadUris('personal', null, ['bad']);
      const next = store.uploadUris('personal', null, ['ok.png']);
      await Promise.all([first, next]);
      expect(runtime.files.calls.join(',')).assertEqual('stage-file-bad,clean-bad,stage-file-ok.png,clean-ok.png');
      expect(runtime.service.added.join(',')).assertEqual('saved-ok.png');
      expect(store.uploads.length).assertEqual(1);
      expect(store.uploads[0].progress).assertNull();
      expect(store.uploads[0].error).assertEqual('上传失败');
      store.dismissUpload(store.uploads[0].id);
      expect(store.uploads.length).assertEqual(0);
      store.reset();
    });

    it('fallsBackToOriginalWhenThumbnailIsMissing', 0, async (): Promise<void> => {
      const runtime = new StoreRuntime();
      const store = new DriveStore(runtime);
      expect(await store.resolveNodeImageHash('c1', fileNode(), true)).assertEqual(HASH);
      expect(runtime.files.calls.join(',')).assertEqual('thumbnail,original');
      expect(store.fileCacheRevision).assertEqual(1);
    });
  });
}
