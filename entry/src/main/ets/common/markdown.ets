export enum MarkdownBlockType {
  HEADING = 'heading',
  PARAGRAPH = 'paragraph',
  TASK_ITEM = 'task_item',
  BULLET_ITEM = 'bullet_item',
  ORDERED_ITEM = 'ordered_item',
  BLOCKQUOTE = 'blockquote',
  CODE_BLOCK = 'code_block',
  THEMATIC_BREAK = 'thematic_break',
  TABLE = 'table'
}

export type NoteTextColor = '' | 'red' | 'amber' | 'green' | 'blue' | 'violet';

export interface MarkdownInlineSpan {
  text: string;
  bold: boolean;
  italic: boolean;
  strikethrough: boolean;
  code: boolean;
  linkUrl: string;
  noteColor: NoteTextColor;
}

export interface MarkdownTableRow {
  cells: MarkdownInlineSpan[][];
}

export interface MarkdownBlock {
  type: MarkdownBlockType;
  level: number;
  checked: boolean;
  checklistIndex: number;
  marker: string;
  language: string;
  code: string;
  spans: MarkdownInlineSpan[];
  tableHeaders: MarkdownInlineSpan[][];
  tableAligns: string[];
  tableRows: MarkdownTableRow[];
}

export enum MarkdownFormatAction {
  BOLD = 'bold',
  ITALIC = 'italic',
  STRIKE = 'strike',
  INLINE_CODE = 'inline_code',
  LINK = 'link',
  H1 = 'h1',
  H2 = 'h2',
  H3 = 'h3',
  CHECKLIST = 'checklist',
  BULLET = 'bullet',
  ORDERED = 'ordered',
  QUOTE = 'quote',
  CODE_BLOCK = 'code_block',
  HR = 'hr',
  COLOR_RED = 'color_red',
  COLOR_AMBER = 'color_amber',
  COLOR_GREEN = 'color_green',
  COLOR_BLUE = 'color_blue',
  COLOR_VIOLET = 'color_violet',
  COLOR_CLEAR = 'color_clear'
}

export interface MarkdownEditResult {
  text: string;
  selectionStart: number;
  selectionEnd: number;
}

