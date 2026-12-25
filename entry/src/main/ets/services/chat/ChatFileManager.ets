import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import {
  CacheFileEntry, chatDownloadKey, ChatFileDownload, detectImageMime, isSha256Hex, normalizeFileName, resolveAttachmentKind,
  selectCacheFilesToPrune, validateAttachmentSize
} from '../../common/chatFiles';
import { CHAT_FILE_CACHE_MAX_BYTES, DEFAULT_CHAT_FILE_MAX_BYTES } from '../../common/constants';
import { Logger } from '../../common/logger';
import { generateUuidV4 } from '../../common/time';
import {
  ChatFileLimits, ChatFileLookupRequest, ChatUploadedFile, PendingChatAttachment, TransferProgressCallback
} from '../../models/chatModels';
import { ChatMessageType } from '../../models/kinds';
import { DriveService } from '../drive/DriveService';
import { ApiError, DownloadCancelSignal } from '../http/ApiClient';
import { copyFile, writeAll } from '../fileTransfer';
import { cacheEntries, ensureDirectory, sha256Hex, unlinkIfPresent } from './chatCache';
import { ChatService } from './ChatService';

const CHUNK_BYTES = 256 * 1024;
const IMAGE_HEAD_BYTES = 32;
const NOT_FOUND = 13900002;
const OCTET_STREAM = 'application/octet-stream';

export interface StagedUploadFile {
  localPath: string;
  name: string;
  size: number;
  sha256: string;
  mime: string;
  kind: 'image' | 'file';
}

export interface ChatFileCacheStats {
  fileCount: number;
  totalBytes: number;
}

// 仅下载路由不同，消息、收藏、微盘与微盘分享共用同一套摘要校验、单飞与缓存。
export interface ChatFileRoute {
  conversationId: string;
  messageId: number;
  favoriteId: number;
  driveKey?: string;
  driveNodeId?: string;
  shareCode?: string;
  shareToken?: string;
  shareNodeId?: string;
}

interface ChatFileDownloadFlight {
  route: ChatFileRoute;
  size?: number;
  cancelSignal: DownloadCancelSignal | null;
  listeners: Set<TransferProgressCallback>;
  result: Promise<string>;
}

function sameChatFileRoute(left: ChatFileRoute, right: ChatFileRoute): boolean {
  return left.conversationId === right.conversationId && left.messageId === right.messageId &&
    left.favoriteId === right.favoriteId && left.driveKey === right.driveKey && left.driveNodeId === right.driveNodeId &&
    left.shareCode === right.shareCode && left.shareToken === right.shareToken && left.shareNodeId === right.shareNodeId;
}

export class ChatFileManager {
  private readonly chat: ChatService;
  private readonly drive: DriveService;
  private cacheDir = '';
  private uploadDir = '';
  private session = 0;
  private cacheGeneration = 0;
  private startup: Promise<void> = Promise.resolve();
  private cacheQueue: Promise<void> = Promise.resolve();
  private readonly downloads = new Map<string, ChatFileDownloadFlight>();

  constructor(chat: ChatService, drive: DriveService) {
    this.drive = drive;
    this.chat = chat;
  }

  init(cacheDir: string): void {
    if (this.cacheDir.length > 0) {
      return;
    }
    this.cacheDir = cacheDir + '/chat-files';
    this.uploadDir = cacheDir + '/chat-uploads';
    this.startup = this.removeAbandonedTransfers().catch(() => {
      Logger.warn('ChatFileManager', '清理上次遗留的聊天传输文件失败');
    });
  }

  resetSession(): void {
    this.session++;
    this.cancelAllDownloads();
    this.downloads.clear();
  }

  cancelAllDownloads(): void {
    this.downloads.forEach((flight: ChatFileDownloadFlight): void => {
      flight.cancelSignal?.cancel();
    });
  }

