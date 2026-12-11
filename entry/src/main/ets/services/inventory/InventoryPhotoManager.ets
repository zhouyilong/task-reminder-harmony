import { fileIo } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { image } from '@kit.ImageKit';
import { isSha256Hex } from '../../common/chatFiles';
import { DEFAULT_INVENTORY_PHOTO_MAX_BYTES, INVENTORY_PHOTO_CACHE_MAX_BYTES } from '../../common/constants';
import {
  fitInventoryPhotoWithin, INVENTORY_PHOTO_MAX_EDGE, INVENTORY_PHOTO_TARGET_BYTES, INVENTORY_PHOTO_THUMB_EDGE,
  inventoryPhotoEncodePlan
} from '../../common/inventoryLogic';
import { Logger } from '../../common/logger';
import { generateUuidV4 } from '../../common/time';
import { InventoryFileLookupRequest, InventoryPhoto, InventoryPhotoDimensions } from '../../models/inventoryModels';
import { ApiError } from '../http/ApiClient';
import {
  ensureInventoryDirectory, inventoryFileExists, removeInventoryFile, writeInventoryFile, writeInventoryFileAtomically
} from './inventoryFiles';
import { InventoryService } from './InventoryService';

const WEBP = 'image/webp';
const JPEG = 'image/jpeg';

export interface InventoryPhotoCacheStats {
  fileCount: number;
  totalBytes: number;
}

interface InventoryCachedFile {
  name: string;
  size: number;
  modifiedAt: number;
}

interface InventoryEncodedPhoto extends InventoryPhotoDimensions {
  data: ArrayBuffer;
  mime: string;
}

interface InventoryPhotoOperation {
  session: number;
  cacheRevision: number;
}

interface InventoryPhotoDownload {
  spaceId: string;
  result: Promise<string>;
}

async function inventoryPhotoHash(data: ArrayBuffer): Promise<string> {
  const digest = cryptoFramework.createMd('SHA256');
  await digest.update({ data: new Uint8Array(data) });
  const bytes = (await digest.digest()).data;
  let hex = '';
  for (const byte of bytes) {
    hex += byte.toString(16).padStart(2, '0');
  }
  return hex;
}

export class InventoryPhotoManager {
  private readonly service: InventoryService;
  private root = '';
  private stageRoot = '';
  private session = 0;
  private cacheRevision = 0;
  private queue: Promise<void> = Promise.resolve();
  private startup: Promise<void> = Promise.resolve();
  private readonly downloads = new Map<string, InventoryPhotoDownload>();

  constructor(service: InventoryService) {
    this.service = service;
  }

  init(cacheDir: string): void {
    if (this.root !== '') {
      return;
    }
    this.root = cacheDir + '/inventory-photos';
    this.stageRoot = cacheDir + '/inventory-photo-uploads';
    this.startup = this.withCacheLock<void>(async (): Promise<void> => {
      await this.removeAbandonedFiles(this.root, /\.tmp$/);
      await this.removeAbandonedFiles(this.stageRoot, /\.upload$/);
      await this.trimCache('');
    }).catch(() => Logger.warn('InventoryPhotoManager', '清理收纳照片缓存失败'));
  }

  resetSession(): void {
    this.session++;
    this.downloads.clear();
  }

  getCachedPhotoPath(sha256: string): string | null {
    if (this.root === '' || !isSha256Hex(sha256)) {
      return null;
    }
    const path = this.root + '/' + sha256;
    try {
      const stat = fileIo.statSync(path);
      return stat.isFile() && stat.size > 0 ? path : null;
    } catch (error) {
      return null;
    }
  }

  async ensureDownloadedPhoto(spaceId: string, sha256: string): Promise<string> {
    this.requireHash(sha256);
    const operation = this.operation();
    await this.startup;
    await this.queue;
    this.requireCacheOperation(operation);
    const cached = this.getCachedPhotoPath(sha256);
    if (cached !== null) {
      return cached;
    }
    const existing = this.downloads.get(sha256);
    if (existing !== undefined) {
      try {
        return await existing.result;
      } catch (error) {
        // 某空间可能已经失去访问权限。同一哈希在另一空间仍可下载。
        if (!(error instanceof ApiError) || error.statusCode !== 404 || existing.spaceId === spaceId) {
          throw error as Error;
        }
        this.requireCacheOperation(operation);
        if (this.downloads.get(sha256) === existing) {
          this.downloads.delete(sha256);
        }
        return this.ensureDownloadedPhoto(spaceId, sha256);
      }
    }
    const flight: InventoryPhotoDownload = { spaceId: spaceId, result: this.download(spaceId, sha256, operation) };
    this.downloads.set(sha256, flight);
    try {
      return await flight.result;
    } finally {
      if (this.downloads.get(sha256) === flight) {
        this.downloads.delete(sha256);
      }
    }
  }

