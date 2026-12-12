import { describe, expect, it } from '@ohos/hypium';
import { canFallbackToOriginal, chatDownloadKey, chatFileDownload } from '../main/ets/common/chatFiles';
import { ChatAttachment } from '../main/ets/models/chatModels';

const ORIGINAL = '01'.repeat(32);
const THUMBNAIL = 'ab'.repeat(32);

function imageAttachment(): ChatAttachment {
  return {
    id: 'photo', name: 'photo.png', size: 102400, mime: 'image/png',
    sha256: ORIGINAL, thumbnailSha256: THUMBNAIL, available: true
  };
}

export default function chatThumbnailTest(): void {
  describe('ChatThumbnail', (): void => {
    it('keepsThumbnailAndOriginalChecksIndependent', 0, () => {
      const attachment = imageAttachment();
      const bubble = chatFileDownload(attachment, true);
      expect(bubble.thumbnail).assertTrue();
      expect(bubble.sha256).assertEqual(THUMBNAIL);
      expect(bubble.size === undefined).assertTrue();
      const original = chatFileDownload(attachment);
      expect(original.thumbnail).assertFalse();
      expect(original.sha256).assertEqual(ORIGINAL);
      expect(original.size).assertEqual(102400);
    });

    it('sharesRequestsByHashWithinTheSameVariantOnly', 0, () => {
      const first = imageAttachment();
      const second = imageAttachment();
      second.sha256 = 'ef'.repeat(32);
      second.size = 500;
      const key = chatDownloadKey(chatFileDownload(first, true));
      expect(key).assertEqual(chatDownloadKey(chatFileDownload(second, true)));
      second.sha256 = THUMBNAIL;
      expect(key === chatDownloadKey(chatFileDownload(second))).assertFalse();
    });

    it('skipsMissingInvalidOrRedundantThumbnails', 0, () => {
      const attachment = imageAttachment();
      const hashes: (string | null | undefined)[] = [undefined, null, '', '../photo', THUMBNAIL.toUpperCase(), ORIGINAL];
      for (const hash of hashes) {
        attachment.thumbnailSha256 = hash;
        const file = chatFileDownload(attachment, true);
        expect(file.thumbnail).assertFalse();
        expect(file.sha256).assertEqual(ORIGINAL);
        expect(file.size).assertEqual(attachment.size);
      }
    });

    it('neverEnablesADeletedAttachmentThroughItsThumbnail', 0, () => {
      const attachment = imageAttachment();
      attachment.available = false;
      const file = chatFileDownload(attachment, true);
      expect(file.thumbnail).assertFalse();
      expect(file.available).assertFalse();
    });

    it('fallsBackForMissingOrBrokenPreviewsWithoutRetryingOfflineOrCancelledTransfers', 0, () => {
      expect(canFallbackToOriginal(404, 'not_found')).assertTrue();
      expect(canFallbackToOriginal(503, 'http_error')).assertTrue();
      expect(canFallbackToOriginal(0, 'chat_file_integrity')).assertTrue();
      expect(canFallbackToOriginal(200, 'invalid_response')).assertTrue();
      expect(canFallbackToOriginal(401, 'auth_required')).assertFalse();
      expect(canFallbackToOriginal(403, 'forbidden')).assertFalse();
      expect(canFallbackToOriginal(0, 'network_error')).assertFalse();
      expect(canFallbackToOriginal(0, 'chat_cache_cleared')).assertFalse();
      expect(canFallbackToOriginal(0, 'session_changed')).assertFalse();
    });
  });
}