  async stageUriForUpload(uri: string, limits: ChatFileLimits, preferredKind?: 'image' | 'file',
    preferredName?: string): Promise<StagedUploadFile> {
    this.requireInitialized();
    await this.startup;
    await ensureDirectory(this.uploadDir);
    const localPath = this.temporaryPath();
    const name = normalizeFileName(preferredName ?? this.nameFromUri(uri));
    const head = new Uint8Array(IMAGE_HEAD_BYTES);
    const md = cryptoFramework.createMd('SHA256');
    let size = 0;
    try {
      const source = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
      try {
        const dest = await fileIo.open(localPath, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE);
        try {
          const buffer = new ArrayBuffer(CHUNK_BYTES);
          for (let length = await fileIo.read(source.fd, buffer); length > 0;
            length = await fileIo.read(source.fd, buffer)) {
            const bytes = new Uint8Array(buffer, 0, length);
            const headLength = Math.min(length, IMAGE_HEAD_BYTES - size);
            if (headLength > 0) {
              head.set(bytes.subarray(0, headLength), size);
            }
            size += length;
            this.requireSize(preferredKind ?? 'file', size, limits);
            await md.update({ data: bytes });
            await writeAll(dest.fd, buffer, length);
          }
        } finally {
          await fileIo.close(dest);
        }
      } finally {
        await fileIo.close(source);
      }
      const actualHead = head.subarray(0, Math.min(size, IMAGE_HEAD_BYTES));
      const mime = detectImageMime(actualHead);
      const kind = preferredKind ?? resolveAttachmentKind(name, size, limits, actualHead);
      this.requireSize(kind, size, limits);
      if (kind === 'image' && mime === null) {
        throw new ApiError(0, 'unsupported_image', '该文件不是可直接显示的图片，请作为文件发送');
      }
      const sha256 = this.toHex((await md.digest()).data);
      return { localPath: localPath, name: name, size: size, sha256: sha256, mime: mime ?? OCTET_STREAM, kind: kind };
    } catch (error) {
      await this.removeTemporaryFile(localPath);
      throw error as Error;
    }
  }

  async uploadStagedFile(attachment: PendingChatAttachment, limits: ChatFileLimits,
    onProgress?: TransferProgressCallback): Promise<ChatUploadedFile> {
    const session = this.session;
    const generation = this.cacheGeneration;
    this.requireInitialized();
    this.requireSize(attachment.kind, attachment.size, limits);
    if (!this.isStagedPath(attachment.localPath) || !isSha256Hex(attachment.sha256)) {
      throw new ApiError(0, 'invalid_chat_file', '待发送文件无效');
    }
    const lookup: ChatFileLookupRequest = {
      sha256: attachment.sha256, size: attachment.size, name: attachment.name
    };
    let uploaded = attachment.uploaded ?? await this.chat.lookupFile(lookup);
    this.requireSession(session);
    if (uploaded === null) {
      uploaded = await this.chat.uploadFile(attachment.localPath, attachment.name, attachment.sha256, attachment.size,
        onProgress);
      this.requireSession(session);
    }
    if (uploaded.sha256 !== attachment.sha256 || uploaded.size !== attachment.size) {
      throw this.integrityError();
    }
    if (attachment.kind === 'image' && uploaded.kind !== ChatMessageType.IMAGE) {
      throw new ApiError(0, 'unsupported_image', '该文件不是可直接显示的图片，请作为文件发送');
    }
    onProgress?.(attachment.size, attachment.size);
    try {
      if (session === this.session && generation === this.cacheGeneration) {
        await this.withCacheLock<void>(async () => {
          if (session === this.session && generation === this.cacheGeneration) {
            await this.cacheUploadedFile(attachment);
          }
        });
      }
    } catch (error) {
      Logger.warn('ChatFileManager', '已上传的聊天文件写入本机缓存失败');
    }
    this.requireSession(session);
    return uploaded;
  }

  async ensureDownloadedFile(conversationId: string, messageId: number, target: ChatFileDownload,
    favoriteId: number = 0, onProgress?: TransferProgressCallback,
    cancelSignal?: DownloadCancelSignal): Promise<string> {
    const route: ChatFileRoute = { conversationId: conversationId, messageId: messageId, favoriteId: favoriteId };
    return this.ensureRouteFile(route, target, onProgress, cancelSignal);
  }

  ensureDriveNodeFile(key: string, nodeId: string, target: ChatFileDownload,
    onProgress?: TransferProgressCallback, cancelSignal?: DownloadCancelSignal): Promise<string> {
    const route: ChatFileRoute = {
      conversationId: '', messageId: 0, favoriteId: 0, driveKey: key, driveNodeId: nodeId
    };
    return this.ensureRouteFile(route, target, onProgress, cancelSignal);
  }

  ensureSharedNodeFile(code: string, token: string, nodeId: string, target: ChatFileDownload,
    onProgress?: TransferProgressCallback, cancelSignal?: DownloadCancelSignal): Promise<string> {
    const route: ChatFileRoute = {
      conversationId: '', messageId: 0, favoriteId: 0, shareCode: code, shareToken: token, shareNodeId: nodeId
    };
    return this.ensureRouteFile(route, target, onProgress, cancelSignal);
  }

