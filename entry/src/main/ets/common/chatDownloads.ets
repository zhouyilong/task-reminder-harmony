// 聊天与微盘文件下载进度与合并文案（v3.2.26），纯函数。

export interface FileDownloadProgress {
  id: string;
  fileName: string;
  receivedBytes: number;
  totalBytes: number;
  writing: boolean;
  startedAt: number;
}

export interface FileDownloadBanner {
  activeId: string;
  fileName: string;
  percent: number;
  detailText: string;
  extraCount: number;
  canCancel: boolean;
}

export function formatTransferBytes(bytes: number): string {
  const safe = Number.isFinite(bytes) && bytes > 0 ? bytes : 0;
  if (safe < 1024) {
    return `${Math.round(safe)} B`;
  }
  if (safe < 1024 * 1024) {
    return `${(safe / 1024).toFixed(1)} KB`;
  }
  return `${(safe / (1024 * 1024)).toFixed(1)} MB`;
}

export function computeDownloadPercent(receivedBytes: number, totalBytes: number): number {
  if (!Number.isFinite(totalBytes) || totalBytes <= 0) {
    return 0;
  }
  const safeReceived = Number.isFinite(receivedBytes) && receivedBytes > 0 ? receivedBytes : 0;
  return Math.max(0, Math.min(100, Math.round((safeReceived / totalBytes) * 100)));
}

export function formatDownloadDetail(item: FileDownloadProgress): string {
  if (item.writing) {
    return '正在写入…';
  }
  if (item.totalBytes > 0) {
    const percent = computeDownloadPercent(item.receivedBytes, item.totalBytes);
    if (percent >= 100) {
      return '正在写入…';
    }
    return `${formatTransferBytes(item.receivedBytes)} / ${formatTransferBytes(item.totalBytes)} · ${percent}%`;
  }
  return item.receivedBytes > 0 ? `已下载 ${formatTransferBytes(item.receivedBytes)}` : '准备下载…';
}

export function canCancelDownload(item: FileDownloadProgress): boolean {
  if (item.writing) {
    return false;
  }
  if (item.totalBytes > 0 && item.receivedBytes >= item.totalBytes) {
    return false;
  }
  return true;
}

/** 多个同时下载时取最近开始的一条，并附带其余数量。 */
export function buildDownloadBanner(items: ReadonlyArray<FileDownloadProgress>): FileDownloadBanner | null {
  if (items.length === 0) {
    return null;
  }
  let latest = items[0];
  for (let i = 1; i < items.length; i++) {
    if (items[i].startedAt >= latest.startedAt) {
      latest = items[i];
    }
  }
  return {
    activeId: latest.id,
    fileName: latest.fileName,
    percent: latest.writing ? 100 : computeDownloadPercent(latest.receivedBytes, latest.totalBytes),
    detailText: formatDownloadDetail(latest),
    extraCount: items.length - 1,
    canCancel: canCancelDownload(latest)
  };
}
