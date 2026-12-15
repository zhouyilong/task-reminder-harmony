import { fileIo } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { image } from '@kit.ImageKit';
import { copyFile } from '../fileTransfer';
import { detectImageMime, isSha256Hex } from '../../common/chatFiles';
import {
  fitInventoryPhotoWithin, INVENTORY_PHOTO_MAX_EDGE, INVENTORY_PHOTO_TARGET_BYTES, INVENTORY_PHOTO_THUMB_EDGE,
  inventoryPhotoEncodePlan
} from '../../common/inventoryLogic';
import { Logger } from '../../common/logger';
import { generateUuidV4 } from '../../common/time';
import { InventoryPhoto, InventoryPhotoDimensions } from '../../models/inventoryModels';
import { ApiError, BinaryHttpResponse } from '../http/ApiClient';
import {
  ensureInventoryDirectory, inventoryFileExists, removeInventoryFile, writeInventoryFile, writeInventoryFileAtomically
} from '../inventory/inventoryFiles';

export interface ImageFile {
  sha256: string;
  size: number;
}

export interface PhotoOptions {
  cacheDir: string;
  uploadDir: string;
  cacheMaxBytes: number;
  maxBytes: number;
  downloadMaxBytes?: number;
  errorPrefix: string;
  label: string;
  lookup: (hash: string, size: number) => Promise<ImageFile | null>;
  upload: (path: string, hash: string, mime: string) => Promise<ImageFile>;
  download: (scopeId: string, hash: string) => Promise<BinaryHttpResponse>;
}

const WEBP = 'image/webp';
const JPEG = 'image/jpeg';

export interface PhotoCacheStats {
  fileCount: number;
  totalBytes: number;
}

interface CachedFile {
  name: string;
  size: number;
  modifiedAt: number;
}

interface EncodedPhoto extends InventoryPhotoDimensions {
  data: ArrayBuffer;
  mime: string;
}

interface PhotoOperation {
  session: number;
  cacheRevision: number;
}

interface PhotoDownload {
  scopeId: string;
  result: Promise<string>;
}

async function photoHash(data: ArrayBuffer): Promise<string> {
  const digest = cryptoFramework.createMd('SHA256');
  await digest.update({ data: new Uint8Array(data) });
  const bytes = (await digest.digest()).data;
  let hex = '';
  for (const byte of bytes) {
    hex += byte.toString(16).padStart(2, '0');
  }
  return hex;
}

export class WorkbenchPhotoManager {
  private readonly options: PhotoOptions;
  private root = '';
  private stageRoot = '';
  private session = 0;
  private cacheRevision = 0;
  private queue: Promise<void> = Promise.resolve();
  private startup: Promise<void> = Promise.resolve();
  private readonly downloads = new Map<string, PhotoDownload>();

  constructor(options: PhotoOptions) {
    this.options = options;
  }

  init(cacheDir: string): void {
    if (this.root !== '') {
      return;
    }
    this.root = cacheDir + this.options.cacheDir;
    this.stageRoot = cacheDir + this.options.uploadDir;
    this.startup = this.withCacheLock<void>(async (): Promise<void> => {
      await this.removeAbandonedFiles(this.root, /\.tmp$/);
      await this.removeAbandonedFiles(this.stageRoot, /\.upload$/);
      await this.trimCache('');
    }).catch(() => Logger.warn('WorkbenchPhotoManager', `清理${this.options.label}缓存失败`));
  }

  resetSession(): void {
    this.session++;
    this.downloads.clear();
  }

