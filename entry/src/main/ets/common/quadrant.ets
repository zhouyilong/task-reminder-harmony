import { TaskStatus } from '../models/kinds';
import { SyncTaskRow } from '../models/syncModels';
import { taskAnchorTime } from './due';
import { normalizePriority, normalizeProject, normalizeTags, tagsFromDb } from './normalize';
import { compareBusinessDateTime } from './time';

export type QuadrantKey = 'do' | 'plan' | 'delegate' | 'later';

export interface QuadrantDef {
  key: QuadrantKey;
  title: string;
  hint: string;
  important: boolean;
  urgent: boolean;
}

export interface QuadrantPatch {
  priority: number;
  urgent: boolean;
}

export const QUADRANTS: ReadonlyArray<QuadrantDef> = [
  { key: 'do', title: '重要且紧急', hint: '立即做', important: true, urgent: true },
  { key: 'plan', title: '重要不紧急', hint: '计划做', important: true, urgent: false },
  { key: 'delegate', title: '紧急不重要', hint: '尽快处理', important: false, urgent: true },
  { key: 'later', title: '不重要不紧急', hint: '有空再做', important: false, urgent: false }
];

export const IMPORTANT_MIN_PRIORITY = 2;
export const PROMOTED_PRIORITY = 3;
export const DEMOTED_PRIORITY = 1;

export function quadrantOf(task: SyncTaskRow): QuadrantKey {
  if (normalizePriority(task.priority) >= IMPORTANT_MIN_PRIORITY) {
    return task.urgent ? 'do' : 'plan';
  }
  return task.urgent ? 'delegate' : 'later';
}

function isOpenTask(task: SyncTaskRow): boolean {
  return task.status !== TaskStatus.COMPLETED && !task.deletedAt && task.isNote !== true;
}

function compareInQuadrant(a: SyncTaskRow, b: SyncTaskRow): number {
  const anchor = compareBusinessDateTime(taskAnchorTime(a), taskAnchorTime(b));
  if (anchor !== 0) {
    return taskAnchorTime(a) === null ? 1 : taskAnchorTime(b) === null ? -1 : anchor;
  }
  return normalizePriority(b.priority) - normalizePriority(a.priority) ||
    compareBusinessDateTime(a.createdAt, b.createdAt);
}

export function groupTasksByQuadrant(tasks: ReadonlyArray<SyncTaskRow>): Map<QuadrantKey, SyncTaskRow[]> {
  const groups = new Map<QuadrantKey, SyncTaskRow[]>();
  for (const definition of QUADRANTS) {
    groups.set(definition.key, []);
  }
  for (const task of tasks) {
    if (isOpenTask(task)) {
      groups.get(quadrantOf(task))?.push(task);
    }
  }
  for (const group of groups.values()) {
    group.sort(compareInQuadrant);
  }
  return groups;
}

export function filterTasksForQuadrant(tasks: ReadonlyArray<SyncTaskRow>, keyword: string, tag: string,
  project: string): SyncTaskRow[] {
  const terms = keyword.toLowerCase().split(/\s+/).filter((term: string): boolean => term !== '');
  const tagFilter = normalizeTags([tag])[0]?.toLowerCase() ?? '';
  const projectFilter = normalizeProject(project).toLowerCase();
  return tasks.filter((task: SyncTaskRow): boolean => {
    if (!isOpenTask(task)) {
      return false;
    }
    const tags = tagsFromDb(task.tags).map<string>((entry: string): string => entry.toLowerCase());
    const taskProject = normalizeProject(task.project).toLowerCase();
    if ((tagFilter !== '' && !tags.includes(tagFilter)) || (projectFilter !== '' && taskProject !== projectFilter)) {
      return false;
    }
    const text = [task.description.toLowerCase(), task.stickyContent.toLowerCase(), taskProject].concat(tags);
    return terms.every((term: string): boolean => {
      if (/^[#＃]/.test(term)) {
        const prefix = term.replace(/^[#＃]+/, '');
        return prefix === '' || tags.some((item: string): boolean => item.startsWith(prefix));
      }
      if (/^[@＠]/.test(term)) {
        return taskProject.startsWith(term.replace(/^[@＠]+/, ''));
      }
      return text.some((field: string): boolean => field.includes(term));
    });
  });
}

export function quadrantChange(task: SyncTaskRow, target: QuadrantKey): QuadrantPatch | null {
  if (quadrantOf(task) === target) {
    return null;
  }
  const desired = quadrantDefaults(target);
  const current = normalizePriority(task.priority);
  const wasImportant = current >= IMPORTANT_MIN_PRIORITY;
  const important = desired.priority >= IMPORTANT_MIN_PRIORITY;
  return { priority: important === wasImportant ? current : important ? PROMOTED_PRIORITY : DEMOTED_PRIORITY,
    urgent: desired.urgent };
}

export function quadrantDefaults(target: QuadrantKey): QuadrantPatch {
  return {
    priority: target === 'do' || target === 'plan' ? PROMOTED_PRIORITY : 0,
    urgent: target === 'do' || target === 'delegate'
  };
}