  async compressAndUploadFromUri(uri: string, photoMaxBytes: number | null = null): Promise<InventoryPhoto> {
    const operation = this.operation();
    const limit = photoMaxBytes !== null && Number.isSafeInteger(photoMaxBytes) && photoMaxBytes > 0 ?
      photoMaxBytes : DEFAULT_INVENTORY_PHOTO_MAX_BYTES;
    await this.startup;
    this.requireSession(operation);
    const input = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    let large: InventoryEncodedPhoto;
    let thumb: InventoryEncodedPhoto;
    try {
      const source = image.createImageSource(input.fd);
      try {
        const info = await source.getImageInfo();
        const dims = fitInventoryPhotoWithin(info.size.width, info.size.height, INVENTORY_PHOTO_MAX_EDGE);
        const decode: image.DecodingOptions = { desiredSize: dims, editable: true };
        const pixels = await source.createPixelMap(decode);
        try {
          const packer = image.createImagePacker();
          try {
            large = await this.encodeLargePhoto(pixels, packer, limit);
            await this.scaleWithin(pixels, INVENTORY_PHOTO_THUMB_EDGE);
            thumb = await this.encode(pixels, packer, 60, large.mime);
          } finally {
            await packer.release();
          }
        } finally {
          await pixels.release();
        }
      } finally {
        await source.release();
      }
    } finally {
      await fileIo.close(input);
    }
    if (large.data.byteLength > limit || thumb.data.byteLength > limit) {
      throw new ApiError(0, 'inventory_photo_too_large', '压缩后的照片超过服务器大小限制');
    }
    const sha256 = await this.upload(large, operation);
    const thumbHash = await this.upload(thumb, operation);
    return { sha256: sha256, thumb: thumbHash, width: large.width, height: large.height };
  }

  getCacheStats(): Promise<InventoryPhotoCacheStats> {
    this.requireInitialized();
    return this.withCacheLock<InventoryPhotoCacheStats>(async (): Promise<InventoryPhotoCacheStats> => {
      const files = await this.cachedFiles();
      let total = 0;
      for (const file of files) {
        total += file.size;
      }
      return { fileCount: files.length, totalBytes: total };
    });
  }

  clearCache(): Promise<void> {
    this.requireInitialized();
    this.cacheRevision++;
    this.downloads.clear();
    return this.withCacheLock<void>(async (): Promise<void> => {
      for (const file of await this.cachedFiles()) {
        await removeInventoryFile(this.root + '/' + file.name);
      }
    });
  }

  private async encodeLargePhoto(pixels: image.PixelMap, packer: image.ImagePacker,
    limit: number): Promise<InventoryEncodedPhoto> {
    let best: InventoryEncodedPhoto | null = null;
    let mime = WEBP;
    for (const step of inventoryPhotoEncodePlan()) {
      await this.scaleWithin(pixels, step.edge);
      const encoded = await this.encode(pixels, packer, Math.round(step.quality * 100), mime);
      mime = encoded.mime;
      if (encoded.data.byteLength <= Math.min(INVENTORY_PHOTO_TARGET_BYTES, limit)) {
        return encoded;
      }
      if (best === null || encoded.data.byteLength < best.data.byteLength) {
        best = encoded;
      }
    }
    if (best === null) {
      throw new Error('照片编码失败');
    }
    return best;
  }

  private async scaleWithin(pixels: image.PixelMap, edge: number): Promise<void> {
    const info = await pixels.getImageInfo();
    const dims = fitInventoryPhotoWithin(info.size.width, info.size.height, edge);
    if (dims.width !== info.size.width || dims.height !== info.size.height) {
      await pixels.scale(dims.width / info.size.width, dims.height / info.size.height);
    }
  }

  private async encode(pixels: image.PixelMap, packer: image.ImagePacker, quality: number,
    mime: string): Promise<InventoryEncodedPhoto> {
    const info = await pixels.getImageInfo();
    const options: image.PackingOption = { format: mime, quality: quality, needsPackProperties: false };
    let data: ArrayBuffer;
    try {
      data = await packer.packToData(pixels, options);
    } catch (error) {
      if (mime !== WEBP) {
        throw error as Error;
      }
      options.format = JPEG;
      data = await packer.packToData(pixels, options);
    }
    return { data: data, mime: options.format, width: info.size.width, height: info.size.height };
  }