  private async ensureRouteFile(route: ChatFileRoute, target: ChatFileDownload,
    onProgress?: TransferProgressCallback, cancelSignal?: DownloadCancelSignal): Promise<string> {
    this.requireInitialized();
    const sha256 = target.sha256;
    if (!isSha256Hex(sha256) || (!target.thumbnail &&
      (target.size === undefined || !Number.isSafeInteger(target.size) || target.size <= 0))) {
      throw new ApiError(0, 'invalid_chat_file', '附件信息无效');
    }
    const key = chatDownloadKey(target);
    const existing = this.downloads.get(key);
    if (existing !== undefined) {
      if (existing.size !== target.size) {
        throw this.integrityError();
      }
      if (onProgress !== undefined) {
        existing.listeners.add(onProgress);
      }
      const session = this.session;
      const generation = this.cacheGeneration;
      try {
        return await existing.result;
      } catch (error) {
        this.requireDownloadRevision(session, generation);
        if (error instanceof ApiError && (error.statusCode === 403 || error.statusCode === 404) && target.available &&
          !sameChatFileRoute(existing.route, route)) {
          // 原路由失效时，相同内容仍可能通过另一条消息或微盘节点访问。
          return this.ensureRouteFile(route, target, onProgress, cancelSignal);
        }
        throw error as Error;
      } finally {
        if (onProgress !== undefined) {
          existing.listeners.delete(onProgress);
        }
      }
    }
    const listeners = new Set<TransferProgressCallback>();
    if (onProgress !== undefined) {
      listeners.add(onProgress);
    }
    const broadcastProgress: TransferProgressCallback | undefined =
      onProgress !== undefined || cancelSignal !== undefined ?
        (received: number, total: number): void => {
          listeners.forEach((listener: TransferProgressCallback): void => {
            listener(received, total);
          });
        } : undefined;
    const effectiveSignal = cancelSignal ?? null;
    const flight: ChatFileDownloadFlight = {
      route: route,
      size: target.size,
      cancelSignal: effectiveSignal,
      listeners: listeners,
      result: this.downloadFile(route, target, broadcastProgress, effectiveSignal ?? undefined)
    };
    this.downloads.set(key, flight);
    try {
      return await flight.result;
    } finally {
      if (this.downloads.get(key) === flight) {
        this.downloads.delete(key);
      }
    }
  }

  getCachedFilePath(sha256: string): string | null {
    if (this.cacheDir.length === 0 || !isSha256Hex(sha256)) {
      return null;
    }
    const path = this.cacheDir + '/' + sha256;
    try {
      return fileIo.statSync(path).isFile() ? path : null;
    } catch (error) {
      return null;
    }
  }

  async copyFileToUri(srcPath: string, destUri: string): Promise<void> {
    const sha256 = srcPath.slice(this.cacheDir.length + 1);
    if (this.getCachedFilePath(sha256) !== srcPath) {
      throw new ApiError(0, 'invalid_chat_file', '缓存文件不存在');
    }
    await this.withCacheLock<void>(() => copyFile(srcPath, destUri));
  }

  cleanupStagedFile(localPath: string): void {
    if (this.isStagedPath(localPath)) {
      this.removeTemporaryFile(localPath).catch(() => {});
    }
  }

  async getCacheStats(): Promise<ChatFileCacheStats> {
    this.requireInitialized();
    return this.withCacheLock<ChatFileCacheStats>(async (): Promise<ChatFileCacheStats> => {
      const entries = await cacheEntries(this.cacheDir);
      return { fileCount: entries.length, totalBytes: entries.reduce(
        (sum: number, entry: CacheFileEntry): number => sum + entry.size, 0) };
    });
  }

  async clearCache(): Promise<void> {
    this.requireInitialized();
    this.cacheGeneration++;
    this.cancelAllDownloads();
    this.downloads.clear();
    await this.withCacheLock<void>(async () => {
      for (const entry of await cacheEntries(this.cacheDir)) {
        await unlinkIfPresent(this.cacheDir + '/' + entry.name);
      }
    });
  }

