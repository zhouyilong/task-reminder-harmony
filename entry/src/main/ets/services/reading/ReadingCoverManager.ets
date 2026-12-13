import { READING_COVER_MAX_BYTES, READING_COVER_CACHE_MAX_BYTES } from '../../common/constants';
import { ReadingCover, ReadingUploadedFile } from '../../models/readingModels';
import { BinaryHttpResponse } from '../http/ApiClient';
import { PhotoCacheStats, WorkbenchPhotoManager } from '../workbench/WorkbenchPhotoManager';
import { ReadingService } from './ReadingService';

export type ReadingCoverCacheStats = PhotoCacheStats;

export class ReadingCoverManager extends WorkbenchPhotoManager {
  constructor(service: ReadingService) {
    super({
      cacheDir: '/reading-covers',
      uploadDir: '/reading-cover-uploads',
      cacheMaxBytes: READING_COVER_CACHE_MAX_BYTES,
      maxBytes: READING_COVER_MAX_BYTES,
      downloadMaxBytes: READING_COVER_MAX_BYTES,
      errorPrefix: 'reading_cover',
      label: '封面',
      lookup: (hash: string, size: number): Promise<ReadingUploadedFile | null> =>
        service.lookupFile({ sha256: hash, size: size }),
      upload: (path: string, hash: string, mime: string): Promise<ReadingUploadedFile> =>
        service.uploadFile(path, hash, mime),
      download: (readerId: string, hash: string): Promise<BinaryHttpResponse> => service.downloadFile(readerId, hash)
    });
  }

  async compressAndUploadFromUri(uri: string): Promise<ReadingCover> {
    const photo = await this.uploadImage(uri);
    return { sha256: photo.sha256, thumb: photo.thumb };
  }

  getCachedCoverPath(sha256: string): string | null {
    return super.getCachedPhotoPath(sha256);
  }

  ensureDownloadedCover(readerId: string, sha256: string): Promise<string> {
    return super.ensureDownloadedPhoto(readerId, sha256);
  }
}
