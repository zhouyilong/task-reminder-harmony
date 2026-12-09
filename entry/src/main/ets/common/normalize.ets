import {
  DEFAULT_STICKY_COLOR, MAX_GROUP_NAME_CHARS, MAX_MESSAGE_CHARS, MAX_PROJECT_CHARS, MAX_TAG_CHARS,
  MAX_TAGS_PER_TASK, PRIORITY_MAX, STICKY_COLORS
} from './constants';

export interface MessageSegment {
  text: string;
  isLink: boolean;
  url: string;
}

export interface ChecklistProgress {
  completed: number;
  total: number;
}

const CONTROL_CHARS: RegExp = /[\x00-\x1f\x7f-\x9f]/g;
const TAG_SEPARATORS: RegExp = /[,，]/g;
const HTTP_AUTHORITY: RegExp = /^https?:\/\/(\[[0-9a-f:.]+\]|[^\s:/?#@\[\]\\]+)(?::([0-9]{1,5}))?(?=[/?#]|$)/i;
const CHECKLIST_ITEM: RegExp = /^([ \t]*(?:[-*+]|\d+[.)])[ \t]+\[)([ xX])\](?=\s|$)/;
const FENCE_LINE: RegExp = /^ {0,3}(`{3,}|~{3,})(.*)$/;

function truncateChars(value: string, max: number): string {
  let index = 0;
  let count = 0;
  while (index < value.length && count < max) {
    const codePoint = value.codePointAt(index) ?? 0;
    index += codePoint > 0xffff ? 2 : 1;
    count++;
  }
  return value.slice(0, index);
}

export function normalizeTags(tags: ReadonlyArray<string>): string[] {
  const result: string[] = [];
  const keys = new Set<string>();
  for (const tag of tags) {
    const stripped = tag.trim().replace(/^[#＃]+/, '').replace(TAG_SEPARATORS, '').replace(CONTROL_CHARS, '');
    const cleaned = truncateChars(stripped, MAX_TAG_CHARS).trim();
    const key = cleaned.toLowerCase();
    if (cleaned.length > 0 && !keys.has(key)) {
      result.push(cleaned);
      keys.add(key);
      if (result.length === MAX_TAGS_PER_TASK) {
        break;
      }
    }
  }
  return result;
}

export function tagsToDb(tags: ReadonlyArray<string>): string {
  return normalizeTags(tags).join(',');
}

export function tagsFromDb(value: string | null | undefined): string[] {
  return normalizeTags((value ?? '').split(','));
}

export function normalizeProject(value: string): string {
  const stripped = value.trim().replace(/^[@＠]+/, '').replace(CONTROL_CHARS, '');
  return truncateChars(stripped, MAX_PROJECT_CHARS).trim();
}

export function normalizePriority(value: number): number {
  return Number.isNaN(value) ? 0 : Math.min(PRIORITY_MAX, Math.max(0, Math.trunc(value)));
}

// 编辑时规范化已知颜色，来自同步的新颜色原样保留。
export function normalizeStickyColor(value: string): string {
  const cleaned = value.trim().toLowerCase();
  return cleaned === '' || STICKY_COLORS.includes(cleaned) ? cleaned : value;
}

export function resolveDisplayStickyColor(value: string | null | undefined): string {
  const color = normalizeStickyColor(value ?? '');
  return STICKY_COLORS.includes(color) ? color : DEFAULT_STICKY_COLOR;
}

function hasHttpAuthority(value: string): boolean {
  const match = HTTP_AUTHORITY.exec(value);
  return match !== null && (match[2] === undefined || Number(match[2]) <= 65535);
}

export function normalizeServerUrl(value: string): string | null {
  const cleaned = value.trim().replace(/^https?/i, (scheme: string): string => scheme.toLowerCase());
  if (/[\s\\?#\x00-\x1f\x7f-\x9f]/.test(cleaned) || !hasHttpAuthority(cleaned)) {
    return null;
  }
  return cleaned.replace(/\/+$/, '');
}

export function isInsecureHttpUrl(value: string): boolean {
  const cleaned = value.trim();
  return /^http:\/\//i.test(cleaned) && hasHttpAuthority(cleaned);
}

export function normalizeMessageContent(value: string): string | null {
  const cleaned = value.replace(/\r\n?/g, '\n').replace(/[^\S\n]+$/gm, '')
    .replace(/^\n+|\n+$/g, '');
  if (cleaned.length === 0 || truncateChars(cleaned, MAX_MESSAGE_CHARS) !== cleaned) {
    return null;
  }
  return cleaned;
}

export function normalizeGroupName(value: string): string | null {
  const cleaned = value.trim();
  return cleaned.length > 0 && truncateChars(cleaned, MAX_GROUP_NAME_CHARS) === cleaned ? cleaned : null;
}

export function normalizeChatSearch(value: string): string | null {
  const terms = Array.from(new Set<string>(value.trim().split(/\s+/)));
  const query = terms.join(' ');
  // The v3.2.4 server limits the entire normalized query to 100 Unicode characters.
  return query.length > 0 && terms.length <= 5 && truncateChars(query, 100) === query ? query : null;
}

function addText(segments: MessageSegment[], text: string): void {
  if (text.length === 0) {
    return;
  }
  const last = segments[segments.length - 1];
  if (last !== undefined && !last.isLink) {
    last.text += text;
  } else {
    const segment: MessageSegment = { text: text, isLink: false, url: '' };
    segments.push(segment);
  }
}

function trimLink(text: string): string {
  let url = text;
  while (url.length > 0) {
    const last = url.charAt(url.length - 1);
    const pair = ')]}'.indexOf(last);
    if ('.,;:!?'.includes(last) || (pair >= 0 && url.split(last).length > url.split('([{'.charAt(pair)).length)) {
      url = url.slice(0, -1);
    } else {
      break;
    }
  }
  return url;
}

export function parseMessageSegments(content: string): MessageSegment[] {
  const segments: MessageSegment[] = [];
  const pattern: RegExp = /```[\s\S]*?```|`[^`\n]+`|https?:\/\/[^\s<>"'`，。！？；：、（）【】《》「」\\]+/gi;
  let cursor = 0;
  let match = pattern.exec(content);
  while (match !== null) {
    addText(segments, content.slice(cursor, match.index));
    const candidate = match[0];
    const previous = match.index > 0 ? content.charAt(match.index - 1) : '';
    const url = candidate.startsWith('`') || /[a-z0-9+.:/@-]/i.test(previous) ? '' : trimLink(candidate);
    if (url.length > 0 && hasHttpAuthority(url)) {
      const segment: MessageSegment = { text: url, isLink: true, url: url };
      segments.push(segment);
      addText(segments, candidate.slice(url.length));
    } else {
      addText(segments, candidate);
    }
    cursor = match.index + candidate.length;
    match = pattern.exec(content);
  }
  addText(segments, content.slice(cursor));
  return segments;
}

function checklistMarks(lines: string[]): number[] {
  const marks: number[] = [];
  let fence = '';
  for (const line of lines) {
    const fenceMatch = FENCE_LINE.exec(line);
    if (fenceMatch !== null) {
      const marker = fenceMatch[1];
      if (fence === '') {
        fence = marker;
      } else if (marker.startsWith(fence) && fenceMatch[2].trim() === '') {
        fence = '';
      }
      marks.push(-1);
      continue;
    }
    const item = fence === '' ? CHECKLIST_ITEM.exec(line) : null;
    marks.push(item === null ? -1 : item[1].length);
  }
  return marks;
}

export function extractChecklistProgress(value: string | null | undefined): ChecklistProgress | null {
  const lines = (value ?? '').split(/\r\n?|\n/);
  const marks = checklistMarks(lines);
  let total = 0;
  let completed = 0;
  for (let index = 0; index < marks.length; index++) {
    if (marks[index] >= 0) {
      total++;
      if (lines[index].charAt(marks[index]) !== ' ') {
        completed++;
      }
    }
  }
  return total === 0 ? null : { completed: completed, total: total };
}

// index 是从零开始的清单项序号。保留原文换行、缩进与其他 Markdown。
export function toggleChecklistItemAt(value: string, index: number): string {
  if (!Number.isInteger(index) || index < 0) {
    return value;
  }
  const lines = value.split(/\r\n?|\n/);
  const separators = value.match(/\r\n?|\n/g) ?? [];
  const marks = checklistMarks(lines);
  let item = 0;
  let offset = 0;
  for (let line = 0; line < marks.length; line++) {
    const mark = marks[line];
    if (mark >= 0) {
      if (item === index) {
        const state = lines[line].charAt(mark) === ' ' ? 'x' : ' ';
        return value.slice(0, offset + mark) + state + value.slice(offset + mark + 1);
      }
      item++;
    }
    offset += lines[line].length + (separators[line]?.length ?? 0);
  }
  return value;
}

export function markdownToPlainText(value: string | null | undefined): string {
  return (value ?? '').replace(/^[\u200B\uFEFF]+/gm, '')
    .replace(/^ {0,3}(?:`{3,}|~{3,}).*$/gm, '')
    .replace(/!?\[([^\]]*)\]\([^)]+\)/g, '$1')
    .replace(/`([^`]+)`/g, '$1')
    .replace(/^ {0,3}#{1,6}[ \t]+/gm, '')
    .replace(/^[ \t]*(?:>+[ \t]*|(?:[-*+]|\d+[.)])[ \t]+(?:\[[ xX]\][ \t]*)?)/gm, '')
    .replace(/<[^>]+>/g, '')
    .replace(/\*\*|__|\*|_|~~/g, '')
    .replace(/\s+/g, ' ')
    .trim();
}
