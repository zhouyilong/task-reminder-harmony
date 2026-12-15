import { fileIo } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import {
  AvatarCropState, AvatarImageSize, compositeAlphaOnWhite, compositePremultipliedOnWhite, detectAvatarMime, resolveAvatarSourceRect
} from '../../common/avatarCrop';
import { CacheFileEntry, isSha256Hex, selectCacheFilesToPrune } from '../../common/chatFiles';
import { AVATAR_MAX_BYTES, AVATAR_OUTPUT_SIZE, CHAT_AVATAR_CACHE_MAX_BYTES } from '../../common/constants';
import { Logger } from '../../common/logger';
import { generateUuidV4 } from '../../common/time';
import { writeAll } from '../fileTransfer';
import { ApiError } from '../http/ApiClient';
import { cacheEntries, ensureDirectory, sha256Hex, unlinkIfPresent } from './chatCache';
import { ChatFileCacheStats } from './ChatFileManager';
import { ChatService } from './ChatService';

export interface EncodedAvatar {
  data: ArrayBuffer;
  mime: string;
  sha256: string;
}

const JPEG = 'image/jpeg';
const DECODE_EDGE = 1600;
const ORIENTATIONS: string[] = [
  '', 'Top-left', 'Top-right', 'Bottom-right', 'Bottom-left', 'Left-top', 'Right-top', 'Right-bottom', 'Left-bottom'
];

async function readOrientation(source: image.ImageSource): Promise<number> {
  try {
    const value = await source.getImageProperty(image.PropertyKey.ORIENTATION);
    return /^[1-8]$/.test(value) ? Number(value) : Math.max(1, ORIENTATIONS.indexOf(value));
  } catch {
    return 1;
  }
}

async function orientPixels(pixels: image.PixelMap, orientation: number): Promise<void> {
  if (orientation === 2 || orientation === 5 || orientation === 7) {
    await pixels.flip(true, false);
  } else if (orientation === 4) {
    await pixels.flip(false, true);
  }
  if (orientation === 3) {
    await pixels.rotate(180);
  } else if (orientation === 6 || orientation === 7) {
    await pixels.rotate(90);
  } else if (orientation === 5 || orientation === 8) {
    await pixels.rotate(270);
  }
}

async function flattenPixels(pixels: image.PixelMap): Promise<void> {
  const info = await pixels.getImageInfo();
  if (info.alphaType === image.AlphaType.OPAQUE) {
    return;
  }
  const data = new ArrayBuffer(pixels.getPixelBytesNumber());
  await pixels.readPixelsToBuffer(data);
  const bytes = new Uint8Array(data);
  if (info.alphaType === image.AlphaType.PREMUL) {
    compositePremultipliedOnWhite(bytes);
  } else {
    compositeAlphaOnWhite(bytes);
  }
  await pixels.writeBufferToPixels(data);
}

async function packAvatar(pixels: image.PixelMap): Promise<EncodedAvatar> {
  const packer = image.createImagePacker();
  try {
    for (const quality of [88, 78, 68, 56]) {
      const options: image.PackingOption = { format: JPEG, quality: quality, needsPackProperties: false };
      const data = await packer.packToData(pixels, options);
      if (data.byteLength > 0 && data.byteLength <= AVATAR_MAX_BYTES) {
        return { data: data, mime: JPEG, sha256: await sha256Hex(data) };
      }
    }
    throw new ApiError(0, 'invalid_avatar_size', '压缩后的头像超过大小限制');
  } finally {
    await packer.release();
  }
}

export class ChatAvatarManager {
  private readonly chat: ChatService;
  private cacheDir = '';
  private revision = 0;
  private queue: Promise<void> = Promise.resolve();
  private readonly downloads = new Map<string, Promise<string>>();

  constructor(chat: ChatService) {
    this.chat = chat;
  }

