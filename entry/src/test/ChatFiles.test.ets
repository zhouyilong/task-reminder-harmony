import { describe, expect, it } from '@ohos/hypium';
import {
  CacheFileEntry, detectImageMime, formatChatMessageSummary, formatFileSize, formatTypingText, isImageFileName,
  isSha256Hex, normalizeChatFileLimits, normalizeFileName, resolveAttachmentKind, selectCacheFilesToPrune,
  toChatReplyPreview, validateAttachmentSize
} from '../main/ets/common/chatFiles';
import { DEFAULT_CHAT_FILE_MAX_BYTES, DEFAULT_CHAT_IMAGE_MAX_BYTES } from '../main/ets/common/constants';
import { ChatFileLimits, ChatMessage } from '../main/ets/models/chatModels';

function countCodePoints(value: string): number {
  let count = 0;
  let index = 0;
  while (index < value.length) {
    const codePoint = value.codePointAt(index) ?? 0;
    index += codePoint > 0xffff ? 2 : 1;
    count++;
  }
  return count;
}

export default function chatFilesTest(): void {
  describe('ChatFiles', (): void => {
    it('normalizesNamesLikeTheServerAndTruncatesByCodePoint', 0, (): void => {
      expect(normalizeFileName('C:\\Users\\a\\报告.docx')).assertEqual('报告.docx');
      expect(normalizeFileName('../../etc/passwd')).assertEqual('passwd');
      expect(normalizeFileName(' .. \u0007\u0085 .. ')).assertEqual('未命名文件');
      expect(normalizeFileName('  .报告.txt... ')).assertEqual('报告.txt');
      expect(normalizeFileName('/path/')).assertEqual('未命名文件');
      const long = normalizeFileName('😀'.repeat(260) + '.txt');
      expect(countCodePoints(long)).assertEqual(255);
      expect(long).assertEqual('😀'.repeat(251) + '.txt');
      const emojiExtension = '.' + '😀'.repeat(16);
      expect(normalizeFileName('a'.repeat(250) + emojiExtension)).assertEqual('a'.repeat(238) + emojiExtension);
      expect(normalizeFileName('a'.repeat(250) + '.' + 'b'.repeat(17))).assertEqual('a'.repeat(250) + '.bbbb');
    });

    it('acceptsOnlyExactly64LowercaseHexCharacters', 0, (): void => {
      expect(isSha256Hex('1ab0'.repeat(16))).assertTrue();
      expect(isSha256Hex('A'.repeat(64))).assertFalse();
      expect(isSha256Hex('g'.repeat(64))).assertFalse();
      expect(isSha256Hex('a'.repeat(63) + '\n')).assertFalse();
      expect(isSha256Hex('a'.repeat(65))).assertFalse();
    });

    it('formatsByteSizesAcrossUnitBoundaries', 0, (): void => {
      expect(formatFileSize(-1)).assertEqual('0 B');
      expect(formatFileSize(NaN)).assertEqual('0 B');
      expect(formatFileSize(1023)).assertEqual('1023 B');
      expect(formatFileSize(1024)).assertEqual('1.0 KB');
      expect(formatFileSize(1536)).assertEqual('1.5 KB');
      expect(formatFileSize(1024 * 1024)).assertEqual('1.0 MB');
      expect(formatFileSize(50 * 1024 * 1024)).assertEqual('50.0 MB');
    });

    it('sniffsTheSupportedRasterFormatsAndRejectsSvgOrShortHeaders', 0, (): void => {
      expect(detectImageMime(new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10]))).assertEqual('image/png');
      expect(detectImageMime(new Uint8Array([255, 216, 255]))).assertEqual('image/jpeg');
      expect(detectImageMime(new Uint8Array([71, 73, 70, 56, 55, 97]))).assertEqual('image/gif');
      expect(detectImageMime(new Uint8Array([71, 73, 70, 56, 57, 97]))).assertEqual('image/gif');
      expect(detectImageMime(new Uint8Array([82, 73, 70, 70, 0, 0, 0, 0, 87, 69, 66, 80])))
        .assertEqual('image/webp');
      const bmp = new Uint8Array(26);
      bmp[0] = 66;
      bmp[1] = 77;
      expect(detectImageMime(bmp)).assertEqual('image/bmp');
      expect(detectImageMime(bmp.subarray(0, 25))).assertNull();
      expect(detectImageMime(new Uint8Array([60, 115, 118, 103]))).assertNull();
      expect(detectImageMime(new Uint8Array([71, 73, 70, 56, 57]))).assertNull();
    });

    it('usesTheFileHeaderWhenPresentAndHonorsServerLimits', 0, (): void => {
      const limits: ChatFileLimits = { imageMaxBytes: 1024, fileMaxBytes: 2048 };
      const jpeg = new Uint8Array([255, 216, 255]);
      expect(isImageFileName('图片.JPEG')).assertTrue();
      expect(isImageFileName('.jpg')).assertFalse();
      expect(isImageFileName('image.svg')).assertFalse();
      expect(resolveAttachmentKind('图片.JPEG', 1024, limits)).assertEqual('image');
      expect(resolveAttachmentKind('图片.JPEG', 1025, limits)).assertEqual('file');
      expect(resolveAttachmentKind('图片.JPEG', 1024, limits, new Uint8Array([60]))).assertEqual('file');
      expect(resolveAttachmentKind('notes.bin', 1024, limits, jpeg)).assertEqual('image');
      expect(validateAttachmentSize('image', 0, limits)).assertEqual('不能发送空文件');
      expect(validateAttachmentSize('file', NaN, limits)).assertEqual('不能发送空文件');
      expect(validateAttachmentSize('image', 1024, limits)).assertEqual('');
      expect(validateAttachmentSize('file', 2048, limits)).assertEqual('');
      expect(validateAttachmentSize('image', 1025, limits)).assertEqual('图片不能超过 1.0 KB');
      expect(validateAttachmentSize('file', 2049, limits)).assertEqual('文件不能超过 2.0 KB');
      const invalidImageLimit: ChatFileLimits = { imageMaxBytes: -1, fileMaxBytes: 2048 };
      expect(normalizeChatFileLimits(invalidImageLimit).imageMaxBytes).assertEqual(DEFAULT_CHAT_IMAGE_MAX_BYTES);
      expect(normalizeChatFileLimits(invalidImageLimit).fileMaxBytes).assertEqual(2048);
      expect(normalizeChatFileLimits(null).fileMaxBytes).assertEqual(DEFAULT_CHAT_FILE_MAX_BYTES);
    });

    it('buildsSummariesAndReplyPreviews', 0, (): void => {
      expect(formatChatMessageSummary('text', '  第一行\n 第二行 ')).assertEqual('第一行 第二行');
      expect(formatChatMessageSummary('image', 'photo.jpg')).assertEqual('[图片]');
      expect(formatChatMessageSummary('file', ' 报告\t初稿 ')).assertEqual('[文件] 报告 初稿');
      expect(formatChatMessageSummary('system', ' 某人\n加入 ')).assertEqual('某人 加入');
      expect(formatChatMessageSummary('future', '消息')).assertEqual('[暂不支持的消息]');
      const message: ChatMessage = {
        id: 31, conversationId: 'chat', senderId: 'user', senderName: '甲', msgType: 'file', content: '报告.zip',
        replyToId: null, replyTo: null, clientMsgId: null, createdAt: '2026-12-01T00:00:00Z',
        recalledAt: null, recalledBy: null
      };
      const preview = toChatReplyPreview(message);
      expect(preview.id).assertEqual(31);
      expect(preview.senderName).assertEqual('甲');
      expect(preview.content).assertEqual('[文件] 报告.zip');
      expect(preview.recalled).assertFalse();
      message.msgType = 'text';
      message.content = '甲\n乙';
      expect(toChatReplyPreview(message).content).assertEqual('甲\n乙');
      message.recalledAt = '2026-12-01T00:01:00Z';
      expect(toChatReplyPreview(message).recalled).assertTrue();
      expect(toChatReplyPreview(message).content).assertEqual('');
    });

    it('formatsDirectAndGroupTyping', 0, (): void => {
      expect(formatTypingText([], true)).assertEqual('');
      expect(formatTypingText(['甲'], true)).assertEqual('对方正在输入…');
      expect(formatTypingText(['甲'], false)).assertEqual('甲 正在输入…');
      expect(formatTypingText(['甲', '乙'], false)).assertEqual('甲、乙 正在输入…');
      expect(formatTypingText(['甲', '乙', '丙'], false)).assertEqual('甲、乙 等 3 人正在输入…');
    });

    it('prunesLeastRecentlyUsedFilesWhileKeepingTheCurrentFile', 0, (): void => {
      const entries: CacheFileEntry[] = [
        { name: 'latest', size: 20, mtimeMs: 10 },
        { name: 'old', size: 40, mtimeMs: 2 },
        { name: 'keep', size: 50, mtimeMs: 1 },
        { name: 'middle', size: 30, mtimeMs: 4 }
      ];
      expect(selectCacheFilesToPrune(entries, 140, 'keep').length).assertEqual(0);
      expect(selectCacheFilesToPrune(entries, 100, 'keep').join(',')).assertEqual('old');
      expect(selectCacheFilesToPrune(entries, 80, 'keep').join(',')).assertEqual('old,middle');
      expect(selectCacheFilesToPrune(entries, 0, 'keep').join(',')).assertEqual('old,middle,latest');
      expect(entries[0].name).assertEqual('latest');
    });
  });
}
