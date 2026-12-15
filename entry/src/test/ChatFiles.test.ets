import { describe, expect, it } from '@ohos/hypium';
import {
  CacheFileEntry, calculateUploadProgress, canForwardChatMessage, canPinOrFavoriteChatMessage, computeFittedImageSize,
  detectImageMime, sortChatConversations,
  filterForwardConversations, formatChatDraftPreview, formatChatMessageSummary, formatFileSize,
  formatPendingAttachmentStatus, formatTypingText, isImageFileName,
  isSha256Hex, normalizeChatFileLimits, normalizeFileName, resolveAttachmentKind, selectCacheFilesToPrune,
  toChatReplyPreview, validateAttachmentSize
} from '../main/ets/common/chatFiles';
import { DEFAULT_CHAT_FILE_MAX_BYTES, DEFAULT_CHAT_IMAGE_MAX_BYTES } from '../main/ets/common/constants';
import {
  ChatConversationSummary, ChatFileLimits, ChatMessage, ChatUploadedFile, PendingChatAttachment
} from '../main/ets/models/chatModels';

function chatMessage(msgType: string, content: string): ChatMessage {
  return {
    id: 31, conversationId: 'chat', senderId: 'user', senderName: '甲', msgType: msgType, content: content,
    replyToId: null, replyTo: null, clientMsgId: null, createdAt: '2026-12-01T00:00:00Z',
    recalledAt: null, recalledBy: null
  };
}