  init(cacheDir: string): void {
    if (this.cacheDir.length > 0) {
      return;
    }
    this.cacheDir = cacheDir + '/chat-avatars';
    this.withCacheLock<void>(async (): Promise<void> => {
      await ensureDirectory(this.cacheDir);
      for (const name of await fileIo.listFile(this.cacheDir)) {
        if (name.endsWith('.tmp')) {
          await unlinkIfPresent(this.cacheDir + '/' + name);
        }
      }
      await this.trimCache('');
    }).catch(() => Logger.warn('ChatAvatarManager', '清理头像缓存失败'));
  }

  resetSession(): void {
    this.revision++;
    this.downloads.clear();
  }

  getCachedAvatarPath(sha256: string): string | null {
    if (!this.cacheDir || !isSha256Hex(sha256)) {
      return null;
    }
    const path = this.cacheDir + '/' + sha256;
    try {
      const stat = fileIo.statSync(path);
      if (!stat.isFile() || stat.size <= 0 || stat.size > AVATAR_MAX_BYTES) {
        return null;
      }
      const now = Date.now();
      if (now - stat.mtime * 1000 > 1000) {
        try {
          fileIo.utimes(path, now);
        } catch {
          // 缓存可读时，更新时间失败无需重新下载。
        }
      }
      return path;
    } catch {
      return null;
    }
  }

  async ensureAvatarPath(sha256: string): Promise<string> {
    this.requireHash(sha256);
    const existing = this.downloads.get(sha256);
    if (existing !== undefined) {
      return existing;
    }
    const flight = this.loadAvatar(sha256, this.revision);
    this.downloads.set(sha256, flight);
    try {
      return await flight;
    } finally {
      if (this.downloads.get(sha256) === flight) {
        this.downloads.delete(sha256);
      }
    }
  }

  private async loadAvatar(hash: string, revision: number): Promise<string> {
    const cached = await this.withCacheLock<string | null>(async (): Promise<string | null> => {
      this.requireRevision(revision);
      const path = this.getCachedAvatarPath(hash);
      if (path !== null && await this.verifyCachedAvatar(path, hash)) {
        return path;
      }
      return null;
    });
    this.requireRevision(revision);
    if (cached !== null) {
      return cached;
    }
    const response = await this.chat.downloadAvatar(hash);
    this.requireRevision(revision);
    return this.cacheAvatarBytes(hash, response.data);
  }

  private async verifyCachedAvatar(path: string, hash: string): Promise<boolean> {
    try {
      const file = await fileIo.open(path, fileIo.OpenMode.READ_ONLY);
      try {
        const size = (await fileIo.stat(file.fd)).size;
        if (size <= 0 || size > AVATAR_MAX_BYTES) {
          return false;
        }
        const data = new ArrayBuffer(size);
        if (await fileIo.read(file.fd, data) === size && detectAvatarMime(new Uint8Array(data)) !== null &&
          await sha256Hex(data) === hash) {
          return true;
        }
      } finally {
        await fileIo.close(file);
      }
      await unlinkIfPresent(path);
    } catch {
      // 系统可随时回收缓存，按未命中重新获取。
    }
    return false;
  }

  async cacheAvatarBytes(sha256: string, data: ArrayBuffer): Promise<string> {
    this.requireHash(sha256);
    const revision = this.revision;
    if (!data.byteLength || data.byteLength > AVATAR_MAX_BYTES || !detectAvatarMime(new Uint8Array(data)) ||
      await sha256Hex(data) !== sha256) {
      throw new ApiError(0, 'avatar_integrity', '头像内容校验失败');
    }
    return this.withCacheLock<string>(async (): Promise<string> => {
      this.requireRevision(revision);
      await ensureDirectory(this.cacheDir);
      const path = this.cacheDir + '/' + sha256;
      const temp = path + '.' + generateUuidV4() + '.tmp';
      try {
        const file = await fileIo.open(temp, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY);
        try {
          await writeAll(file.fd, data);
        } finally {
          await fileIo.close(file);
        }
        this.requireRevision(revision);
        await fileIo.rename(temp, path);
      } finally {
        await unlinkIfPresent(temp).catch(() => {});
      }
      await this.trimCache(sha256);
      this.requireRevision(revision);
      return path;
    });
  }

