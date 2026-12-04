import { normalizeProject, normalizeTags } from './normalize';
import { addDays, addMinutes, formatDateTime, now } from './time';

export interface ParsedQuickTask {
  title: string;
  tags: string[];
  project: string;
  priority: number;
  urgent: boolean;
  reminderTime: string | null;
}

function removeMatch(value: string, match: RegExpExecArray): string {
  return value.slice(0, match.index) + ' ' + value.slice(match.index + match[0].length);
}

function priorityValue(value: string): number {
  switch (value) {
    case '高':
    case '3': return 3;
    case '中':
    case '2': return 2;
    default: return 1;
  }
}

export function parseQuickTaskInput(raw: string, ref: Date = now()): ParsedQuickTask {
  const tags: string[] = [];
  const tagPattern: RegExp = /(^|[\s,，、])([#＃]+[^\s#＃@＠!！,，、]+)/;
  let title = raw;
  let tagMatch = tagPattern.exec(title);
  while (tagMatch !== null) {
    tags.push(tagMatch[2]);
    title = removeMatch(title, tagMatch);
    tagMatch = tagPattern.exec(title);
  }

  const projectMatch = /(^|[\s,，、])([@＠]+[^\s@＠#＃!！,，、]+)/.exec(title);
  let project = '';
  if (projectMatch !== null) {
    project = normalizeProject(projectMatch[2]);
    title = removeMatch(title, projectMatch);
  }

  const priorityMatch = /(^|[\s,，、])[!！]([高中低123])(?=$|[\s,，、])/.exec(title);
  let priority = 0;
  if (priorityMatch !== null) {
    priority = priorityValue(priorityMatch[2]);
    title = removeMatch(title, priorityMatch);
  }

  const urgentMatch = /(^|[\s,，、])[!！]?加急(?=$|[\s:：,，、])/.exec(title);
  if (urgentMatch !== null) {
    title = removeMatch(title, urgentMatch);
  }

  let target: Date | null = null;
  const relative = /(\d+)\s*(分钟|小时)\s*后/.exec(title);
  if (relative !== null) {
    const minutes = Number(relative[1]) * (relative[2] === '小时' ? 60 : 1);
    const candidate = addMinutes(ref, minutes);
    if (Number.isFinite(candidate.getTime()) && candidate.getFullYear() <= 9999) {
      candidate.setSeconds(0, 0);
      target = candidate;
      title = removeMatch(title, relative);
    }
  }

  if (target === null) {
    const day = /(今天|明天|后天)/.exec(title);
    const clock = /(^|[^\d:：])(\d{1,2})[:：]([0-5]\d)(?![\d:：])/.exec(title);
    const hour = clock === null ? 9 : Number(clock[2]);
    if (day !== null || (clock !== null && hour < 24)) {
      const offset = day === null || day[0] === '今天' ? 0 : day[0] === '明天' ? 1 : 2;
      target = addDays(ref, offset);
      const validClock = clock !== null && hour < 24;
      target.setHours(validClock ? hour : 9, validClock ? Number(clock[3]) : 0, 0, 0);
      if (validClock) {
        const start = clock.index + clock[1].length;
        title = title.slice(0, start) + ' ' + title.slice(clock.index + clock[0].length);
      }
      if (day !== null) {
        title = title.replace(day[0], ' ');
      } else if (target.getTime() <= ref.getTime()) {
        target = addDays(target, 1);
      }
    }
  }

  const cleaned = title.replace(/\s+/g, ' ')
    .replace(/^[\s,，、。:：;；—-]+|[\s,，、。:：;；—-]+$/g, '')
    .replace(/^(?:提醒我|提醒|记得)\s*/, '').trim();
  return {
    title: cleaned,
    tags: normalizeTags(tags),
    project: project,
    priority: priority,
    urgent: urgentMatch !== null,
    reminderTime: target === null ? null : formatDateTime(target)
  };
}
