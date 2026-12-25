import { describe, expect, it } from '@ohos/hypium';
import {
  buildDownloadBanner,
  canCancelDownload,
  computeDownloadPercent,
  FileDownloadProgress,
  formatDownloadDetail,
  formatTransferBytes
} from '../main/ets/common/chatDownloads';

export default function chatDownloadsTest(): void {
  describe('ChatDownloads', (): void => {
    it('formatsSizesAndPercentages', 0, (): void => {
      expect(formatTransferBytes(512)).assertEqual('512 B');
      expect(formatTransferBytes(2048)).assertEqual('2.0 KB');
      expect(formatTransferBytes(12 * 1024 * 1024)).assertEqual('12.0 MB');
      expect(computeDownloadPercent(25, 100)).assertEqual(25);
      expect(computeDownloadPercent(150, 100)).assertEqual(100);
      expect(computeDownloadPercent(10, 0)).assertEqual(0);
    });

    it('buildsBannerAndDisablesCancelWhileWriting', 0, (): void => {
      expect(buildDownloadBanner([])).assertNull();
      const first: FileDownloadProgress = {
        id: 'd1', fileName: 'report.pdf', receivedBytes: 5 * 1024 * 1024,
        totalBytes: 20 * 1024 * 1024, writing: false, startedAt: 100
      };
      const second: FileDownloadProgress = {
        id: 'd2', fileName: 'video.mp4', receivedBytes: 20 * 1024 * 1024,
        totalBytes: 20 * 1024 * 1024, writing: true, startedAt: 200
      };
      expect(formatDownloadDetail(first)).assertEqual('5.0 MB / 20.0 MB · 25%');
      expect(canCancelDownload(first)).assertTrue();
      expect(formatDownloadDetail(second)).assertEqual('正在写入…');
      expect(canCancelDownload(second)).assertFalse();

      const banner = buildDownloadBanner([first, second]);
      expect(banner?.activeId).assertEqual('d2');
      expect(banner?.extraCount).assertEqual(1);
      expect(banner?.canCancel).assertFalse();
    });
  });
}