  getImageSize(uri: string): Promise<AvatarImageSize> {
    return this.withSource<AvatarImageSize>(uri, async (source: image.ImageSource): Promise<AvatarImageSize> => {
      const size = (await source.getImageInfo()).size;
      const rotated = await readOrientation(source) >= 5;
      return { width: rotated ? size.height : size.width, height: rotated ? size.width : size.height };
    });
  }

  encodeCroppedAvatar(uri: string, frame: number, crop: AvatarCropState): Promise<EncodedAvatar> {
    return this.withSource<EncodedAvatar>(uri, async (source: image.ImageSource): Promise<EncodedAvatar> => {
      const size = (await source.getImageInfo()).size;
      const ratio = Math.min(1, DECODE_EDGE / Math.max(size.width, size.height));
      const options: image.DecodingOptions = {
        editable: true, desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredSize: {
          width: Math.max(1, Math.round(size.width * ratio)), height: Math.max(1, Math.round(size.height * ratio))
        }
      };
      const orientation = await readOrientation(source);
      const pixels = await source.createPixelMap(options);
      try {
        await orientPixels(pixels, orientation);
        const decoded = (await pixels.getImageInfo()).size;
        const rect = resolveAvatarSourceRect({ width: decoded.width, height: decoded.height }, frame, crop);
        const region: image.Region = { x: rect.x, y: rect.y, size: { width: rect.width, height: rect.height } };
        await pixels.crop(region);
        const scale = AVATAR_OUTPUT_SIZE / rect.width;
        await pixels.scale(scale, scale);
        await flattenPixels(pixels);
        return await packAvatar(pixels);
      } finally {
        await pixels.release();
      }
    });
  }

  private async withSource<T>(uri: string, operation: (source: image.ImageSource) => Promise<T>): Promise<T> {
    const input = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const source = image.createImageSource(input.fd);
      try {
        return await operation(source);
      } finally {
        await source.release();
      }
    } finally {
      await fileIo.close(input);
    }
  }

  getCacheStats(): Promise<ChatFileCacheStats> {
    return this.withCacheLock<ChatFileCacheStats>(async (): Promise<ChatFileCacheStats> => {
      const entries = await cacheEntries(this.cacheDir);
      return { fileCount: entries.length, totalBytes: entries.reduce(
        (total: number, item: CacheFileEntry): number => total + item.size, 0) };
    });
  }

  clearCache(): Promise<void> {
    this.resetSession();
    return this.withCacheLock<void>(async (): Promise<void> => {
      for (const entry of await cacheEntries(this.cacheDir)) {
        await unlinkIfPresent(this.cacheDir + '/' + entry.name);
      }
    });
  }

  private async trimCache(keep: string): Promise<void> {
    const entries = await cacheEntries(this.cacheDir);
    for (const name of selectCacheFilesToPrune(entries, CHAT_AVATAR_CACHE_MAX_BYTES, keep)) {
      await unlinkIfPresent(this.cacheDir + '/' + name);
    }
  }

  private requireHash(hash: string): void {
    if (!this.cacheDir || !isSha256Hex(hash)) {
      throw new ApiError(0, 'invalid_avatar', '头像缓存不可用或标识无效');
    }
  }

  private requireRevision(revision: number): void {
    if (this.revision !== revision) {
      throw new ApiError(0, 'session_changed', '会话已切换或头像缓存已清理');
    }
  }

  private withCacheLock<T>(operation: () => Promise<T>): Promise<T> {
    if (!this.cacheDir) {
      throw new Error('头像缓存尚未初始化');
    }
    const next = this.queue.then(operation);
    this.queue = next.then(() => {}, () => {});
    return next;
  }
}
