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
import { ApiError } from '../http/ApiClient';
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

interface ChatFileDownloadFlight {
  conversationId: string;
  messageId: number;
  size?: number;
  result: Promise<string>;
}

export class ChatFileManager {
  private readonly chat: ChatService;
  private cacheDir = '';
  private uploadDir = '';
  private session = 0;
  private cacheGeneration = 0;
  private startup: Promise<void> = Promise.resolve();
  private cacheQueue: Promise<void> = Promise.resolve();
  private readonly downloads = new Map<string, ChatFileDownloadFlight>();

  constructor(chat: ChatService) {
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
    this.downloads.clear();
  }

  async stageUriForUpload(uri: string, limits: ChatFileLimits, preferredKind?: 'image' | 'file',
    preferredName?: string): Promise<StagedUploadFile> {
    this.requireInitialized();
    await this.startup;
    await this.ensureDirectory(this.uploadDir);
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
            await this.writeAll(dest.fd, buffer, length);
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

  async ensureDownloadedFile(conversationId: string, messageId: number, target: ChatFileDownload): Promise<string> {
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
      const session = this.session;
      const generation = this.cacheGeneration;
      try {
        return await existing.result;
      } catch (error) {
        this.requireDownloadRevision(session, generation);
        if (error instanceof ApiError && error.statusCode === 404 && target.available &&
          (existing.conversationId !== conversationId || existing.messageId !== messageId)) {
          // An identical file can still be available through a different message.
          return this.ensureDownloadedFile(conversationId, messageId, target);
        }
        throw error as Error;
      }
    }
    const flight: ChatFileDownloadFlight = {
      conversationId: conversationId, messageId: messageId, size: target.size,
      result: this.downloadFile(conversationId, messageId, target)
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
    await this.withCacheLock<void>(() => this.copyFile(srcPath, destUri, true));
  }

  cleanupStagedFile(localPath: string): void {
    if (this.isStagedPath(localPath)) {
      this.removeTemporaryFile(localPath).catch(() => {});
    }
  }

  async getCacheStats(): Promise<ChatFileCacheStats> {
    this.requireInitialized();
    return this.withCacheLock<ChatFileCacheStats>(async (): Promise<ChatFileCacheStats> => {
      const entries = await this.cacheEntries();
      return { fileCount: entries.length, totalBytes: entries.reduce(
        (sum: number, entry: CacheFileEntry): number => sum + entry.size, 0) };
    });
  }

  async clearCache(): Promise<void> {
    this.requireInitialized();
    this.cacheGeneration++;
    this.downloads.clear();
    await this.withCacheLock<void>(async () => {
      for (const entry of await this.cacheEntries()) {
        await this.unlinkIfPresent(this.cacheDir + '/' + entry.name);
      }
    });
  }

  private async downloadFile(conversationId: string, messageId: number, target: ChatFileDownload): Promise<string> {
    const session = this.session;
    const generation = this.cacheGeneration;
    const sha256 = target.sha256;
    const path = this.cacheDir + '/' + sha256;
    const cached = await this.withCacheLock<boolean>(() => this.verifyCacheEntry(path, target.size, sha256));
    this.requireDownloadRevision(session, generation);
    if (cached) {
      return path;
    }
    if (!target.available) {
      throw new ApiError(404, 'chat_file_unavailable', '文件已被清理');
    }
    await this.startup;
    await this.ensureDirectory(this.uploadDir);
    const temporary = this.temporaryPath();
    try {
      this.requireDownloadRevision(session, generation);
      await this.writeDownloadedFile(conversationId, messageId, target, temporary);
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

  private async writeDownloadedFile(conversationId: string, messageId: number, target: ChatFileDownload,
    temporary: string): Promise<void> {
    if (target.size !== undefined && target.size > DEFAULT_CHAT_FILE_MAX_BYTES) {
      const headers = await this.chat.downloadMessageFileToPath(conversationId, messageId, temporary);
      const size = (await fileIo.stat(temporary)).size;
      if (size !== target.size || !this.headerMatches(headers.contentSha256, target.sha256) ||
        await this.hashFile(temporary) !== target.sha256) {
        throw this.integrityError();
      }
      return;
    }
    const response = await this.chat.downloadMessageFile(conversationId, messageId, target.thumbnail);
    if ((target.size !== undefined && response.data.byteLength !== target.size) ||
      (target.thumbnail && detectImageMime(new Uint8Array(response.data)) !== 'image/jpeg') ||
      !this.headerMatches(response.contentSha256, target.sha256)) {
      throw this.integrityError();
    }
    const md = cryptoFramework.createMd('SHA256');
    await md.update({ data: new Uint8Array(response.data) });
    if (this.toHex((await md.digest()).data) !== target.sha256) {
      throw this.integrityError();
    }
    const dest = await fileIo.open(temporary, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE);
    try {
      await this.writeAll(dest.fd, response.data);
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
      await this.unlinkIfPresent(path);
    } catch (error) {
      if ((error as BusinessError).code !== NOT_FOUND) {
        Logger.warn('ChatFileManager', '读取聊天文件缓存失败');
      }
    }
    return false;
  }

  private async cacheUploadedFile(attachment: PendingChatAttachment): Promise<void> {
    await this.ensureDirectory(this.uploadDir);
    const temporary = this.temporaryPath();
    try {
      await this.copyFile(attachment.localPath, temporary, true);
      await this.commitCacheFile(temporary, attachment.sha256);
    } finally {
      await this.removeTemporaryFile(temporary);
    }
  }

  private async commitCacheFile(temporary: string, sha256: string): Promise<void> {
    await this.ensureDirectory(this.cacheDir);
    await fileIo.rename(temporary, this.cacheDir + '/' + sha256);
    try {
      const remove = selectCacheFilesToPrune(await this.cacheEntries(), CHAT_FILE_CACHE_MAX_BYTES, sha256);
      for (const name of remove) {
        await this.unlinkIfPresent(this.cacheDir + '/' + name);
      }
    } catch (error) {
      Logger.warn('ChatFileManager', '裁剪聊天文件缓存失败');
    }
  }

  private async cacheEntries(): Promise<CacheFileEntry[]> {
    const entries: CacheFileEntry[] = [];
    if (!await fileIo.access(this.cacheDir)) {
      return entries;
    }
    for (const name of await fileIo.listFile(this.cacheDir)) {
      if (isSha256Hex(name)) {
        try {
          const stat = await fileIo.stat(this.cacheDir + '/' + name);
          if (stat.isFile()) {
            const mtimeMs = stat.mtimeNs === undefined ? stat.mtime * 1000 : Number(stat.mtimeNs) / 1000000;
            entries.push({ name: name, size: stat.size, mtimeMs: mtimeMs });
          }
        } catch (error) {
          if ((error as BusinessError).code !== NOT_FOUND) {
            throw error as Error;
          }
        }
      }
    }
    return entries;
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

  private async copyFile(src: string, dest: string, create: boolean = false): Promise<void> {
    const source = await fileIo.open(src, fileIo.OpenMode.READ_ONLY);
    try {
      const mode = fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC | (create ? fileIo.OpenMode.CREATE : 0);
      const target = await fileIo.open(dest, mode);
      try {
        const buffer = new ArrayBuffer(CHUNK_BYTES);
        for (let length = await fileIo.read(source.fd, buffer); length > 0;
          length = await fileIo.read(source.fd, buffer)) {
          await this.writeAll(target.fd, buffer, length);
        }
      } finally {
        await fileIo.close(target);
      }
    } finally {
      await fileIo.close(source);
    }
  }

  private async writeAll(fd: number, data: ArrayBuffer, length: number = data.byteLength): Promise<void> {
    let written = 0;
    while (written < length) {
      const buffer = written === 0 ? data : data.slice(written, length);
      const count = await fileIo.write(fd, buffer, { length: length - written });
      if (count <= 0) {
        throw new ApiError(0, 'chat_file_write_failed', '写入聊天文件失败');
      }
      written += count;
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

  private nameFromUri(uri: string): string {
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

  private async ensureDirectory(path: string): Promise<void> {
    if (!await fileIo.access(path)) {
      try {
        await fileIo.mkdir(path, true);
      } catch (error) {
        if (!await fileIo.access(path)) {
          throw error as Error;
        }
      }
    }
  }

  private async removeTemporaryFile(path: string): Promise<void> {
    try {
      await this.unlinkIfPresent(path);
    } catch (error) {
      Logger.warn('ChatFileManager', '清理聊天传输临时文件失败');
    }
  }

  private async unlinkIfPresent(path: string): Promise<void> {
    try {
      await fileIo.unlink(path);
    } catch (error) {
      if ((error as BusinessError).code !== NOT_FOUND) {
        throw error as Error;
      }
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
