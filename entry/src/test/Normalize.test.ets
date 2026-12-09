import { describe, expect, it } from '@ohos/hypium';
import {
  extractChecklistProgress, isInsecureHttpUrl, markdownToPlainText, normalizeChatSearch, normalizeGroupName, normalizeMessageContent,
  normalizePriority, normalizeProject, normalizeServerUrl, normalizeStickyColor, normalizeTags, parseMessageSegments,
  resolveDisplayStickyColor, tagsFromDb, tagsToDb, toggleChecklistItemAt
} from '../main/ets/common/normalize';

export default function normalizeTest(): void {
  describe('Normalize', () => {
    it('cleansDeduplicatesAndCapsTagsByUnicodeCharacters', 0, () => {
      const tags: string[] = [' ##＃Wo,r，k\u0001 ', '#work', '😀'.repeat(25), '', '＃'];
      for (let index = 0; index < 12; index++) {
        tags.push('tag' + index);
      }
      const cleaned = normalizeTags(tags);
      expect(cleaned.length).assertEqual(10);
      expect(cleaned[0]).assertEqual('Work');
      expect(cleaned[1]).assertEqual('😀'.repeat(24));
      expect(tagsToDb(tagsFromDb(' #Work,work, 计划 '))).assertEqual('Work,计划');
      expect(tagsToDb(tagsFromDb(null))).assertEqual('');
    });

    it('normalizesProjectPriorityAndColors', 0, () => {
      expect(normalizeProject(' ＠@项\u0085目 ')).assertEqual('项目');
      expect(normalizeProject('字'.repeat(33))).assertEqual('字'.repeat(32));
      expect(normalizePriority(-1)).assertEqual(0);
      expect(normalizePriority(2.7)).assertEqual(2);
      expect(normalizePriority(4)).assertEqual(3);
      expect(normalizePriority(Number.NaN)).assertEqual(0);
      expect(normalizeStickyColor(' Blue ')).assertEqual('blue');
      expect(normalizeStickyColor(' NewColor ')).assertEqual(' NewColor ');
      expect(resolveDisplayStickyColor('')).assertEqual('green');
      expect(resolveDisplayStickyColor('NewColor')).assertEqual('green');
    });

    it('normalizesTheServerAddressAndRecognizesPlainHttp', 0, () => {
      expect(normalizeServerUrl(' HTTP://127.0.0.1:8080/// ')).assertEqual('http://127.0.0.1:8080');
      expect(normalizeServerUrl('https://[::1]:443/prefix/')).assertEqual('https://[::1]:443/prefix');
      expect(normalizeServerUrl('https:///missing-host')).assertNull();
      expect(normalizeServerUrl('https://user@example.com')).assertNull();
      expect(normalizeServerUrl('https://localhost:65536')).assertNull();
      expect(normalizeServerUrl('file:///tmp')).assertNull();
      expect(isInsecureHttpUrl('http://localhost:8080')).assertTrue();
      expect(isInsecureHttpUrl('https://localhost')).assertFalse();
    });

    it('validatesChatContentAndGroupNames', 0, () => {
      expect(normalizeMessageContent(' \r\n  一级  \r\n\t二级\t \r\n\r\n')).assertEqual('  一级\n\t二级');
      expect(normalizeMessageContent('    \n\t')).assertNull();
      expect(normalizeMessageContent('😀'.repeat(4000))).assertEqual('😀'.repeat(4000));
      expect(normalizeMessageContent('字'.repeat(4001))).assertNull();
      expect(normalizeGroupName(' 项目组 ')).assertEqual('项目组');
      expect(normalizeGroupName('名'.repeat(41))).assertNull();
    });

    it('normalizesChatSearchWithServerKeywordAndUnicodeLimits', 0, () => {
      expect(normalizeChatSearch(' 发布\t清单　发布 \n测试 ')).assertEqual('发布 清单 测试');
      expect(normalizeChatSearch('a b c d e')).assertEqual('a b c d e');
      expect(normalizeChatSearch('a b c d e f')).assertNull();
      expect(normalizeChatSearch(' \t')).assertNull();
      expect(normalizeChatSearch('😀'.repeat(100))).assertEqual('😀'.repeat(100));
      expect(normalizeChatSearch('😀'.repeat(99) + ' 字')).assertNull();
    });

    it('createsOnlyHttpLinksAndPreservesTheText', 0, () => {
      const content = '看 https://example.com/A_(b)。javascript:alert(1) ftp://a.io `http://code.io`';
      const segments = parseMessageSegments(content);
      expect(segments.length).assertEqual(3);
      expect(segments[0].isLink).assertFalse();
      expect(segments[1].isLink).assertTrue();
      expect(segments[1].url).assertEqual('https://example.com/A_(b)');
      expect(segments[2].text).assertContain('javascript:alert(1)');
      expect(segments.map(item => item.text).join('')).assertEqual(content);
      expect(parseMessageSegments('https:///x')[0].isLink).assertFalse();
      expect(parseMessageSegments('http://localhost')[0].isLink).assertTrue();
    });

    it('countsAndTogglesOnlyMarkdownChecklistItems', 0, () => {
      const content = '# 表单\r\n- [ ] 甲\r\n```md\r\n- [x] 示例\r\n```\r\n  2. [X] 乙';
      const progress = extractChecklistProgress(content);
      expect(progress?.completed).assertEqual(1);
      expect(progress?.total).assertEqual(2);
      expect(toggleChecklistItemAt(content, 1)).assertEqual(content.replace('[X] 乙', '[ ] 乙'));
      expect(toggleChecklistItemAt(content, 10)).assertEqual(content);
      expect(extractChecklistProgress('```\n- [x] 示例\n```')).assertNull();
      expect(markdownToPlainText('# 标题\n- [x] **内容** [链接](https://example.com)')).assertEqual('标题 内容 链接');
    });
  });
}
