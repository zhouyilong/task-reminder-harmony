import { DEFAULT_INVENTORY_PHOTO_MAX_BYTES, INVENTORY_PHOTO_CACHE_MAX_BYTES } from '../../common/constants';
import { InventoryPhoto, InventoryUploadedFile } from '../../models/inventoryModels';
import { BinaryHttpResponse } from '../http/ApiClient';
import { PhotoCacheStats, WorkbenchPhotoManager } from '../workbench/WorkbenchPhotoManager';
import { InventoryService } from './InventoryService';

export type InventoryPhotoCacheStats = PhotoCacheStats;

export class InventoryPhotoManager extends WorkbenchPhotoManager {
  constructor(service: InventoryService) {
    super({
      cacheDir: '/inventory-photos',
      uploadDir: '/inventory-photo-uploads',
      cacheMaxBytes: INVENTORY_PHOTO_CACHE_MAX_BYTES,
      maxBytes: DEFAULT_INVENTORY_PHOTO_MAX_BYTES,
      errorPrefix: 'inventory_photo',
      label: '照片',
      lookup: (hash: string, size: number): Promise<InventoryUploadedFile | null> =>
        service.lookupFile({ sha256: hash, size: size }),
      upload: (path: string, hash: string, mime: string): Promise<InventoryUploadedFile> =>
        service.uploadFile(path, hash, mime),
      download: (spaceId: string, hash: string): Promise<BinaryHttpResponse> => service.downloadFile(spaceId, hash)
    });
  }

  async compressAndUploadFromUri(uri: string, photoMaxBytes: number | null = null): Promise<InventoryPhoto> {
    return this.uploadImage(uri, photoMaxBytes);
  }

  getCachedPhotoPath(sha256: string): string | null {
    return super.getCachedPhotoPath(sha256);
  }

  ensureDownloadedPhoto(spaceId: string, sha256: string): Promise<string> {
    return super.ensureDownloadedPhoto(spaceId, sha256);
  }
}
