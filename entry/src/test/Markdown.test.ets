import { describe, expect, it } from '@ohos/hypium';
import {
  applyMarkdownFormat, applySmartNewline, buildMarkdownPreviewBlocks, markdownToCopyText, MarkdownBlock, MarkdownBlockType,
  MarkdownEditResult, MarkdownFormatAction, MarkdownInlineSpan, parseMarkdownBlocks, parseMarkdownInline
} from '../main/ets/common/markdown';
import { extractChecklistProgress, parseMessageSegments, toggleChecklistItemAt } from '../main/ets/common/normalize';

function inlineText(spans: MarkdownInlineSpan[]): string {
  return spans.map<string>((span: MarkdownInlineSpan): string => span.text).join('');
}

function assertEdit(result: MarkdownEditResult | null, text: string, start: number, end: number = start): void {
  expect(result?.text).assertEqual(text);
  expect(result?.selectionStart).assertEqual(start);
  expect(result?.selectionEnd).assertEqual(end);
}

export default function markdownTest(): void {
  describe('Markdown', (): void => {
    it('parsesNestedEmphasisAndMergesIdenticalSpans', 0, (): void => {
      const spans = parseMarkdownInline('**粗体 *嵌套*** / *斜体 **粗体*** / ***组合*** / __粗__ _斜_ ~~删**线**~~');
      expect(inlineText(spans)).assertEqual('粗体 嵌套 / 斜体 粗体 / 组合 / 粗 斜 删线');
      expect(spans[0].bold).assertTrue();
      expect(spans[0].italic).assertFalse();
      expect(spans[1].bold).assertTrue();
      expect(spans[1].italic).assertTrue();
      expect(spans[3].italic).assertTrue();
      expect(spans[3].bold).assertFalse();
      expect(spans[4].bold).assertTrue();
      expect(spans[4].italic).assertTrue();
      expect(spans[6].bold).assertTrue();
      expect(spans[6].italic).assertTrue();
      expect(spans[12].strikethrough).assertTrue();
      expect(spans[13].strikethrough).assertTrue();
      expect(spans[13].bold).assertTrue();
      const merged = parseMarkdownInline('**甲**__乙__');
      expect(merged.length).assertEqual(1);
      expect(merged[0].text).assertEqual('甲乙');
      expect(merged[0].bold).assertTrue();
      expect(inlineText(parseMarkdownInline('a_b_c **未闭合 * 留白'))).assertEqual('a_b_c **未闭合 * 留白');
      expect(inlineText(parseMarkdownInline(''))).assertEqual('');
    });

    it('handlesDesktopColorsBreaksAndLiteralHtml', 0, (): void => {
      const spans = parseMarkdownInline(
        '<span data-note-color="red">**甲** _乙_ ~~丙~~ [丁](https://example.org) `**戊**`' +
        '<span data-note-color="blue">己</span>庚</span><br><br/>辛'
      );
      expect(inlineText(spans)).assertEqual('甲 乙 丙 丁 **戊**己庚\n\n辛');
      expect(spans[0].noteColor).assertEqual('red');
      expect(spans[0].bold).assertTrue();
      expect(spans[2].italic).assertTrue();
      expect(spans[4].strikethrough).assertTrue();
      expect(spans[6].linkUrl).assertEqual('https://example.org');
      expect(spans[6].noteColor).assertEqual('red');
      expect(spans[8].code).assertTrue();
      expect(spans[8].bold).assertFalse();
      expect(spans[9].noteColor).assertEqual('blue');
      expect(spans[10].noteColor).assertEqual('red');
      expect(spans[11].noteColor).assertEqual('');
      const literal = '<span data-note-color="gray">灰</span><i title="**x > y**">字</i>' +
        '<span data-note-color="green">未闭合';
      const plain = parseMarkdownInline(literal);
      expect(plain.length).assertEqual(1);
      expect(plain[0].text).assertEqual(literal);
      expect(plain[0].noteColor).assertEqual('');
      const withInner = parseMarkdownInline('<span data-note-color="green"><span class="x">内</span>外</span>');
      expect(withInner[0].text).assertEqual('<span class="x">内</span>外');
      expect(withInner[0].noteColor).assertEqual('green');
    });

    it('keepsCodeAndEscapedPunctuationLiteral', 0, (): void => {
      const source = '\u200b\\\\ \\* \\_ \\x \\` \\~ \\[ \\] \\( \\) \\# \\- \\+ \\! \\< \\>\ufeff';
      expect(inlineText(parseMarkdownInline(source))).assertEqual('\\ * _ \\x ` ~ [ ] ( ) # - + ! < >');
      const spans = parseMarkdownInline('`` `**a**<br>https://example.org` ``');
      expect(spans.length).assertEqual(1);
      expect(spans[0].text).assertEqual('`**a**<br>https://example.org`');
      expect(spans[0].code).assertTrue();
      expect(spans[0].linkUrl).assertEqual('');
      expect(inlineText(parseMarkdownInline('`未闭合'))).assertEqual('`未闭合');
      expect(inlineText(parseMarkdownInline('\\<br>'))).assertEqual('<br>');
      expect(inlineText(parseMarkdownInline('甲\\,乙'))).assertEqual('甲,乙');
    });

    it('linksValidHttpHostsAndRendersUnsafeLabelsAndImagesAsText', 0, (): void => {
      const spans = parseMarkdownInline('[**链接**](https://example.org/A_(b)?q=1#top) ' +
        '[**脚本**](javascript:alert(1)) [无主机](https:///x) [本地](http://localhost:8080) ' +
        '![配\\[图\\]](https://example.org/image.png) [IPv6](https://[::1]:443/a)');
      expect(inlineText(spans)).assertEqual('链接 **脚本** 无主机 本地 配[图] IPv6');
      expect(spans[0].bold).assertTrue();
      expect(spans[0].linkUrl).assertEqual('https://example.org/A_(b)?q=1#top');
      expect(spans[1].linkUrl).assertEqual('');
      expect(spans[2].linkUrl).assertEqual('http://localhost:8080');
      expect(spans[3].linkUrl).assertEqual('');
      expect(spans[4].linkUrl).assertEqual('https://[::1]:443/a');

      const badHosts: string[] = ['https://.', 'https://-host.test', 'https://a..b', 'http://256.1.0.1',
        'https://[1::2::3]', 'https://user@example.com', 'http://localhost:65536', 'ftp://example.org'];
      for (const url of badHosts) {
        const fallback = parseMarkdownInline('[标签](' + url + ')');
        expect(fallback.length).assertEqual(1);
        expect(fallback[0].text).assertEqual('标签');
        expect(fallback[0].linkUrl).assertEqual('');
      }
      expect(parseMarkdownInline('[国内](https://例子.中国)')[0].linkUrl).assertEqual('https://例子.中国');
    });

    it('alignsBareLinkBoundariesWithChatLinks', 0, (): void => {
      const source = '看 (https://example.com/A_(b))。xhttps://ignored.com HTTP://localhost:8080/a, ftp://x.test';
      const expected = parseMessageSegments(source);
      const actual = parseMarkdownInline(source);
      expect(inlineText(actual)).assertEqual(source);
      expect(actual.length).assertEqual(expected.length);
      for (let index = 0; index < actual.length; index++) {
        expect(actual[index].text).assertEqual(expected[index].text);
        expect(actual[index].linkUrl).assertEqual(expected[index].url);
      }
      const bold = parseMarkdownInline('**https://example.org**');
      expect(bold[0].linkUrl).assertEqual('https://example.org');
      expect(bold[0].bold).assertTrue();
    });

    it('groupsParagraphsAndQuotesAndParsesHeadingsAndDividers', 0, (): void => {
      const blocks = parseMarkdownBlocks('# 一级\r\n###### 六级 ###\r甲\n乙\n <br/> \n' +
        '丙\n\n> **丁**\n> 戊\n---\n***\n___\n####### 普通');
      expect(blocks.length).assertEqual(9);
      expect(blocks[0].type).assertEqual(MarkdownBlockType.HEADING);
      expect(blocks[0].level).assertEqual(1);
      expect(blocks[1].level).assertEqual(6);
      expect(inlineText(blocks[1].spans)).assertEqual('六级');
      expect(blocks[2].type).assertEqual(MarkdownBlockType.PARAGRAPH);
      expect(inlineText(blocks[2].spans)).assertEqual('甲\n乙');
      expect(inlineText(blocks[3].spans)).assertEqual('丙');
      expect(blocks[4].type).assertEqual(MarkdownBlockType.BLOCKQUOTE);
      expect(inlineText(blocks[4].spans)).assertEqual('丁\n戊');
      expect(blocks[4].spans[0].bold).assertTrue();
      for (let index = 5; index <= 7; index++) {
        expect(blocks[index].type).assertEqual(MarkdownBlockType.THEMATIC_BREAK);
      }
      expect(blocks[8].type).assertEqual(MarkdownBlockType.PARAGRAPH);
      expect(parseMarkdownBlocks(null).length).assertEqual(0);
      expect(parseMarkdownBlocks(undefined).length).assertEqual(0);
      expect(parseMarkdownBlocks(' \n<br>\n\u200b').length).assertEqual(0);
    });

    it('preservesFencedCodeAndMatchesTheExistingChecklistIndices', 0, (): void => {
      const source = '- [ ] 零\r\n````md extra\n# 示例  \n- [x] 围栏内 \n' +
        '```\n````tail\n~~~\n`````\r\t  2) [X] 一\n~~~\n* [ ] 隐藏\n~~~~\n' +
        '+ [x] 二 | 附注\r\n    - [ ] 三\n\u200b- [ ] 普通\n- [ ]不匹配\n4. [ ]';
      const blocks = parseMarkdownBlocks(source);
      const code = blocks[1];
      expect(code.type).assertEqual(MarkdownBlockType.CODE_BLOCK);
      expect(code.marker).assertEqual('````');
      expect(code.language).assertEqual('md');
      expect(code.code).assertEqual('# 示例  \n- [x] 围栏内 \n```\n````tail\n~~~');
      const tasks = blocks.filter((block: MarkdownBlock): boolean => block.type === MarkdownBlockType.TASK_ITEM);
      expect(tasks.length).assertEqual(5);
      expect(tasks.length).assertEqual(extractChecklistProgress(source)?.total);
      const toggledLines: string[] = ['- [ ] 零', '\t  2) [X] 一', '+ [x] 二 | 附注', '    - [ ] 三', '4. [ ]'];
      for (let index = 0; index < tasks.length; index++) {
        expect(tasks[index].checklistIndex).assertEqual(index);
        const original = toggledLines[index];
        const updated = original.replace(/\[[ xX]\]/, tasks[index].checked ? '[ ]' : '[x]');
        expect(toggleChecklistItemAt(source, index)).assertEqual(source.replace(original, updated));
      }
      expect(tasks[1].marker).assertEqual('2)');
      expect(tasks[1].checked).assertTrue();
      expect(tasks[1].level).assertEqual(2);
      expect(parseMarkdownBlocks('~~~sql\na\n- [x] b')[0].code).assertEqual('a\n- [x] b');
      expect(parseMarkdownBlocks('```\r\n  甲\r\n乙\r丙\n```')[0].code).assertEqual('  甲\r\n乙\r丙');
    });

    it('parsesListMarkersAndCapsIndentation', 0, (): void => {
      const blocks = parseMarkdownBlocks('- 一\n * 二\n\t+ 三\n\t\t\t\t  12. 四\n   9) 五');
      expect(blocks.length).assertEqual(5);
      expect(blocks[0].level).assertEqual(0);
      expect(blocks[1].level).assertEqual(0);
      expect(blocks[2].level).assertEqual(1);
      expect(blocks[2].marker).assertEqual('+');
      expect(blocks[2].type).assertEqual(MarkdownBlockType.BULLET_ITEM);
      expect(blocks[3].level).assertEqual(4);
      expect(blocks[3].type).assertEqual(MarkdownBlockType.ORDERED_ITEM);
      expect(blocks[3].marker).assertEqual('12.');
      expect(blocks[4].level).assertEqual(1);
      expect(blocks[4].marker).assertEqual('9)');
      expect(blocks[4].checklistIndex).assertEqual(-1);
    });

    it('parsesGfmTablesWithAlignmentEscapedPipesAndRaggedRows', 0, (): void => {
      const blocks = parseMarkdownBlocks('普通\n| **左** | 中 | 右 |\n| :--- | :---: | ---: |\n' +
        '| a\\|b | `c\\|d` | [链接](https://example.org) | 多余 |\n| 仅一列 |\n- [ ] 表格外 | 说明');
      expect(blocks.length).assertEqual(3);
      const table = blocks[1];
      expect(table.type).assertEqual(MarkdownBlockType.TABLE);
      expect(table.tableAligns.join(',')).assertEqual('left,center,right');
      expect(table.tableHeaders[0][0].text).assertEqual('左');
      expect(table.tableHeaders[0][0].bold).assertTrue();
      expect(table.tableRows.length).assertEqual(2);
      expect(table.tableRows[0].cells.length).assertEqual(3);
      expect(table.tableRows[0].cells[0][0].text).assertEqual('a|b');
      expect(table.tableRows[0].cells[1][0].text).assertEqual('c|d');
      expect(table.tableRows[0].cells[1][0].code).assertTrue();
      expect(table.tableRows[0].cells[2][0].linkUrl).assertEqual('https://example.org');
      expect(table.tableRows[1].cells[1].length).assertEqual(0);
      expect(blocks[2].checklistIndex).assertEqual(0);
      expect(parseMarkdownBlocks('a | b\n| --- |\n普通')[0].type).assertEqual(MarkdownBlockType.PARAGRAPH);
      expect(parseMarkdownBlocks('a\\|b\n---')[1].type).assertEqual(MarkdownBlockType.THEMATIC_BREAK);
      expect(parseMarkdownBlocks('| a |\n| - |\n一列')[0].tableRows.length).assertEqual(1);
    });

    it('skipsDividersAndLimitsThePreviewAndCodeLines', 0, (): void => {
      const source = '---\n# 甲\n___\n~~~\n1\n2\n3\n4\n~~~\n- [ ] 乙\n- 三\n- 四\n- 五';
      const preview = buildMarkdownPreviewBlocks(source);
      expect(preview.length).assertEqual(5);
      expect(preview[1].code).assertEqual('1\n2\n3');
      expect(preview[2].checklistIndex).assertEqual(0);
      expect(parseMarkdownBlocks(source)[3].code).assertEqual('1\n2\n3\n4');
      expect(buildMarkdownPreviewBlocks(source, 2.9).length).assertEqual(2);
      expect(buildMarkdownPreviewBlocks(source, 0).length).assertEqual(0);
      expect(buildMarkdownPreviewBlocks(source, -1).length).assertEqual(0);
      expect(buildMarkdownPreviewBlocks(source, Number.NaN).length).assertEqual(0);
      expect(buildMarkdownPreviewBlocks(null).length).assertEqual(0);
    });

    it('togglesInlineStylesInsideAndOutsideTheSelection', 0, (): void => {
      assertEdit(applyMarkdownFormat('甲乙', 200, -2, MarkdownFormatAction.BOLD), '**甲乙**', 2, 4);
      assertEdit(applyMarkdownFormat('前 **甲** 后', 4, 5, MarkdownFormatAction.BOLD), '前 甲 后', 2, 3);
      assertEdit(applyMarkdownFormat('__甲__', 0, 5, MarkdownFormatAction.BOLD), '甲', 0, 1);
      assertEdit(applyMarkdownFormat('_甲_', 1, 2, MarkdownFormatAction.ITALIC), '甲', 0, 1);
      assertEdit(applyMarkdownFormat('***甲***', 3, 4, MarkdownFormatAction.ITALIC), '**甲**', 2, 3);
      assertEdit(applyMarkdownFormat('**甲**', 0, 5, MarkdownFormatAction.ITALIC), '***甲***', 1, 6);
      assertEdit(applyMarkdownFormat('~~甲~~', 0, 5, MarkdownFormatAction.STRIKE), '甲', 0, 1);
      assertEdit(applyMarkdownFormat('[**甲**](https://example.org)', 3, 4, MarkdownFormatAction.BOLD),
        '[甲](https://example.org)', 1, 2);
      assertEdit(applyMarkdownFormat('`甲`', 0, 3, MarkdownFormatAction.INLINE_CODE), '甲', 0, 1);
      const inline = applyMarkdownFormat('`甲`', 0, 3, MarkdownFormatAction.BOLD);
      expect(inline.text).assertEqual('**`甲`**');
      const literal = applyMarkdownFormat('甲`', 0, 2, MarkdownFormatAction.INLINE_CODE);
      expect(parseMarkdownInline(literal.text)[0].text).assertEqual('甲`');
      assertEdit(applyMarkdownFormat(literal.text, literal.selectionStart, literal.selectionEnd,
        MarkdownFormatAction.INLINE_CODE), '甲`', 0, 2);
    });

    it('insertsAndSelectsInlinePlaceholdersAtClampedPositions', 0, (): void => {
      assertEdit(applyMarkdownFormat('', 0, 0, MarkdownFormatAction.BOLD), '**粗体文字**', 2, 6);
      assertEdit(applyMarkdownFormat('', 0, 0, MarkdownFormatAction.ITALIC), '*斜体文字*', 1, 5);
      assertEdit(applyMarkdownFormat('', 0, 0, MarkdownFormatAction.STRIKE), '~~删除线~~', 2, 5);
      assertEdit(applyMarkdownFormat('', 0, 0, MarkdownFormatAction.INLINE_CODE), '`代码`', 1, 3);
      assertEdit(applyMarkdownFormat('甲乙', Number.NaN, 0.5, MarkdownFormatAction.ITALIC), '*斜体文字*甲乙', 1, 5);
      assertEdit(applyMarkdownFormat('甲', Number.POSITIVE_INFINITY, 1, MarkdownFormatAction.ITALIC),
        '甲*斜体文字*', 2, 6);
    });

    it('formatsLinkTextAndPlacesTheSelectionInTheEditableField', 0, (): void => {
      const url = 'https://example.org/A_(b)';
      assertEdit(applyMarkdownFormat(url, 0, url.length, MarkdownFormatAction.LINK), '[链接文字](' + url + ')', 1, 5);
      assertEdit(applyMarkdownFormat('标题', 0, 2, MarkdownFormatAction.LINK), '[标题](https://)', 5, 13);
      assertEdit(applyMarkdownFormat('', 0, 0, MarkdownFormatAction.LINK), '[链接文字](https://)', 7, 15);
      const unsafe = 'https:///x';
      expect(applyMarkdownFormat(unsafe, 0, unsafe.length, MarkdownFormatAction.LINK).text)
        .assertEqual('[https:///x](https://)');
    });

    it('setsReplacesAndClearsColorSpansAndSelectsTheirContents', 0, (): void => {
      const red = '<span data-note-color="red">';
      const blue = '<span data-note-color="blue">';
      const violet = '<span data-note-color="violet">';
      const ending = '</span>';
      const content = '**甲**';
      const wrapped = red + content + ending;
      assertEdit(applyMarkdownFormat(content, 0, content.length, MarkdownFormatAction.COLOR_RED),
        wrapped, red.length, red.length + content.length);
      assertEdit(applyMarkdownFormat(wrapped, 0, wrapped.length, MarkdownFormatAction.COLOR_BLUE),
        blue + content + ending, blue.length, blue.length + content.length);
      assertEdit(applyMarkdownFormat(wrapped, red.length, red.length + content.length, MarkdownFormatAction.COLOR_RED),
        content, 0, content.length);
      assertEdit(applyMarkdownFormat(wrapped, 0, wrapped.length, MarkdownFormatAction.COLOR_CLEAR),
        content, 0, content.length);
      assertEdit(applyMarkdownFormat('甲', 0, 1, MarkdownFormatAction.COLOR_CLEAR), '甲', 0, 1);
      assertEdit(applyMarkdownFormat('甲', 1, 1, MarkdownFormatAction.COLOR_CLEAR), '甲', 1);
      assertEdit(applyMarkdownFormat('', 0, 0, MarkdownFormatAction.COLOR_VIOLET),
        violet + '彩色文字' + ending, violet.length, violet.length + 4);
      expect(parseMarkdownInline(applyMarkdownFormat('甲', 0, 1, MarkdownFormatAction.COLOR_AMBER).text)[0].noteColor)
        .assertEqual('amber');
      expect(parseMarkdownInline(applyMarkdownFormat('甲', 0, 1, MarkdownFormatAction.COLOR_GREEN).text)[0].noteColor)
        .assertEqual('green');
    });

    it('togglesHeadingQuoteAndListPrefixesAndKeepsIndentation', 0, (): void => {
      assertEdit(applyMarkdownFormat('  ## 甲', 5, 6, MarkdownFormatAction.H2), '  甲', 2, 3);
      assertEdit(applyMarkdownFormat('\t> 甲', 3, 4, MarkdownFormatAction.H3), '\t### 甲', 5, 6);
      assertEdit(applyMarkdownFormat('### 甲', 4, 4, MarkdownFormatAction.H1), '# 甲', 2);
      assertEdit(applyMarkdownFormat('  - [x] 甲', 8, 8, MarkdownFormatAction.CHECKLIST), '  甲', 2);
      assertEdit(applyMarkdownFormat('+ 甲', 2, 3, MarkdownFormatAction.BULLET), '甲', 0, 1);
      assertEdit(applyMarkdownFormat('甲', 1, 1, MarkdownFormatAction.QUOTE), '> 甲', 3);
      assertEdit(applyMarkdownFormat('> 甲', 3, 3, MarkdownFormatAction.QUOTE), '甲', 1);
    });

    it('renumbersMultilineSelectionsAndRespectsTheExclusiveEnd', 0, (): void => {
      const source = '前\r\n  - 甲\r\n\t7) 乙\r\n三\r\n尾';
      const start = source.indexOf('甲');
      const end = source.indexOf('尾');
      const ordered = '前\r\n  1. 甲\r\n\t2. 乙\r\n3. 三\r\n尾';
      assertEdit(applyMarkdownFormat(source, start, end, MarkdownFormatAction.ORDERED),
        ordered, ordered.indexOf('甲'), ordered.indexOf('尾'));
      const toggled = '前\r\n  甲\r\n\t乙\r\n三\r\n尾';
      assertEdit(applyMarkdownFormat(ordered, ordered.indexOf('甲'), ordered.indexOf('尾'), MarkdownFormatAction.ORDERED),
        toggled, toggled.indexOf('甲'), toggled.indexOf('尾'));
      const mixed = '- [X] 甲\n乙';
      expect(applyMarkdownFormat(mixed, 0, mixed.length, MarkdownFormatAction.CHECKLIST).text)
        .assertEqual('- [x] 甲\n- [ ] 乙');
    });

    it('insertsCodeBlocksAndThematicBreaksWithUsableSelections', 0, (): void => {
      assertEdit(applyMarkdownFormat('', 0, 0, MarkdownFormatAction.CODE_BLOCK), '```\n代码\n```', 4, 6);
      assertEdit(applyMarkdownFormat('前甲后', 1, 2, MarkdownFormatAction.CODE_BLOCK), '前\n```\n甲\n```\n后', 6, 7);
      const snippet = '```\nx\n```';
      const wrapped = applyMarkdownFormat(snippet, 0, snippet.length, MarkdownFormatAction.CODE_BLOCK);
      expect(parseMarkdownBlocks(wrapped.text)[0].code).assertEqual(snippet);
      assertEdit(applyMarkdownFormat('', 0, 0, MarkdownFormatAction.HR), '---\n', 4);
      assertEdit(applyMarkdownFormat('前后', 1, 1, MarkdownFormatAction.HR), '前\n---\n后', 6);
      assertEdit(applyMarkdownFormat('前\r\n后', 1, 1, MarkdownFormatAction.HR), '前\r\n---\r\n后', 8);
    });

    it('continuesTasksBulletsOrderedListsAndQuotesAtTheCursor', 0, (): void => {
      const task = '\t1. [X] 甲乙\r\n尾';
      const position = task.indexOf('乙');
      const continued = '\t1. [X] 甲\r\n\t- [ ] 乙\r\n尾';
      assertEdit(applySmartNewline(task, position), continued, continued.indexOf('乙'));
      assertEdit(applySmartNewline('  + 甲', 5), '  + 甲\n  + ', 10);
      assertEdit(applySmartNewline('* 甲', 3), '* 甲\n* ', 6);
      assertEdit(applySmartNewline('- 甲', 3), '- 甲\n- ', 6);
      assertEdit(applySmartNewline('9) 甲', 4), '9) 甲\n10) ', 9);
      assertEdit(applySmartNewline('009. 甲', 6), '009. 甲\n010. ', 12);
      const large = '9'.repeat(20) + '. 甲';
      const next = large + '\n1' + '0'.repeat(20) + '. ';
      assertEdit(applySmartNewline(large, large.length), next, next.length);
      assertEdit(applySmartNewline(' >甲', 3), ' >甲\n > ', 7);
    });

    it('exitsEmptyItemsAndAvoidsFencedCodeAndOrdinaryLines', 0, (): void => {
      assertEdit(applySmartNewline('前\n\t* [ ] \t\n后', 10), '前\n\t\n后', 3);
      assertEdit(applySmartNewline('9) ', 3), '', 0);
      assertEdit(applySmartNewline('  - [x]    ', 7), '  ', 2);
      assertEdit(applySmartNewline('- [ ]', 5), '', 0);
      assertEdit(applySmartNewline('>', 1), '', 0);
      expect(applySmartNewline('- 甲', 1)).assertNull();
      expect(applySmartNewline('# 标题', 4)).assertNull();
      expect(applySmartNewline('普通', 2)).assertNull();
      expect(applySmartNewline('* * *', 5)).assertNull();
      expect(applySmartNewline('````\n```\n- 甲', 11)).assertNull();
      expect(applySmartNewline('~~~\n> 甲', 7)).assertNull();
      const after = '~~~\n- 甲\n~~~~\n- 乙';
      assertEdit(applySmartNewline(after, after.length), after + '\n- ', after.length + 3);
    });

    it('copiesDesktopMarkdownWithNormalizedWhitespaceAndCompactLists', 0, (): void => {
      const source = '\u200b# 周报\r\n\r* [ ] 写总结  \r\n \r\n+ [x] 发邮件\n\n  * 子项 1.\\5 ' +
        '\n\n<br/>\n\n结尾 \\*重要\\*\ufeff';
      expect(markdownToCopyText(source)).assertEqual('# 周报\n\n- [ ] 写总结\n- [x] 发邮件\n  - 子项 1.\\5\n\n结尾 *重要*');
      expect(markdownToCopyText('* [ ] 第三章\n\n* [x] 第二章\n\n1. 一\n\n2) 二\n\n段落\n\n* 尾'))
        .assertEqual('- [ ] 第三章\n- [x] 第二章\n1. 一\n2) 二\n\n段落\n\n- 尾');
      expect(markdownToCopyText('甲 <br> 乙\n<BR />\n丙\\|丁\n\n\n\n尾')).assertEqual('甲 <br> 乙\n\n丙|丁\n\n尾');
      expect(markdownToCopyText(' \t\n <br>\n\u200b ')).assertEqual('');
      expect(markdownToCopyText(null)).assertEqual('');
      expect(markdownToCopyText(undefined)).assertEqual('');
    });
  });
}