const LINE_END: RegExp = /\r\n?|\n/;
const LINE_ENDS: RegExp = /\r\n?|\n/g;
const ZERO_WIDTH: RegExp = /[\u200b\ufeff]/g;
const ESCAPE: RegExp = /\\([\\`*_{}\[\]()#+\-.!|~<>])/g;
const INLINE_ESCAPE: RegExp = /\\([,\\`*_{}\[\]()#+\-.!|~<>])/g;
const ESCAPABLE: string = ',\\`*_{}[]()#+-.!|~<>';
const LINE_BREAK_TAG: RegExp = /^<br[ \t]*\/?>$/i;
const HTML_TAG: RegExp = /^(?:<!--[\s\S]*?-->|<\/?[a-z][a-z0-9-]*(?=[\s/>])(?:[^<>"']|"[^"]*"|'[^']*')*>)/i;
const COLOR_OPEN: RegExp = /^<span data-note-color="(red|amber|green|blue|violet)">$/;
const COLOR_CLOSE: RegExp = /^<\/span[ \t]*>$/i;
const COLOR_END: string = '</span>';

// 清单和围栏必须使用与 normalize.ets 相同的规则，并在原始行上匹配。
const CHECKLIST_ITEM: RegExp = /^([ \t]*)([-*+]|\d+[.)])[ \t]+\[([ xX])\](?=\s|$)[ \t]*/;
const FENCE_LINE: RegExp = /^ {0,3}(`{3,}|~{3,})(.*)$/;
const THEMATIC_BREAK: RegExp = /^[ \t]*(?:(?:-[ \t]*){3,}|(?:\*[ \t]*){3,}|(?:_[ \t]*){3,})$/;
const HEADING: RegExp = /^([ \t]*)(#{1,6})(?:[ \t]+|$)/;
const QUOTE: RegExp = /^([ \t]*)>(?:[ \t])?/;
const LIST_ITEM: RegExp = /^([ \t]*)([-*+]|\d+[.)])(?:[ \t]+|$)/;
const ORDERED_MARKER: RegExp = /^\d/;

const HTTP_AUTHORITY: RegExp = /^https?:\/\/(\[[0-9a-f:.]+\]|[^\s:/?#@\[\]\\]+)(?::([0-9]{1,5}))?(?=[/?#]|$)/i;
const BARE_HTTP: RegExp = /^https?:\/\/[^\s<>"'`，。！？；：、（）【】《》「」\\]+/i;
const HOST_LABEL: RegExp = /^[\p{L}\p{N}](?:[\p{L}\p{N}\p{M}-]*[\p{L}\p{N}\p{M}])?$/u;
const INLINE_PUNCTUATION: RegExp = /[\p{P}\p{S}]/u;

function isIpv4(host: string): boolean {
  const parts = host.split('.');
  return parts.length === 4 && parts.every((part: string): boolean => /^\d{1,3}$/.test(part) && Number(part) <= 255);
}

function isIpv6(host: string): boolean {
  const halves = host.split('::');
  if (halves.length > 2) {
    return false;
  }
  let groups = 0;
  for (let index = 0; index < halves.length; index++) {
    const half = halves[index];
    if (half === '') {
      continue;
    }
    const parts = half.split(':');
    for (let partIndex = 0; partIndex < parts.length; partIndex++) {
      const part = parts[partIndex];
      if (/^[0-9a-f]{1,4}$/i.test(part)) {
        groups++;
      } else if (index === halves.length - 1 && partIndex === parts.length - 1 && isIpv4(part)) {
        groups += 2;
      } else {
        return false;
      }
    }
  }
  return halves.length === 2 ? groups < 8 : groups === 8;
}

function isMarkdownHttpUrl(url: string): boolean {
  if (/[\s\\<>"'`\x00-\x1f\x7f-\x9f]/.test(url)) {
    return false;
  }
  const match = HTTP_AUTHORITY.exec(url);
  if (match === null || (match[2] !== undefined && Number(match[2]) > 65535)) {
    return false;
  }
  const authority = match[1];
  if (authority.startsWith('[')) {
    return isIpv6(authority.slice(1, -1));
  }
  const host = authority.endsWith('.') ? authority.slice(0, -1) : authority;
  if (/^[\d.]+$/.test(host)) {
    return isIpv4(host);
  }
  return host.length <= 253 && host.split('.').every((label: string): boolean => label.length <= 63 &&
    HOST_LABEL.test(label));
}

function unescapeMarkdown(source: string): string {
  return source.replace(ESCAPE, '$1');
}

function isEscapeAt(source: string, index: number): boolean {
  return source.charAt(index) === '\\' && index + 1 < source.length && ESCAPABLE.includes(source.charAt(index + 1));
}

function runEnd(source: string, start: number): number {
  const marker = source.charAt(start);
  let end = start + 1;
  while (source.charAt(end) === marker) {
    end++;
  }
  return end;
}

function codeEnd(source: string, start: number, openEnd: number): number {
  let cursor = source.indexOf('`', openEnd);
  while (cursor >= 0) {
    const end = runEnd(source, cursor);
    if (end - cursor === openEnd - start) {
      return end;
    }
    cursor = source.indexOf('`', end);
  }
  return -1;
}

interface MarkdownRange {
  start: number;
  end: number;
}

interface MarkdownInlinePair extends MarkdownRange {
  contentStart: number;
  contentEnd: number;
  marker: string;
  noteColor: NoteTextColor;
}

enum MarkdownTokenKind {
  TEXT,
  CODE,
  LINK,
  DELIMITER,
  HTML
}

class MarkdownToken {
  kind: MarkdownTokenKind;
  text: string;
  start: number;
  end: number;
  url: string = '';
  remaining: number;
  opened: number = 0;
  canClose: boolean = false;
  opening: MarkdownInlinePair[] = [];
  closing: MarkdownInlinePair[] = [];

  constructor(kind: MarkdownTokenKind, text: string, start: number, end: number) {
    this.kind = kind;
    this.text = text;
    this.start = start;
    this.end = end;
    this.remaining = end - start;
  }
}

interface MarkdownTokenStream {
  tokens: MarkdownToken[];
  pairs: MarkdownInlinePair[];
}

function findLinkLabels(source: string): Map<number, number> {
  const labels = new Map<number, number>();
  if (!source.includes('](')) {
    return labels;
  }
  const openings: number[] = [];
  for (let index = 0; index < source.length; index++) {
    const character = source.charAt(index);
    if (isEscapeAt(source, index)) {
      index++;
    } else if (character === '`') {
      const openEnd = runEnd(source, index);
      const closeEnd = codeEnd(source, index, openEnd);
      index = (closeEnd < 0 ? openEnd : closeEnd) - 1;
    } else if (character === '[') {
      openings.push(index);
    } else if (character === ']') {
      const open = openings.pop();
      if (open !== undefined && source.charAt(index + 1) === '(') {
        labels.set(open, index);
      }
    }
  }
  return labels;
}

function findLinkDestinationEnd(source: string, start: number): number {
  if (source.charAt(start) === '<') {
    const close = source.indexOf('>', start + 1);
    return close >= 0 && source.charAt(close + 1) === ')' ? close + 1 : -1;
  }
  let depth = 1;
  for (let index = start; index < source.length; index++) {
    const character = source.charAt(index);
    if (isEscapeAt(source, index)) {
      index++;
    } else if (character === '(') {
      depth++;
    } else if (character === ')') {
      depth--;
      if (depth === 0) {
        return index;
      }
    } else if (character === '\n' || character === '\r') {
      break;
    }
  }
  return -1;
}

function readLink(source: string, start: number, labels: Map<number, number>): MarkdownToken | null {
  const image = source.charAt(start) === '!';
  const open = image ? start + 1 : start;
  const close = labels.get(open);
  if (close === undefined) {
    return null;
  }
  const destinationStart = close + 2;
  const end = findLinkDestinationEnd(source, destinationStart);
  if (end < 0) {
    return null;
  }
  const label = source.slice(open + 1, close);
  let destination = source.slice(destinationStart, end);
  if (destination.startsWith('<') && destination.endsWith('>')) {
    destination = destination.slice(1, -1);
  }
  const url = unescapeMarkdown(destination);
  if (image || !isMarkdownHttpUrl(url)) {
    return new MarkdownToken(MarkdownTokenKind.TEXT, label.replace(INLINE_ESCAPE, '$1'), start, end + 1);
  }
  const token = new MarkdownToken(MarkdownTokenKind.LINK, label, start, end + 1);
  token.url = url;
  return token;
}

function trimBareUrl(candidate: string, delimiters: MarkdownToken[]): string {
  let end = candidate.length;
  while (end > 0) {
    const last = candidate.charAt(end - 1);
    const pair = ')]}'.indexOf(last);
    if ('.,;:!?'.includes(last) ||
      (pair >= 0 && candidate.slice(0, end).split(last).length >
        candidate.slice(0, end).split('([{'.charAt(pair)).length)) {
      end--;
      continue;
    }
    if ('*_~'.includes(last)) {
      let suffix = end - 1;
      while (candidate.charAt(suffix - 1) === last) {
        suffix--;
      }
      const minimum = last === '~' ? 2 : 1;
      if (end - suffix >= minimum && delimiters.some((token: MarkdownToken): boolean =>
        token.text.charAt(0) === last && token.remaining >= minimum)) {
        end = suffix;
        continue;
      }
    }
    break;
  }
  return candidate.slice(0, end);
}

function readBareLink(source: string, start: number, delimiters: MarkdownToken[]): MarkdownToken | null {
  const previous = source.charAt(start - 1);
  if (/[a-z0-9+.:/@-]/i.test(previous)) {
    return null;
  }
  const candidate = BARE_HTTP.exec(source.slice(start))?.[0] ?? '';
  const url = trimBareUrl(candidate, delimiters);
  if (!isMarkdownHttpUrl(url)) {
    return null;
  }
  const token = new MarkdownToken(MarkdownTokenKind.TEXT, url, start, start + url.length);
  token.url = url;
  return token;
}

function isWhitespace(character: string): boolean {
  return character === '' || /\s/.test(character);
}

function pairEmphasis(source: string, token: MarkdownToken, delimiters: MarkdownToken[],
  pairs: MarkdownInlinePair[]): void {
  const marker = token.text.charAt(0);
  const minimum = marker === '~' ? 2 : 1;
  const before = source.charAt(token.start - 1);
  const after = source.charAt(token.end);
  const beforePunctuation = INLINE_PUNCTUATION.test(before);
  const afterPunctuation = INLINE_PUNCTUATION.test(after);
  const leftFlanking = !isWhitespace(after) && (!afterPunctuation || isWhitespace(before) || beforePunctuation);
  const rightFlanking = !isWhitespace(before) && (!beforePunctuation || isWhitespace(after) || afterPunctuation);
  const canOpen = leftFlanking && (marker !== '_' || !rightFlanking || beforePunctuation);
  const canClose = rightFlanking && (marker !== '_' || !leftFlanking || afterPunctuation);
  token.canClose = canClose;
  let consumed = 0;
  if (canClose) {
    let openerIndex = delimiters.length - 1;
    while (openerIndex >= 0 && token.remaining >= minimum) {
      const opener = delimiters[openerIndex];
      const openLength = opener.text.length;
      const closeLength = token.text.length;
      const ambiguous = marker !== '~' && (opener.canClose || canOpen) &&
        (openLength + closeLength) % 3 === 0 && (openLength % 3 !== 0 || closeLength % 3 !== 0);
      if (opener.text.charAt(0) !== marker || ambiguous) {
        openerIndex--;
        continue;
      }
      let length = minimum;
      if (marker !== '~' && opener.remaining >= 2 && token.remaining >= 2) {
        length = opener.remaining === 3 && token.remaining === 3 ? 3 : 2;
      }
      const openEnd = opener.end - opener.opened;
      const closeStart = token.start + consumed;
      const pair: MarkdownInlinePair = {
        start: openEnd - length, contentStart: openEnd, contentEnd: closeStart, end: closeStart + length,
        marker: marker.repeat(length), noteColor: ''
      };
      opener.opening.push(pair);
      opener.opened += length;
      token.closing.push(pair);
      pairs.push(pair);
      opener.remaining -= length;
      token.remaining -= length;
      consumed += length;
      delimiters.length = opener.remaining < minimum ? openerIndex : openerIndex + 1;
      openerIndex = delimiters.length - 1;
    }
  }
  if (canOpen && token.remaining >= minimum) {
    delimiters.push(token);
  }
}

function pairHtml(token: MarkdownToken, htmlSpans: MarkdownToken[], pairs: MarkdownInlinePair[]): void {
  if (/^<span(?=[\s/>])/i.test(token.text) && !token.text.endsWith('/>')) {
    htmlSpans.push(token);
  } else if (COLOR_CLOSE.test(token.text)) {
    const opener = htmlSpans.pop();
    const color = opener === undefined ? undefined : COLOR_OPEN.exec(opener.text)?.[1];
    if (opener === undefined || color === undefined) {
      return;
    }
    const pair: MarkdownInlinePair = {
      start: opener.start, contentStart: opener.end, contentEnd: token.start, end: token.end,
      marker: '', noteColor: color as NoteTextColor
    };
    opener.opening.push(pair);
    token.closing.push(pair);
    opener.remaining = 0;
    token.remaining = 0;
    pairs.push(pair);
  }
}

function tokenizeInline(source: string, allowLinks: boolean): MarkdownTokenStream {
  const tokens: MarkdownToken[] = [];
  const pairs: MarkdownInlinePair[] = [];
  const delimiters: MarkdownToken[] = [];
  const htmlSpans: MarkdownToken[] = [];
  const labels = allowLinks ? findLinkLabels(source) : new Map<number, number>();
  let index = 0;
  let plain = '';
  while (index < source.length) {
    const character = source.charAt(index);
    if (isEscapeAt(source, index)) {
      plain += source.charAt(index + 1);
      index += 2;
      continue;
    }
    let token: MarkdownToken | null = null;
    if (character === '`') {
      const openEnd = runEnd(source, index);
      const end = codeEnd(source, index, openEnd);
      if (end < 0) {
        plain += source.slice(index, openEnd);
        index = openEnd;
        continue;
      }
      const marker = source.slice(index, openEnd);
      const closeStart = end - marker.length;
      const raw = source.slice(openEnd, closeStart);
      const padding = raw.startsWith(' ') && raw.endsWith(' ') && /[^ ]/.test(raw) ? 1 : 0;
      const pair: MarkdownInlinePair = {
        start: index, contentStart: openEnd + padding, contentEnd: closeStart - padding, end: end,
        marker: marker, noteColor: ''
      };
      pairs.push(pair);
      token = new MarkdownToken(MarkdownTokenKind.CODE, source.slice(pair.contentStart, pair.contentEnd), index, end);
    } else if (character === '*' || character === '_' || character === '~') {
      const end = runEnd(source, index);
      token = new MarkdownToken(MarkdownTokenKind.DELIMITER, source.slice(index, end), index, end);
      pairEmphasis(source, token, delimiters, pairs);
    } else if (character === '<') {
      const tag = HTML_TAG.exec(source.slice(index))?.[0];
      if (tag !== undefined) {
        token = new MarkdownToken(MarkdownTokenKind.HTML, tag, index, index + tag.length);
        pairHtml(token, htmlSpans, pairs);
      }
    } else if (allowLinks && (character === '[' || source.startsWith('![', index))) {
      token = readLink(source, index, labels);
    } else if (allowLinks && (character === 'h' || character === 'H')) {
      token = readBareLink(source, index, delimiters);
    }
    if (token === null) {
      plain += character;
      index++;
      continue;
    }
    if (plain !== '') {
      tokens.push(new MarkdownToken(MarkdownTokenKind.TEXT, plain, index, index));
      plain = '';
    }
    tokens.push(token);
    index = token.end;
  }
  if (plain !== '') {
    tokens.push(new MarkdownToken(MarkdownTokenKind.TEXT, plain, index, index));
  }
  return { tokens: tokens, pairs: pairs };
}

class MarkdownInlineStyles {
  bold: number = 0;
  italic: number = 0;
  strike: number = 0;
  colors: NoteTextColor[] = [];

  update(pair: MarkdownInlinePair, change: number): void {
    if (pair.noteColor !== '') {
      if (change > 0) {
        this.colors.push(pair.noteColor);
      } else {
        this.colors.pop();
      }
    } else if (pair.marker.startsWith('~')) {
      this.strike += change;
    } else {
      if (pair.marker.length >= 2) {
        this.bold += change;
      }
      if (pair.marker.length % 2 === 1) {
        this.italic += change;
      }
    }
  }

  apply(span: MarkdownInlineSpan): void {
    span.bold = span.bold || this.bold > 0;
    span.italic = span.italic || this.italic > 0;
    span.strikethrough = span.strikethrough || this.strike > 0;
    if (span.noteColor === '') {
      span.noteColor = this.colors[this.colors.length - 1] ?? '';
    }
  }
}

function appendSpan(spans: MarkdownInlineSpan[], span: MarkdownInlineSpan): void {
  if (span.text === '') {
    return;
  }
  const last = spans[spans.length - 1];
  if (last !== undefined && last.bold === span.bold && last.italic === span.italic &&
    last.strikethrough === span.strikethrough && last.code === span.code &&
    last.linkUrl === span.linkUrl && last.noteColor === span.noteColor) {
    last.text += span.text;
  } else {
    spans.push(span);
  }
}

function renderInline(source: string, allowLinks: boolean): MarkdownInlineSpan[] {
  const spans: MarkdownInlineSpan[] = [];
  const styles = new MarkdownInlineStyles();
  for (const token of tokenizeInline(source, allowLinks).tokens) {
    for (const pair of token.closing) {
      styles.update(pair, -1);
    }
    if (token.kind === MarkdownTokenKind.LINK) {
      for (const span of renderInline(token.text, false)) {
        span.linkUrl = token.url;
        styles.apply(span);
        appendSpan(spans, span);
      }
    } else {
      let content = token.text;
      if (token.kind === MarkdownTokenKind.DELIMITER || token.kind === MarkdownTokenKind.HTML) {
        content = LINE_BREAK_TAG.test(token.text) ? '\n' : token.text.slice(0, token.remaining);
      }
      const span: MarkdownInlineSpan = {
        text: content, bold: false, italic: false, strikethrough: false,
        code: token.kind === MarkdownTokenKind.CODE, linkUrl: token.url, noteColor: ''
      };
      styles.apply(span);
      appendSpan(spans, span);
    }
    for (const pair of token.opening) {
      styles.update(pair, 1);
    }
  }
  return spans;
}

export function parseMarkdownInline(source: string): MarkdownInlineSpan[] {
  return renderInline(source.replace(ZERO_WIDTH, ''), true);
}

interface MarkdownLinePrefix {
  type: MarkdownBlockType;
  indent: string;
  marker: string;
  end: number;
  checked: boolean;
}

function readLinePrefix(line: string): MarkdownLinePrefix | null {
  const task = CHECKLIST_ITEM.exec(line);
  if (task !== null) {
    return {
      type: MarkdownBlockType.TASK_ITEM, indent: task[1], marker: task[2], end: task[0].length,
      checked: task[3] !== ' '
    };
  }
  const heading = HEADING.exec(line);
  if (heading !== null) {
    return {
      type: MarkdownBlockType.HEADING, indent: heading[1], marker: heading[2], end: heading[0].length, checked: false
    };
  }
  const quote = QUOTE.exec(line);
  if (quote !== null) {
    return { type: MarkdownBlockType.BLOCKQUOTE, indent: quote[1], marker: '>', end: quote[0].length, checked: false };
  }
  const list = LIST_ITEM.exec(line);
  if (list === null) {
    return null;
  }
  const type = ORDERED_MARKER.test(list[2]) ? MarkdownBlockType.ORDERED_ITEM : MarkdownBlockType.BULLET_ITEM;
  return { type: type, indent: list[1], marker: list[2], end: list[0].length, checked: false };
}

function isFenceClose(match: RegExpExecArray, opening: string): boolean {
  return match[1].startsWith(opening) && match[2].trim() === '';
}

function isBlankLine(line: string): boolean {
  const trimmed = line.replace(ZERO_WIDTH, '').trim();
  return trimmed === '' || LINE_BREAK_TAG.test(trimmed);
}

function makeBlock(type: MarkdownBlockType): MarkdownBlock {
  return {
    type: type, level: 0, checked: false, checklistIndex: -1, marker: '', language: '', code: '',
    spans: [], tableHeaders: [], tableAligns: [], tableRows: []
  };
}

function isBlockBoundary(line: string): boolean {
  return isBlankLine(line) || FENCE_LINE.test(line) || THEMATIC_BREAK.test(line) || readLinePrefix(line) !== null;
}

function splitTableCells(line: string): string[] {
  const trimmed = line.trim();
  const cells: string[] = [];
  let start = 0;
  let content = '';
  for (let index = 0; index < trimmed.length; index++) {
    if (isEscapeAt(trimmed, index)) {
      if (trimmed.charAt(index + 1) === '|') {
        content += trimmed.slice(start, index) + '|';
        start = index + 2;
      }
      index++;
    } else if (trimmed.charAt(index) === '|') {
      if (index > 0) {
        cells.push((content + trimmed.slice(start, index)).trim());
      }
      content = '';
      start = index + 1;
    }
  }
  if (start < trimmed.length || cells.length === 0) {
    cells.push((content + trimmed.slice(start)).trim());
  }
  return cells;
}

function readTableAligns(header: string, divider: string): string[] {
  const unescapedPipe: RegExp = /(?:^|[^\\])(?:\\\\)*\|/;
  if (!/^[ \t|:-]*-[ \t|:-]*$/.test(divider) || (!unescapedPipe.test(header) && !divider.includes('|'))) {
    return [];
  }
  const cells = splitTableCells(divider);
  if (splitTableCells(header).length !== cells.length) {
    return [];
  }
  const aligns: string[] = [];
  for (const cell of cells) {
    if (!/^:?-+:?$/.test(cell)) {
      return [];
    }
    aligns.push(cell.endsWith(':') ? (cell.startsWith(':') ? 'center' : 'right') : 'left');
  }
  return aligns;
}

function parseTableCells(line: string, columns: number): MarkdownInlineSpan[][] {
  const cells = splitTableCells(line);
  const result: MarkdownInlineSpan[][] = [];
  for (let column = 0; column < columns; column++) {
    result.push(parseMarkdownInline(cells[column] ?? ''));
  }
  return result;
}

class MarkdownBlockReader {
  lines: string[];
  lineEndings: string[];
  index: number = 0;
  checklistIndex: number = 0;

  constructor(source: string) {
    this.lines = source.split(LINE_END);
    this.lineEndings = source.match(LINE_ENDS) ?? [];
  }

  readCode(fence: RegExpExecArray, preview: boolean): MarkdownBlock {
    const block = makeBlock(MarkdownBlockType.CODE_BLOCK);
    block.marker = fence[1];
    block.language = fence[2].trim().split(/\s+/, 1)[0];
    const start = ++this.index;
    while (this.index < this.lines.length) {
      const closing = FENCE_LINE.exec(this.lines[this.index]);
      if (closing !== null && isFenceClose(closing, block.marker)) {
        break;
      }
      this.index++;
    }
    const end = preview ? Math.min(this.index, start + 3) : this.index;
    const content: string[] = [];
    for (let index = start; index < end; index++) {
      if (index > start) {
        content.push(this.lineEndings[index - 1]);
      }
      content.push(this.lines[index]);
    }
    block.code = content.join('');
    if (this.index < this.lines.length) {
      this.index++;
    }
    return block;
  }

  readQuote(first: MarkdownLinePrefix): MarkdownBlock {
    const block = makeBlock(MarkdownBlockType.BLOCKQUOTE);
    block.marker = first.marker;
    const lines: string[] = [];
    let quote = QUOTE.exec(this.lines[this.index]);
    while (quote !== null) {
      lines.push(this.lines[this.index].slice(quote[0].length));
      this.index++;
      quote = this.index < this.lines.length ? QUOTE.exec(this.lines[this.index]) : null;
    }
    block.spans = parseMarkdownInline(lines.join('\n'));
    return block;
  }

  readPrefixed(line: string, prefix: MarkdownLinePrefix): MarkdownBlock {
    if (prefix.type === MarkdownBlockType.BLOCKQUOTE) {
      return this.readQuote(prefix);
    }
    this.index++;
    const block = makeBlock(prefix.type);
    block.marker = prefix.marker;
    let content = line.slice(prefix.end);
    if (prefix.type === MarkdownBlockType.HEADING) {
      block.level = prefix.marker.length;
      content = content.replace(/(?:^|[ \t]+)#+[ \t]*$/, '').trimEnd();
    } else {
      const spaces = prefix.indent.replace(/\t/g, '  ').length;
      block.level = Math.min(4, Math.floor(spaces / 2));
      if (prefix.type === MarkdownBlockType.TASK_ITEM) {
        block.checked = prefix.checked;
        block.checklistIndex = this.checklistIndex++;
      }
    }
    block.spans = parseMarkdownInline(content);
    return block;
  }

  readTable(aligns: string[]): MarkdownBlock {
    const block = makeBlock(MarkdownBlockType.TABLE);
    block.tableAligns = aligns;
    block.tableHeaders = parseTableCells(this.lines[this.index], aligns.length);
    this.index += 2;
    while (this.index < this.lines.length && !isBlockBoundary(this.lines[this.index])) {
      const row: MarkdownTableRow = { cells: parseTableCells(this.lines[this.index], aligns.length) };
      block.tableRows.push(row);
      this.index++;
    }
    return block;
  }

  readParagraph(): MarkdownBlock {
    const block = makeBlock(MarkdownBlockType.PARAGRAPH);
    const start = this.index++;
    while (this.index < this.lines.length && !isBlockBoundary(this.lines[this.index]) &&
      readTableAligns(this.lines[this.index], this.lines[this.index + 1] ?? '').length === 0) {
      this.index++;
    }
    block.spans = parseMarkdownInline(this.lines.slice(start, this.index).join('\n'));
    return block;
  }

  read(preview: boolean): MarkdownBlock | null {
    const line = this.lines[this.index];
    if (isBlankLine(line)) {
      this.index++;
      return null;
    }
    const fence = FENCE_LINE.exec(line);
    if (fence !== null) {
      return this.readCode(fence, preview);
    }
    if (THEMATIC_BREAK.test(line)) {
      this.index++;
      return preview ? null : makeBlock(MarkdownBlockType.THEMATIC_BREAK);
    }
    const prefix = readLinePrefix(line);
    if (prefix !== null) {
      return this.readPrefixed(line, prefix);
    }
    const aligns = readTableAligns(line, this.lines[this.index + 1] ?? '');
    return aligns.length > 0 ? this.readTable(aligns) : this.readParagraph();
  }
}

function collectMarkdownBlocks(source: string | null | undefined, maxBlocks: number, preview: boolean): MarkdownBlock[] {
  const blocks: MarkdownBlock[] = [];
  const reader = new MarkdownBlockReader(source ?? '');
  while (reader.index < reader.lines.length && blocks.length < maxBlocks) {
    const block = reader.read(preview);
    if (block !== null) {
      blocks.push(block);
    }
  }
  return blocks;
}

export function parseMarkdownBlocks(source: string | null | undefined): MarkdownBlock[] {
  return collectMarkdownBlocks(source, Number.POSITIVE_INFINITY, false);
}

export function buildMarkdownPreviewBlocks(source: string | null | undefined, maxBlocks: number = 5): MarkdownBlock[] {
  return collectMarkdownBlocks(source, Math.trunc(maxBlocks), true);
}

function clampPosition(text: string, position: number): number {
  return Number.isNaN(position) ? 0 : Math.max(0, Math.min(text.length, Math.trunc(position)));
}

function replaceSelection(text: string, range: MarkdownRange, replacement: string, start: number,
  end: number = start): MarkdownEditResult {
  return {
    text: text.slice(0, range.start) + replacement + text.slice(range.end),
    selectionStart: range.start + start, selectionEnd: range.start + end
  };
}

function sameInlineAction(pair: MarkdownInlinePair, action: MarkdownFormatAction): boolean {
  switch (action) {
    case MarkdownFormatAction.BOLD:
      return /^[*_]{2,3}$/.test(pair.marker);
    case MarkdownFormatAction.ITALIC:
      return /^[*_]$|^[*_]{3}$/.test(pair.marker);
    case MarkdownFormatAction.STRIKE:
      return pair.marker === '~~';
    case MarkdownFormatAction.INLINE_CODE:
      return pair.marker.startsWith('`');
    default:
      return pair.noteColor !== '';
  }
}

function findEditPair(pairs: MarkdownInlinePair[], range: MarkdownRange,
  action: MarkdownFormatAction): MarkdownInlinePair | null {
  for (const pair of pairs) {
    if (!sameInlineAction(pair, action)) {
      continue;
    }
    if ((pair.contentStart === range.start && pair.contentEnd === range.end) ||
      (pair.start === range.start && pair.end === range.end)) {
      return pair;
    }
    // A triple delimiter also surrounds a selection containing just the other emphasis layer.
    if (pair.marker.length === 3 && (pair.marker === '***' || pair.marker === '___')) {
      const width = action === MarkdownFormatAction.BOLD ? 2 : 1;
      if (pair.start + width === range.start && pair.end - width === range.end) {
        return pair;
      }
    }
  }
  return null;
}

function pairForSelection(text: string, range: MarkdownRange, action: MarkdownFormatAction): MarkdownInlinePair | null {
  const stream = tokenizeInline(text, true);
  const pair = findEditPair(stream.pairs, range, action);
  if (pair !== null) {
    return pair;
  }
  for (const token of stream.tokens) {
    const labelStart = token.start + 1;
    if (token.kind !== MarkdownTokenKind.LINK || range.start < labelStart || range.end > labelStart + token.text.length) {
      continue;
    }
    const labelRange: MarkdownRange = { start: range.start - labelStart, end: range.end - labelStart };
    const labelPair = findEditPair(tokenizeInline(token.text, false).pairs, labelRange, action);
    if (labelPair !== null) {
      labelPair.start += labelStart;
      labelPair.contentStart += labelStart;
      labelPair.contentEnd += labelStart;
      labelPair.end += labelStart;
      return labelPair;
    }
  }
  return null;
}

function longestBacktickRun(text: string): number {
  let longest = 0;
  for (const match of text.match(/`+/g) ?? []) {
    longest = Math.max(longest, match.length);
  }
  return longest;
}

function formatInline(text: string, range: MarkdownRange, action: MarkdownFormatAction, marker: string,
  placeholder: string): MarkdownEditResult {
  const content = text.slice(range.start, range.end) || placeholder;
  const pair = range.start === range.end ? null : pairForSelection(text, range, action);
  if (pair !== null) {
    const kept = pair.marker.slice(action === MarkdownFormatAction.INLINE_CODE ? pair.marker.length : marker.length);
    const inner = text.slice(pair.contentStart, pair.contentEnd);
    return replaceSelection(text, pair, kept + inner + kept, kept.length, kept.length + inner.length);
  }
  let opening = marker;
  let closing = marker;
  if (action === MarkdownFormatAction.INLINE_CODE) {
    const fence = '`'.repeat(longestBacktickRun(content) + 1);
    // A space separates the fence from literal backticks at the edge of the selection.
    const padded = content.startsWith('`') || content.endsWith('`') ||
      (content.startsWith(' ') && content.endsWith(' ') && /[^ ]/.test(content));
    opening = padded ? fence + ' ' : fence;
    closing = padded ? ' ' + fence : fence;
  }
  return replaceSelection(text, range, opening + content + closing, opening.length, opening.length + content.length);
}

function formatLink(text: string, range: MarkdownRange): MarkdownEditResult {
  const selected = text.slice(range.start, range.end);
  const placeholder = '链接文字';
  if (isMarkdownHttpUrl(selected)) {
    const destination = findLinkDestinationEnd(selected + ')', 0) === selected.length ? selected : '<' + selected + '>';
    return replaceSelection(text, range, '[' + placeholder + '](' + destination + ')', 1, placeholder.length + 1);
  }
  const label = (selected || placeholder).replace(/[\\\[\]]/g, '\\$&');
  const url = 'https://';
  const start = label.length + 3;
  return replaceSelection(text, range, '[' + label + '](' + url + ')', start, start + url.length);
}

function formatColor(text: string, range: MarkdownRange, action: MarkdownFormatAction,
  color: NoteTextColor): MarkdownEditResult {
  const pair = range.start === range.end ? null : pairForSelection(text, range, action);
  if (pair === null && color === '') {
    return replaceSelection(text, range, text.slice(range.start, range.end), 0, range.end - range.start);
  }
  const target: MarkdownRange = pair ?? range;
  const inner = pair === null ? text.slice(range.start, range.end) || '彩色文字' :
    text.slice(pair.contentStart, pair.contentEnd);
  if (color === '' || pair?.noteColor === color) {
    return replaceSelection(text, target, inner, 0, inner.length);
  }
  const opening = '<span data-note-color="' + color + '">';
  return replaceSelection(text, target, opening + inner + COLOR_END, opening.length, opening.length + inner.length);
}

function lineStartAt(text: string, position: number): number {
  let index = position;
  while (index > 0) {
    const previous = text.charAt(index - 1);
    if (previous === '\n' || (previous === '\r' && text.charAt(index) !== '\n')) {
      break;
    }
    index--;
  }
  return index;
}

function lineEndAt(text: string, start: number): number {
  let index = start;
  while (index < text.length && text.charAt(index) !== '\n' && text.charAt(index) !== '\r') {
    index++;
  }
  return index;
}

function newlineFor(text: string, position: number): string {
  return text.slice(lineEndAt(text, position)).match(LINE_END)?.[0] ?? text.match(LINE_END)?.[0] ?? '\n';
}

function sameBlockPrefix(prefix: MarkdownLinePrefix | null, action: MarkdownFormatAction): boolean {
  if (prefix === null) {
    return false;
  }
  switch (action) {
    case MarkdownFormatAction.H1:
      return prefix.marker === '#';
    case MarkdownFormatAction.H2:
      return prefix.marker === '##';
    case MarkdownFormatAction.H3:
      return prefix.marker === '###';
    case MarkdownFormatAction.CHECKLIST:
      return prefix.type === MarkdownBlockType.TASK_ITEM;
    case MarkdownFormatAction.BULLET:
      return prefix.type === MarkdownBlockType.BULLET_ITEM;
    case MarkdownFormatAction.ORDERED:
      return prefix.type === MarkdownBlockType.ORDERED_ITEM;
    default:
      return prefix.type === MarkdownBlockType.BLOCKQUOTE;
  }
}

function blockPrefix(action: MarkdownFormatAction, index: number, checked: boolean): string {
  switch (action) {
    case MarkdownFormatAction.H1:
      return '# ';
    case MarkdownFormatAction.H2:
      return '## ';
    case MarkdownFormatAction.H3:
      return '### ';
    case MarkdownFormatAction.CHECKLIST:
      return checked ? '- [x] ' : '- [ ] ';
    case MarkdownFormatAction.BULLET:
      return '- ';
    case MarkdownFormatAction.ORDERED:
      return (index + 1).toString() + '. ';
    default:
      return '> ';
  }
}

function prefixOffset(position: number, start: number, end: number, length: number): number {
  if (position < start) {
    return 0;
  }
  return length - Math.min(position - start, end - start);
}

function formatBlockLines(text: string, range: MarkdownRange, action: MarkdownFormatAction): MarkdownEditResult {
  const first = lineStartAt(text, range.start);
  // The end of a nonempty selection is exclusive, including when it is at the next line's start.
  const last = lineEndAt(text, lineStartAt(text, Math.max(range.start, range.end - 1)));
  const covered = text.slice(first, last);
  const lines = covered.split(LINE_END);
  const separators = covered.match(LINE_ENDS) ?? [];
  const prefixes = lines.map<MarkdownLinePrefix | null>((line: string): MarkdownLinePrefix | null =>
    THEMATIC_BREAK.test(line) ? null : readLinePrefix(line));
  const remove = prefixes.every((prefix: MarkdownLinePrefix | null): boolean => sameBlockPrefix(prefix, action));
  const output: string[] = [];
  let offset = first;
  let selectionStart = range.start - first;
  let selectionEnd = range.end - first;
  for (let index = 0; index < lines.length; index++) {
    const line = lines[index];
    const prefix = prefixes[index];
    const indent = prefix?.indent ?? /^[ \t]*/.exec(line)?.[0] ?? '';
    const oldEnd = prefix?.end ?? indent.length;
    const nextPrefix = remove ? '' : blockPrefix(action, index, prefix?.checked ?? false);
    const separator = separators[index] ?? '';
    output.push(indent + nextPrefix + line.slice(oldEnd) + separator);
    selectionStart += prefixOffset(range.start, offset + indent.length, offset + oldEnd, nextPrefix.length);
    selectionEnd += prefixOffset(range.end, offset + indent.length, offset + oldEnd, nextPrefix.length);
    offset += line.length + separator.length;
  }
  const coveredRange: MarkdownRange = { start: first, end: last };
  return replaceSelection(text, coveredRange, output.join(''), selectionStart, selectionEnd);
}

function leadingBlockBreak(text: string, start: number, newline: string): string {
  return start > 0 && !LINE_END.test(text.charAt(start - 1)) ? newline : '';
}

function formatCodeBlock(text: string, range: MarkdownRange): MarkdownEditResult {
  const content = text.slice(range.start, range.end) || '代码';
  const newline = newlineFor(text, range.start);
  const fence = '`'.repeat(Math.max(3, longestBacktickRun(content) + 1));
  const before = leadingBlockBreak(text, range.start, newline) + fence + newline;
  const after = range.end < text.length && !LINE_END.test(text.charAt(range.end)) ? newline : '';
  return replaceSelection(text, range, before + content + newline + fence + after,
    before.length, before.length + content.length);
}

function insertThematicBreak(text: string, range: MarkdownRange): MarkdownEditResult {
  const newline = newlineFor(text, range.start);
  const existing = /^(?:\r\n?|\n)/.exec(text.slice(range.end))?.[0] ?? '';
  const replacement = leadingBlockBreak(text, range.start, newline) + '---' + (existing || newline);
  const target: MarkdownRange = { start: range.start, end: range.end + existing.length };
  return replaceSelection(text, target, replacement, replacement.length);
}

export function applyMarkdownFormat(text: string, selectionStart: number, selectionEnd: number,
  action: MarkdownFormatAction): MarkdownEditResult {
  const start = clampPosition(text, selectionStart);
  const end = clampPosition(text, selectionEnd);
  const range: MarkdownRange = { start: Math.min(start, end), end: Math.max(start, end) };
  switch (action) {
    case MarkdownFormatAction.BOLD:
      return formatInline(text, range, action, '**', '粗体文字');
    case MarkdownFormatAction.ITALIC:
      return formatInline(text, range, action, '*', '斜体文字');
    case MarkdownFormatAction.STRIKE:
      return formatInline(text, range, action, '~~', '删除线');
    case MarkdownFormatAction.INLINE_CODE:
      return formatInline(text, range, action, '`', '代码');
    case MarkdownFormatAction.LINK:
      return formatLink(text, range);
    case MarkdownFormatAction.COLOR_RED:
      return formatColor(text, range, action, 'red');
    case MarkdownFormatAction.COLOR_AMBER:
      return formatColor(text, range, action, 'amber');
    case MarkdownFormatAction.COLOR_GREEN:
      return formatColor(text, range, action, 'green');
    case MarkdownFormatAction.COLOR_BLUE:
      return formatColor(text, range, action, 'blue');
    case MarkdownFormatAction.COLOR_VIOLET:
      return formatColor(text, range, action, 'violet');
    case MarkdownFormatAction.COLOR_CLEAR:
      return formatColor(text, range, action, '');
    case MarkdownFormatAction.CODE_BLOCK:
      return formatCodeBlock(text, range);
    case MarkdownFormatAction.HR:
      return insertThematicBreak(text, range);
    default:
      return formatBlockLines(text, range, action);
  }
}

function isInFence(textBeforeLine: string): boolean {
  let opening = '';
  for (const line of textBeforeLine.split(LINE_END)) {
    const fence = FENCE_LINE.exec(line);
    if (fence === null) {
      continue;
    }
    if (opening === '') {
      opening = fence[1];
    } else if (isFenceClose(fence, opening)) {
      opening = '';
    }
  }
  return opening !== '';
}

function incrementOrderedMarker(marker: string): string {
  let index = marker.length - 2;
  while (marker.charAt(index) === '9') {
    index--;
  }
  const zeroes = '0'.repeat(marker.length - index - 2);
  const digits = index < 0 ? '1' + zeroes : marker.slice(0, index) + (Number(marker.charAt(index)) + 1) + zeroes;
  return digits + marker.charAt(marker.length - 1);
}

export function applySmartNewline(text: string, cursorPos: number): MarkdownEditResult | null {
  const position = clampPosition(text, cursorPos);
  const start = lineStartAt(text, position);
  const end = lineEndAt(text, start);
  const line = text.slice(start, end);
  const prefix = readLinePrefix(line);
  if (prefix === null || prefix.type === MarkdownBlockType.HEADING || THEMATIC_BREAK.test(line) ||
    isInFence(text.slice(0, start))) {
    return null;
  }
  if (line.slice(prefix.end).trim() === '') {
    if (position < start + line.slice(0, prefix.end).trimEnd().length) {
      return null;
    }
    const lineRange: MarkdownRange = { start: start, end: end };
    return replaceSelection(text, lineRange, prefix.indent, prefix.indent.length);
  }
  if (position < start + prefix.end) {
    return null;
  }
  let marker = prefix.marker;
  if (prefix.type === MarkdownBlockType.TASK_ITEM) {
    marker = '- [ ]';
  } else if (prefix.type === MarkdownBlockType.ORDERED_ITEM) {
    marker = incrementOrderedMarker(marker);
  }
  const cursor = Math.min(position, end);
  const range: MarkdownRange = { start: cursor, end: cursor };
  const insertion = newlineFor(text, cursor) + prefix.indent + marker + ' ';
  return replaceSelection(text, range, insertion, insertion.length);
}

const LOOSE_LIST_GAP: RegExp = /^([ \t]*(?:[-*+]|\d+[.)])[ \t][^\n]*)\n\n(?=[ \t]*(?:[-*+]|\d+[.)])[ \t])/gm;

export function markdownToCopyText(value: string | null | undefined): string {
  const cleaned = (value ?? '').replace(LINE_ENDS, '\n').replace(ZERO_WIDTH, '')
    .replace(/^[ \t]*<br[ \t]*\/?>[ \t]*$/gim, '')
    .replace(/^([ \t]*)[*+]([ \t]+)/gm, '$1-$2');
  return unescapeMarkdown(cleaned).replace(/[^\S\n]+$/gm, '').replace(/\n{3,}/g, '\n\n')
    .replace(LOOSE_LIST_GAP, '$1\n').trim();
}