  private async downloadFile(route: ChatFileRoute, target: ChatFileDownload,
    onProgress?: TransferProgressCallback, cancelSignal?: DownloadCancelSignal): Promise<string> {
    const session = this.session;
    const generation = this.cacheGeneration;
    const sha256 = target.sha256;
    const path = this.cacheDir + '/' + sha256;
    const cached = await this.withCacheLock<boolean>(() => this.verifyCacheEntry(path, target.size, sha256));
    this.requireDownloadRevision(session, generation);
    if (cached) {
      if (target.size !== undefined) {
        onProgress?.(target.size, target.size);
      }
      return path;
    }
    if (!target.available) {
      throw new ApiError(404, 'chat_file_unavailable', '文件已被清理');
    }
    await this.startup;
    await ensureDirectory(this.uploadDir);
    const temporary = this.temporaryPath();
    try {
      this.requireDownloadRevision(session, generation);
      if (cancelSignal?.isCancelled() === true) {
        throw new ApiError(0, 'download_cancelled', '已取消');
      }
      await this.writeDownloadedFile(route, target, temporary, onProgress, cancelSignal);
      if (cancelSignal?.isCancelled() === true) {
        throw new ApiError(0, 'download_cancelled', '已取消');
      }
      await this.withCacheLock<void>(async () => {
        this.requireDownloadRevision(session, generation);
        await this.commitCacheFile(temporary, sha256);
      });
      this.requireDownloadRevision(session, generation);
      return path;
    } catch (error) {
      this.requireDownloadRevision(session, generation);
      throw error as Error;
    } finally {
      await this.removeTemporaryFile(temporary);
    }
  }

  private async writeDownloadedFile(route: ChatFileRoute, target: ChatFileDownload, temporary: string,
    onProgress?: TransferProgressCallback, cancelSignal?: DownloadCancelSignal): Promise<void> {
    const useStreaming = !target.thumbnail &&
      (onProgress !== undefined || cancelSignal !== undefined ||
        (target.size !== undefined && target.size > DEFAULT_CHAT_FILE_MAX_BYTES));
    if (useStreaming) {
      const totalSize = target.size ?? 0;
      let lastReportAt = 0;
      const throttled: TransferProgressCallback | undefined = onProgress === undefined ? undefined :
        (received: number, total: number): void => {
          const effectiveTotal = totalSize > 0 ? totalSize : total;
          const current = Date.now();
          if (received === 0 || (effectiveTotal > 0 && received >= effectiveTotal) || current - lastReportAt >= 100) {
            lastReportAt = current;
            onProgress(received, effectiveTotal);
          }
        };
      throttled?.(0, totalSize);
      const headers = route.shareCode !== undefined && route.shareToken !== undefined && route.shareNodeId !== undefined ?
        await this.drive.downloadSharedNodeToPath(route.shareCode, route.shareNodeId, route.shareToken, temporary,
          throttled, cancelSignal) :
        route.driveKey !== undefined && route.driveNodeId !== undefined ?
          await this.drive.downloadNodeToPath(route.driveKey, route.driveNodeId, temporary, throttled, cancelSignal) :
          route.favoriteId > 0 ?
            await this.chat.downloadFavoriteFileToPath(route.favoriteId, temporary, throttled, cancelSignal) :
            await this.chat.downloadMessageFileToPath(route.conversationId, route.messageId, temporary, throttled,
              cancelSignal);
      if (cancelSignal?.isCancelled() === true) {
        throw new ApiError(0, 'download_cancelled', '已取消');
      }
      const size = (await fileIo.stat(temporary)).size;
      if ((target.size !== undefined && size !== target.size) || !this.headerMatches(headers.contentSha256, target.sha256) ||
        await this.hashFile(temporary) !== target.sha256) {
        throw this.integrityError();
      }
      onProgress?.(size, totalSize > 0 ? totalSize : size);
      return;
    }
    const response = route.shareCode !== undefined && route.shareToken !== undefined && route.shareNodeId !== undefined ?
      await this.drive.downloadSharedNode(route.shareCode, route.shareNodeId, route.shareToken, target.thumbnail) :
      route.driveKey !== undefined && route.driveNodeId !== undefined ?
        await this.drive.downloadNode(route.driveKey, route.driveNodeId, target.thumbnail) : route.favoriteId > 0 ?
        await this.chat.downloadFavoriteFile(route.favoriteId, target.thumbnail) :
        await this.chat.downloadMessageFile(route.conversationId, route.messageId, target.thumbnail);
    if ((target.size !== undefined && response.data.byteLength !== target.size) ||
      (target.thumbnail && detectImageMime(new Uint8Array(response.data)) !== 'image/jpeg') ||
      !this.headerMatches(response.contentSha256, target.sha256)) {
      throw this.integrityError();
    }
    if (await sha256Hex(response.data) !== target.sha256) {
      throw this.integrityError();
    }
    const dest = await fileIo.open(temporary, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE);
    try {
      await writeAll(dest.fd, response.data);
    } finally {
      await fileIo.close(dest);
    }
  }

  private headerMatches(value: string, sha256: string): boolean {
    return value.length === 0 || value === sha256;
  }