  protected getCachedPhotoPath(sha256: string): string | null {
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

  async copyPhotoToUri(srcPath: string, destUri: string): Promise<void> {
    const operation = this.operation();
    await this.withCacheLock<void>(async (): Promise<void> => {
      this.requireCacheOperation(operation);
      this.requireCachedPath(srcPath);
      await copyFile(srcPath, destUri);
    });
  }

  async detectCachedPhotoMime(srcPath: string): Promise<string> {
    this.requireCachedPath(srcPath);
    const file = await fileIo.open(srcPath, fileIo.OpenMode.READ_ONLY);
    try {
      const head = new ArrayBuffer(32);
      const length = await fileIo.read(file.fd, head);
      return detectImageMime(new Uint8Array(head, 0, length)) ?? JPEG;
    } finally {
      await fileIo.close(file);
    }
  }

  private requireCachedPath(path: string): void {
    const hash = path.slice(this.root.length + 1);
    if (this.getCachedPhotoPath(hash) !== path) {
      throw new ApiError(0, 'invalid_' + this.options.errorPrefix, '缓存图片不存在');
    }
  }

  protected async ensureDownloadedPhoto(scopeId: string, sha256: string): Promise<string> {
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
        // 某个作用域可能已失去访问权限，其他作用域仍可下载同一哈希。
        if (!(error instanceof ApiError) || error.statusCode !== 404 || existing.scopeId === scopeId) {
          throw error as Error;
        }
        this.requireCacheOperation(operation);
        if (this.downloads.get(sha256) === existing) {
          this.downloads.delete(sha256);
        }
        return this.ensureDownloadedPhoto(scopeId, sha256);
      }
    }
    const flight: PhotoDownload = { scopeId: scopeId, result: this.download(scopeId, sha256, operation) };
    this.downloads.set(sha256, flight);
    try {
      return await flight.result;
    } finally {
      if (this.downloads.get(sha256) === flight) {
        this.downloads.delete(sha256);
      }
    }
  }

  protected async uploadImage(uri: string, photoMaxBytes: number | null = null): Promise<InventoryPhoto> {
    const operation = this.operation();
    const limit = photoMaxBytes !== null && Number.isSafeInteger(photoMaxBytes) && photoMaxBytes > 0 ?
      photoMaxBytes : this.options.maxBytes;
    await this.startup;
    this.requireSession(operation);
    const input = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    let large: EncodedPhoto;
    let thumb: EncodedPhoto;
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
      throw new ApiError(0, this.options.errorPrefix + '_too_large', `压缩后的${this.options.label}超过服务器大小限制`);
    }
    const sha256 = await this.upload(large, operation);
    const thumbHash = await this.upload(thumb, operation);
    this.requireSession(operation);
    return { sha256: sha256, thumb: thumbHash, width: large.width, height: large.height };
  }

  getCacheStats(): Promise<PhotoCacheStats> {
    this.requireInitialized();
    return this.withCacheLock<PhotoCacheStats>(async (): Promise<PhotoCacheStats> => {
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
    limit: number): Promise<EncodedPhoto> {
    let best: EncodedPhoto | null = null;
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
      throw new Error(`${this.options.label}编码失败`);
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
    mime: string): Promise<EncodedPhoto> {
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

  private async upload(photo: EncodedPhoto, operation: PhotoOperation): Promise<string> {
    const hash = await photoHash(photo.data);
    this.requireSession(operation);
    let uploaded = await this.options.lookup(hash, photo.data.byteLength);
    if (uploaded === null) {
      await ensureInventoryDirectory(this.stageRoot);
      const path = this.stageRoot + '/' + generateUuidV4() + '.upload';
      try {
        await writeInventoryFile(path, photo.data, true);
        this.requireSession(operation);
        uploaded = await this.options.upload(path, hash, photo.mime);
      } finally {
        await removeInventoryFile(path).catch(() => {});
      }
    }
    if (uploaded.sha256 !== hash || uploaded.size !== photo.data.byteLength) {
      throw new ApiError(0, this.options.errorPrefix + '_hash_mismatch', `服务器返回的${this.options.label}校验值不一致`);
    }
    this.requireSession(operation);
    try {
      await this.cache(hash, photo.data, operation);
    } catch (error) {
      // 服务端已保存成功，缓存空间不足或用户清缓存时仍可引用本次上传。
      this.requireSession(operation);
      Logger.warn('WorkbenchPhotoManager', `保存已上传的${this.options.label}缓存失败`);
    }
    return hash;
  }

  private async download(scopeId: string, hash: string, operation: PhotoOperation): Promise<string> {
    const response = await this.options.download(scopeId, hash);
    if (response.data.byteLength === 0 || response.data.byteLength > (this.options.downloadMaxBytes ?? Infinity) ||
      response.contentSha256.toLowerCase() !== hash ||
      await photoHash(response.data) !== hash) {
      throw new ApiError(0, this.options.errorPrefix + '_hash_mismatch', `下载的${this.options.label}校验失败`);
    }
    return this.cache(hash, response.data, operation);
  }

  private cache(hash: string, data: ArrayBuffer, operation: PhotoOperation): Promise<string> {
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

  private async cachedFiles(): Promise<CachedFile[]> {
    const files: CachedFile[] = [];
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
    files.sort((a: CachedFile, b: CachedFile): number => a.modifiedAt - b.modifiedAt);
    for (const file of files) {
      if (total <= this.options.cacheMaxBytes) {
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
      throw new ApiError(0, 'invalid_' + this.options.errorPrefix, `${this.options.label}标识无效`);
    }
  }

  private requireInitialized(): void {
    if (this.root === '') {
      throw new Error(`${this.options.label}缓存尚未初始化`);
    }
  }

  private operation(): PhotoOperation {
    this.requireInitialized();
    return { session: this.session, cacheRevision: this.cacheRevision };
  }

  private requireSession(operation: PhotoOperation): void {
    if (operation.session !== this.session) {
      throw new ApiError(0, 'session_changed', '会话已切换');
    }
  }

  private requireCacheOperation(operation: PhotoOperation): void {
    this.requireSession(operation);
    if (operation.cacheRevision !== this.cacheRevision) {
      throw new ApiError(0, this.options.errorPrefix + '_cache_cleared', `${this.options.label}缓存已清理`);
    }
  }

  private withCacheLock<T>(operation: () => Promise<T>): Promise<T> {
    const next = this.queue.then(operation);
    this.queue = next.then(() => {}, () => {});
    return next;
  }
}