function conversation(id: string, name: string): ChatConversationSummary {
  return {
    id: id, kind: 'group', name: name, ownerId: null, peer: null, memberCount: 2,
    lastMessage: null, lastMessageAt: null, unreadCount: 0, lastReadMsgId: 0,
    muted: false, myRole: 'member', createdAt: '2026-12-01T00:00:00Z'
  };
}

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
    it('usesReportedUploadTotalsAndFallsBackToFileSize', 0, (): void => {
      const snapshot = calculateUploadProgress(7.9, 21, 20);
      expect(snapshot?.progress).assertEqual(33);
      expect(snapshot?.transferredBytes).assertEqual(7);
      expect(snapshot?.totalBytes).assertEqual(21);
      const fallback = calculateUploadProgress(15, 0, 20);
      expect(fallback?.totalBytes).assertEqual(20);
      expect(fallback?.progress).assertEqual(75);
      expect(calculateUploadProgress(5, Infinity, 20)?.progress).assertEqual(25);
      expect(calculateUploadProgress(1, -1, 0)).assertNull();
      expect(calculateUploadProgress(1, NaN, Infinity)).assertNull();
    });

    it('clampsTransferredBytesAndRejectsNonFiniteCounters', 0, (): void => {
      const complete = calculateUploadProgress(101, 100, 0);
      expect(complete?.transferredBytes).assertEqual(100);
      expect(complete?.progress).assertEqual(100);
      for (const value of [-1, 0, NaN, Infinity]) {
        const start = calculateUploadProgress(value, 100, 0);
        expect(start?.transferredBytes).assertEqual(0);
        expect(start?.progress).assertEqual(0);
      }
    });

    it('distinguishesUploadFromMessageDelivery', 0, (): void => {
      const attachment: PendingChatAttachment = {
        kind: 'image', name: '照片.png', size: 128, localPath: '/sandbox/photo', sha256: 'a'.repeat(64), uploaded: null
      };
      expect(formatPendingAttachmentStatus(attachment, 'queued')).assertEqual('等待上传');
      expect(formatPendingAttachmentStatus(attachment, 'sending')).assertEqual('准备上传…');
      attachment.uploadProgress = 0;
      expect(formatPendingAttachmentStatus(attachment, 'sending')).assertEqual('上传中 0%');
      attachment.uploadProgress = 67;
      expect(formatPendingAttachmentStatus(attachment, 'sending')).assertEqual('上传中 67%');
      attachment.uploadPhase = 'confirming';
      expect(formatPendingAttachmentStatus(attachment, 'sending')).assertEqual('100% · 等待服务器确认');
      attachment.uploadPhase = 'uploading';
      attachment.uploadProgress = 100;
      expect(formatPendingAttachmentStatus(attachment, 'sending')).assertEqual('100% · 等待服务器确认');
      expect(formatPendingAttachmentStatus(attachment, 'failed')).assertEqual('上传失败');
      const uploaded: ChatUploadedFile = {
        id: 'photo', name: attachment.name, size: attachment.size, mime: 'image/png',
        kind: 'image', sha256: attachment.sha256, deduplicated: true
      };
      attachment.uploaded = uploaded;
      expect(formatPendingAttachmentStatus(attachment, 'queued')).assertEqual('等待发送');
      expect(formatPendingAttachmentStatus(attachment, 'sending')).assertEqual('发送消息中…');
      expect(formatPendingAttachmentStatus(attachment, 'failed')).assertEqual('发送失败');
    });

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

    it('forwardsOnlyNonBlankUnrecalledTextWithoutFileSupport', 0, (): void => {
      const message = chatMessage('text', '  你好\n世界 ');
      expect(canForwardChatMessage(message, false)).assertTrue();
      expect(canForwardChatMessage(message, true)).assertTrue();
      message.recalledAt = '2026-12-01T00:01:00Z';
      expect(canForwardChatMessage(message, true)).assertFalse();
      message.recalledAt = '';
      expect(canForwardChatMessage(message, true)).assertFalse();
      expect(canForwardChatMessage(chatMessage('text', ''), true)).assertFalse();
      expect(canForwardChatMessage(chatMessage('text', ' \n\t　'), true)).assertFalse();
    });

    it('requiresFileSupportAndAnAvailableAttachmentForImagesAndFiles', 0, (): void => {
      for (const kind of ['image', 'file']) {
        const message = chatMessage(kind, '照片.png');
        expect(canForwardChatMessage(message, true)).assertFalse();
        message.attachment = null;
        expect(canForwardChatMessage(message, true)).assertFalse();
        message.attachment = {
          id: 'photo', name: '照片.png', size: 128, mime: 'image/png', sha256: 'a'.repeat(64), available: false
        };
        expect(canForwardChatMessage(message, true)).assertFalse();
        message.attachment.available = true;
        expect(canForwardChatMessage(message, false)).assertFalse();
        expect(canForwardChatMessage(message, true)).assertTrue();
        message.recalledAt = '2026-12-01T00:01:00Z';
        expect(canForwardChatMessage(message, true)).assertFalse();
      }
    });

    it('rejectsSystemAndFutureMessagesEvenWithAnAttachment', 0, (): void => {
      const message = chatMessage('system', '加入群聊');
      message.attachment = {
        id: 'file', name: '通知.txt', size: 16, mime: 'text/plain', sha256: 'b'.repeat(64), available: true
      };
      expect(canForwardChatMessage(message, true)).assertFalse();
      message.msgType = 'future';
      expect(canForwardChatMessage(message, true)).assertFalse();
    });

    it('collapsesDraftWhitespaceIntoASingleLine', 0, (): void => {
      expect(formatChatDraftPreview('')).assertEqual('');
      expect(formatChatDraftPreview(' \r\n\t　')).assertEqual('');
      expect(formatChatDraftPreview('你好😀')).assertEqual('你好😀');
      expect(formatChatDraftPreview('  第一行\r\n  第二行\t　 末尾  ')).assertEqual('第一行 第二行 末尾');
    });

    it('copiesAllConversationsForBlankForwardQueries', 0, (): void => {
      const list: ChatConversationSummary[] = [conversation('a', '项目组'), conversation('b', '大厅')];
      for (const keyword of ['', ' \n\t ']) {
        const result = filterForwardConversations(list, keyword);
        expect(result === list).assertFalse();
        expect(result.length).assertEqual(2);
        expect(result[0] === list[0]).assertTrue();
        expect(result[1] === list[1]).assertTrue();
      }
    });

    it('matchesForwardTargetsByNameNicknameOrUsernameInOriginalOrder', 0, (): void => {
      const group = conversation('a', 'Dev Team');
      const direct = conversation('b', '单聊');
      direct.kind = 'direct';
      direct.peer = { id: 'peer', username: 'Dev_001', nickname: 'Alice', online: false, lastActiveAt: null };
      const list: ChatConversationSummary[] = [group, direct];
      expect(filterForwardConversations(list, ' TeAM ')[0].id).assertEqual('a');
      expect(filterForwardConversations(list, ' LIc ')[0].id).assertEqual('b');
      expect(filterForwardConversations(list, 'v_00')[0].id).assertEqual('b');
      const both = filterForwardConversations(list, ' dEV ');
      expect(both.length).assertEqual(2);
      expect(both[0].id).assertEqual('a');
      expect(both[1].id).assertEqual('b');
      expect(filterForwardConversations(list, 'missing').length).assertEqual(0);
      expect(filterForwardConversations([], 'dev').length).assertEqual(0);
      expect(list.length).assertEqual(2);
    });

    it('fitsLandscapeAndPortraitImagesAndRoundsToWholeVp', 0, (): void => {
      const landscape = computeFittedImageSize(1600, 900, 200, 240, 64, 64);
      expect(landscape.width).assertEqual(200);
      expect(landscape.height).assertEqual(113);
      const portrait = computeFittedImageSize(900, 1600, 200, 240, 64, 64);
      expect(portrait.width).assertEqual(135);
      expect(portrait.height).assertEqual(240);
    });

    it('clampsThinImagesAndRespectsSmallerContainers', 0, (): void => {
      const tall = computeFittedImageSize(10, 4000, 200, 240, 72, 64);
      expect(tall.width).assertEqual(72);
      expect(tall.height).assertEqual(240);
      const wide = computeFittedImageSize(4000, 10, 200, 240, 72, 64);
      expect(wide.width).assertEqual(200);
      expect(wide.height).assertEqual(64);
      const small = computeFittedImageSize(200, 200, 50.8, 40.9, 72, 64);
      expect(small.width).assertEqual(50);
      expect(small.height).assertEqual(40);
    });

    it('usesBoundedFallbackForInvalidNaturalDimensions', 0, (): void => {
      for (const invalid of [0, -1, NaN, Infinity, -Infinity]) {
        const invalidWidth = computeFittedImageSize(invalid, 400, 240, 240, 64, 64);
        expect(invalidWidth.width).assertEqual(196);
        expect(invalidWidth.height).assertEqual(140);
        const invalidHeight = computeFittedImageSize(400, invalid, 120, 100, 64, 64);
        expect(invalidHeight.width).assertEqual(120);
        expect(invalidHeight.height).assertEqual(100);
      }
    });

    it('buildsSummariesAndReplyPreviews', 0, (): void => {
      expect(formatChatMessageSummary('text', '  第一行\n 第二行 ')).assertEqual('第一行 第二行');
      expect(formatChatMessageSummary('image', 'photo.jpg')).assertEqual('[图片]');
      expect(formatChatMessageSummary('file', ' 报告\t初稿 ')).assertEqual('[文件] 报告 初稿');
      expect(formatChatMessageSummary('system', ' 某人\n加入 ')).assertEqual('某人 加入');
      expect(formatChatMessageSummary('future', '消息')).assertEqual('[暂不支持的消息]');
      expect(formatChatMessageSummary('call', ' 语音通话 02:05 ')).assertEqual('[语音通话 02:05]');
      const message = chatMessage('file', '报告.zip');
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

    it('sortsPinnedConversationsFirstThenByActivity', 0, (): void => {
      const quiet = conversation('a-quiet', '安静');
      const busy = conversation('b-busy', '活跃');
      busy.lastMessageAt = '2026-12-10T00:00:00Z';
      const pinnedOld = conversation('c-pinned-old', '置顶旧');
      pinnedOld.pinnedAt = '2026-12-15T00:00:00Z';
      const pinnedNew = conversation('d-pinned-new', '置顶新');
      pinnedNew.pinnedAt = '2026-12-01T00:00:00Z';
      pinnedNew.lastMessageAt = '2026-12-11T00:00:00Z';
      const unpinned = conversation('e-unpinned', '取消置顶');
      unpinned.pinnedAt = null;
      const source = [quiet, unpinned, busy, pinnedOld, pinnedNew];
      const sorted = sortChatConversations(source);
      expect(sorted.map((item: ChatConversationSummary): string => item.id).join(','))
        .assertEqual('d-pinned-new,c-pinned-old,b-busy,a-quiet,e-unpinned');
      expect(source[0].id).assertEqual('a-quiet');
    });

    it('pinsAndFavoritesOnlyOrdinaryUnrecalledMessages', 0, (): void => {
      expect(canPinOrFavoriteChatMessage(chatMessage('text', '你好'))).assertTrue();
      expect(canPinOrFavoriteChatMessage(chatMessage('image', 'a.png'))).assertTrue();
      expect(canPinOrFavoriteChatMessage(chatMessage('file', 'a.zip'))).assertTrue();
      expect(canPinOrFavoriteChatMessage(chatMessage('system', '加入'))).assertFalse();
      expect(canPinOrFavoriteChatMessage(chatMessage('call', '语音通话 未接听'))).assertFalse();
      expect(canPinOrFavoriteChatMessage(chatMessage('future', '?'))).assertFalse();
      const recalled = chatMessage('text', '');
      recalled.recalledAt = '2026-12-01T00:01:00Z';
      expect(canPinOrFavoriteChatMessage(recalled)).assertFalse();
    });
  });
}