  private async verifyCacheEntry(path: string, size: number | undefined, sha256: string): Promise<boolean> {
    try {
      const stat = await fileIo.stat(path);
      if (!stat.isFile()) {
        return false;
      }
      if ((size === undefined || stat.size === size) && await this.hashFile(path) === sha256) {
        try {
          fileIo.utimes(path, Date.now());
        } catch (error) {
          Logger.warn('ChatFileManager', '更新聊天文件缓存访问时间失败');
        }
        return true;
      }
      await unlinkIfPresent(path);
    } catch (error) {
      if ((error as BusinessError).code !== NOT_FOUND) {
        Logger.warn('ChatFileManager', '读取聊天文件缓存失败');
      }
    }
    return false;
  }

  private async cacheUploadedFile(attachment: PendingChatAttachment): Promise<void> {
    await ensureDirectory(this.uploadDir);
    const temporary = this.temporaryPath();
    try {
      await copyFile(attachment.localPath, temporary);
      await this.commitCacheFile(temporary, attachment.sha256);
    } finally {
      await this.removeTemporaryFile(temporary);
    }
  }

  private async commitCacheFile(temporary: string, sha256: string): Promise<void> {
    await ensureDirectory(this.cacheDir);
    await fileIo.rename(temporary, this.cacheDir + '/' + sha256);
    try {
      const remove = selectCacheFilesToPrune(await cacheEntries(this.cacheDir), CHAT_FILE_CACHE_MAX_BYTES, sha256);
      for (const name of remove) {
        await unlinkIfPresent(this.cacheDir + '/' + name);
      }
    } catch (error) {
      Logger.warn('ChatFileManager', '裁剪聊天文件缓存失败');
    }
  }

  private async hashFile(path: string): Promise<string> {
    const md = cryptoFramework.createMd('SHA256');
    const source = await fileIo.open(path, fileIo.OpenMode.READ_ONLY);
    try {
      const buffer = new ArrayBuffer(CHUNK_BYTES);
      for (let length = await fileIo.read(source.fd, buffer); length > 0;
        length = await fileIo.read(source.fd, buffer)) {
        await md.update({ data: new Uint8Array(buffer, 0, length) });
      }
      return this.toHex((await md.digest()).data);
    } finally {
      await fileIo.close(source);
    }
  }

  private withCacheLock<T>(operation: () => Promise<T>): Promise<T> {
    const result = this.cacheQueue.then(operation);
    this.cacheQueue = result.then(() => {}, () => {});
    return result;
  }

  private toHex(data: Uint8Array): string {
    return Array.from(data).map((byte: number): string => byte.toString(16).padStart(2, '0')).join('');
  }

  nameFromUri(uri: string): string {
    try {
      return new fileUri.FileUri(uri).name;
    } catch (error) {
      return uri;
    }
  }

  private temporaryPath(): string {
    return this.uploadDir + '/' + generateUuidV4() + '.part';
  }

  private isStagedPath(path: string): boolean {
    return this.uploadDir.length > 0 && path.startsWith(this.uploadDir + '/') &&
      /^[\da-f-]{36}\.part$/.test(path.slice(this.uploadDir.length + 1));
  }

  private async removeAbandonedTransfers(): Promise<void> {
    if (await fileIo.access(this.uploadDir)) {
      for (const name of await fileIo.listFile(this.uploadDir)) {
        const path = this.uploadDir + '/' + name;
        if (this.isStagedPath(path)) {
          await this.removeTemporaryFile(path);
        }
      }
    }
  }

  private async removeTemporaryFile(path: string): Promise<void> {
    try {
      await unlinkIfPresent(path);
    } catch (error) {
      Logger.warn('ChatFileManager', '清理聊天传输临时文件失败');
    }
  }

  private requireInitialized(): void {
    if (this.cacheDir.length === 0) {
      throw new ApiError(0, 'chat_cache_unavailable', '聊天文件缓存尚未初始化');
    }
  }

  private requireSize(kind: 'image' | 'file', size: number, limits: ChatFileLimits): void {
    const detail = validateAttachmentSize(kind, size, limits);
    if (detail.length > 0) {
      throw new ApiError(0, 'invalid_chat_file_size', detail);
    }
  }

  private requireSession(session: number): void {
    if (session !== this.session) {
      throw new ApiError(0, 'session_changed', '会话已切换');
    }
  }

  private requireDownloadRevision(session: number, generation: number): void {
    this.requireSession(session);
    if (generation !== this.cacheGeneration) {
      throw new ApiError(0, 'chat_cache_cleared', '聊天文件缓存已清理');
    }
  }

  private integrityError(): ApiError {
    return new ApiError(0, 'chat_file_integrity', '文件校验失败，请重试');
  }
}