  private async upload(photo: InventoryEncodedPhoto, operation: InventoryPhotoOperation): Promise<string> {
    const hash = await inventoryPhotoHash(photo.data);
    this.requireSession(operation);
    const request: InventoryFileLookupRequest = { sha256: hash, size: photo.data.byteLength };
    let uploaded = await this.service.lookupFile(request);
    if (uploaded === null) {
      await ensureInventoryDirectory(this.stageRoot);
      const path = this.stageRoot + '/' + generateUuidV4() + '.upload';
      try {
        await writeInventoryFile(path, photo.data, true);
        this.requireSession(operation);
        uploaded = await this.service.uploadFile(path, hash, photo.mime);
      } finally {
        await removeInventoryFile(path).catch(() => {});
      }
    }
    if (uploaded.sha256 !== hash || uploaded.size !== request.size) {
      throw new ApiError(0, 'inventory_photo_hash_mismatch', '服务器返回的照片校验值不一致');
    }
    this.requireSession(operation);
    try {
      await this.cache(hash, photo.data, operation);
    } catch (error) {
      // 服务端已保存成功，缓存空间不足或用户清缓存时仍可引用本次上传。
      this.requireSession(operation);
      Logger.warn('InventoryPhotoManager', '保存已上传的收纳照片缓存失败');
    }
    return hash;
  }

  private async download(spaceId: string, hash: string, operation: InventoryPhotoOperation): Promise<string> {
    const response = await this.service.downloadFile(spaceId, hash);
    if (response.data.byteLength === 0 || response.contentSha256.toLowerCase() !== hash ||
      await inventoryPhotoHash(response.data) !== hash) {
      throw new ApiError(0, 'inventory_photo_hash_mismatch', '下载的照片校验失败');
    }
    return this.cache(hash, response.data, operation);
  }

  private cache(hash: string, data: ArrayBuffer, operation: InventoryPhotoOperation): Promise<string> {
    return this.withCacheLock<string>(async (): Promise<string> => {
      this.requireCacheOperation(operation);
      await ensureInventoryDirectory(this.root);
      this.requireCacheOperation(operation);
      const path = this.root + '/' + hash;
      if (this.getCachedPhotoPath(hash) === null) {
        await writeInventoryFileAtomically(path, data);
      }
      await this.trimCache(hash);
      this.requireCacheOperation(operation);
      return path;
    });
  }

  private async cachedFiles(): Promise<InventoryCachedFile[]> {
    const files: InventoryCachedFile[] = [];
    if (await inventoryFileExists(this.root)) {
      for (const name of await fileIo.listFile(this.root)) {
        if (isSha256Hex(name)) {
          try {
            const stat = await fileIo.stat(this.root + '/' + name);
            if (stat.isFile()) {
              files.push({ name: name, size: stat.size, modifiedAt: stat.mtime });
            }
          } catch (error) {
            // 系统可能已回收缓存文件。
          }
        }
      }
    }
    return files;
  }

  private async trimCache(keep: string): Promise<void> {
    const files = await this.cachedFiles();
    let total = 0;
    for (const file of files) {
      total += file.size;
    }
    files.sort((a: InventoryCachedFile, b: InventoryCachedFile): number => a.modifiedAt - b.modifiedAt);
    for (const file of files) {
      if (total <= INVENTORY_PHOTO_CACHE_MAX_BYTES) {
        break;
      }
      if (file.name !== keep) {
        await removeInventoryFile(this.root + '/' + file.name);
        total -= file.size;
      }
    }
  }

  private async removeAbandonedFiles(root: string, suffix: RegExp): Promise<void> {
    if (await inventoryFileExists(root)) {
      for (const name of await fileIo.listFile(root)) {
        if (suffix.test(name)) {
          await removeInventoryFile(root + '/' + name);
        }
      }
    }
  }

  private requireHash(hash: string): void {
    if (!isSha256Hex(hash)) {
      throw new ApiError(0, 'invalid_inventory_photo', '照片标识无效');
    }
  }

  private requireInitialized(): void {
    if (this.root === '') {
      throw new Error('收纳照片缓存尚未初始化');
    }
  }

  private operation(): InventoryPhotoOperation {
    this.requireInitialized();
    return { session: this.session, cacheRevision: this.cacheRevision };
  }

  private requireSession(operation: InventoryPhotoOperation): void {
    if (operation.session !== this.session) {
      throw new ApiError(0, 'session_changed', '会话已切换');
    }
  }

  private requireCacheOperation(operation: InventoryPhotoOperation): void {
    this.requireSession(operation);
    if (operation.cacheRevision !== this.cacheRevision) {
      throw new ApiError(0, 'inventory_photo_cache_cleared', '照片缓存已清理');
    }
  }

  private withCacheLock<T>(operation: () => Promise<T>): Promise<T> {
    const next = this.queue.then(operation);
    this.queue = next.then(() => {}, () => {});
    return next;
  }
}
