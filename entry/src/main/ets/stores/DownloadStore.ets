// 聊天、收藏、图片查看器与微盘统一文件下载进度与取消状态管理（v3.2.26）。

import { AppStorageV2 } from '@kit.ArkUI';
import {
  buildDownloadBanner,
  FileDownloadBanner,
  FileDownloadProgress
} from '../common/chatDownloads';
import { ChatFileDownload } from '../common/chatFiles';
import { AppRuntime } from '../services/AppRuntime';
import { ApiError, DownloadCancelSignal } from '../services/http/ApiClient';

const STORE_KEY = 'DownloadStore';

interface ActiveDownloadEntry {
  progress: FileDownloadProgress;
  signal: DownloadCancelSignal;
}

@ObservedV2
export class DownloadStore {
  @Trace items: FileDownloadProgress[] = [];
  @Trace version: number = 0;

  private readonly active = new Map<string, ActiveDownloadEntry>();

  static obtain(): DownloadStore {
    return AppStorageV2.connect(DownloadStore, STORE_KEY, (): DownloadStore => new DownloadStore()) ??
      new DownloadStore();
  }

  isDownloading(id: string): boolean {
    return this.active.has(id);
  }

  getProgress(id: string): FileDownloadProgress | null {
    return this.active.get(id)?.progress ?? null;
  }

  getBanner(): FileDownloadBanner | null {
    return buildDownloadBanner(this.items);
  }

  cancel(id: string): void {
    const entry = this.active.get(id);
    if (entry === undefined || entry.progress.writing) {
      return;
    }
    entry.signal.cancel();
  }

  reset(): void {
    this.active.forEach((entry: ActiveDownloadEntry): void => {
      entry.signal.cancel();
    });
    this.active.clear();
    this.syncList();
  }

  /**
   * 统一下载到缓存并拷贝到用户已选的目标 URI，期间自动维护进度与取消。
   * 返回值：'saved' | 'cancelled' | 'duplicate'
   */
  async downloadAndSave(
    downloadId: string,
    fileName: string,
    target: ChatFileDownload,
    destUri: string,
    fetcher: (onProgress: (received: number, total: number) => void, signal: DownloadCancelSignal) => Promise<string>
  ): Promise<'saved' | 'cancelled' | 'duplicate'> {
    if (this.active.has(downloadId)) {
      return 'duplicate';
    }
    const runtime = AppRuntime.getInstance();
    const cached = runtime.getChatFileManager().getCachedFilePath(target.sha256);
    if (cached !== null) {
      await runtime.getChatFileManager().copyFileToUri(cached, destUri);
      return 'saved';
    }

    const signal = new DownloadCancelSignal();
    const progress: FileDownloadProgress = {
      id: downloadId,
      fileName: fileName,
      receivedBytes: 0,
      totalBytes: target.size ?? 0,
      writing: false,
      startedAt: Date.now()
    };
    this.active.set(downloadId, { progress: progress, signal: signal });
    this.syncList();

    try {
      const cachedPath = await fetcher((received: number, total: number): void => {
        const current = this.active.get(downloadId);
        if (current === undefined) {
          return;
        }
        current.progress = {
          id: current.progress.id,
          fileName: current.progress.fileName,
          receivedBytes: received,
          totalBytes: target.size !== undefined && target.size > 0 ? target.size : total,
          writing: current.progress.writing,
          startedAt: current.progress.startedAt
        };
        this.syncList();
      }, signal);

      if (signal.isCancelled()) {
        return 'cancelled';
      }
      const entry = this.active.get(downloadId);
      if (entry !== undefined) {
        entry.progress = {
          id: entry.progress.id,
          fileName: entry.progress.fileName,
          receivedBytes: entry.progress.totalBytes > 0 ? entry.progress.totalBytes : entry.progress.receivedBytes,
          totalBytes: entry.progress.totalBytes,
          writing: true,
          startedAt: entry.progress.startedAt
        };
        this.syncList();
      }
      await runtime.getChatFileManager().copyFileToUri(cachedPath, destUri);
      return 'saved';
    } catch (error) {
      if (signal.isCancelled() || (error instanceof ApiError && error.code === 'download_cancelled')) {
        return 'cancelled';
      }
      throw error as Error;
    } finally {
      this.active.delete(downloadId);
      this.syncList();
    }
  }

  private syncList(): void {
    const list: FileDownloadProgress[] = [];
    this.active.forEach((entry: ActiveDownloadEntry): void => {
      list.push(entry.progress);
    });
    this.items = list;
    this.version++;
  }
}
