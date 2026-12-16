import { DriveNode, DriveSortKey, DriveSpace } from '../models/driveModels';
import { formatFileSize, isImageFileName, normalizeFileName, splitCodePoints } from './chatFiles';
import { DRIVE_KIND_FILE, DRIVE_KIND_FOLDER, DRIVE_MAX_BATCH, DRIVE_MAX_NAME_CHARS } from './constants';

// 数字段按有效长度和字面值比较，避免长编号转为浮点数后丢失精度。
function compareNames(left: string, right: string): number {
  const a = left.toLowerCase().split(/(\d+)/);
  const b = right.toLowerCase().split(/(\d+)/);
  for (let i = 0; i < Math.min(a.length, b.length); i++) {
    if (a[i] === b[i]) {
      continue;
    }
    if (i % 2 === 1) {
      const x = a[i].replace(/^0+/, '');
      const y = b[i].replace(/^0+/, '');
      if (x !== y) {
        return x.length - y.length || (x < y ? -1 : 1);
      }
    } else {
      const order = a[i].localeCompare(b[i], 'zh-CN');
      if (order !== 0) {
        return order;
      }
    }
  }
  return a.length - b.length;
}

export function sortDriveNodes(nodes: DriveNode[], key: DriveSortKey): DriveNode[] {
  return nodes.slice().sort((a: DriveNode, b: DriveNode): number => {
    if (a.kind !== b.kind) {
      return a.kind === DRIVE_KIND_FOLDER ? -1 : 1;
    }
    if (key === 'time' && a.updatedAt !== b.updatedAt) {
      return b.updatedAt.localeCompare(a.updatedAt);
    }
    if (key === 'size' && a.kind === DRIVE_KIND_FILE && a.size !== b.size) {
      return b.size - a.size;
    }
    return compareNames(a.name, b.name);
  });
}

export function driveChildrenOf(nodes: DriveNode[], parentId: string | null): DriveNode[] {
  return nodes.filter((node: DriveNode): boolean => (node.parentId ?? null) === parentId);
}

export function driveFolderPath(nodes: DriveNode[], folderId: string | null): DriveNode[] {
  const byId = new Map<string, DriveNode>();
  for (const node of nodes) {
    byId.set(node.id, node);
  }
  const path: DriveNode[] = [];
  const seen = new Set<string>();
  let current = folderId ? byId.get(folderId) : undefined;
  while (current && !seen.has(current.id)) {
    seen.add(current.id);
    path.push(current);
    current = current.parentId ? byId.get(current.parentId) : undefined;
  }
  return path.reverse();
}

export function driveWithDescendants(nodes: DriveNode[], ids: string[]): Set<string> {
  const children = new Map<string, string[]>();
  for (const node of nodes) {
    if (node.parentId) {
      const list = children.get(node.parentId) ?? [];
      list.push(node.id);
      children.set(node.parentId, list);
    }
  }
  const found = new Set<string>(ids);
  const queue = ids.slice();
  for (let i = 0; i < queue.length; i++) {
    for (const id of children.get(queue[i]) ?? []) {
      if (!found.has(id)) {
        found.add(id);
        queue.push(id);
      }
    }
  }
  return found;
}

export function searchDriveNodes(nodes: DriveNode[], keyword: string): DriveNode[] {
  if (!keyword.trim()) {
    return [];
  }
  const words = keyword.trim().toLowerCase().split(/\s+/);
  return nodes.filter((node: DriveNode): boolean => {
    const name = node.name.toLowerCase();
    return words.every((word: string): boolean => name.includes(word));
  });
}

export function driveFolderFileCounts(nodes: DriveNode[]): Map<string, number> {
  const parents = new Map<string, string | null>();
  const counts = new Map<string, number>();
  for (const node of nodes) {
    parents.set(node.id, node.parentId ?? null);
  }
  for (const node of nodes) {
    if (node.kind !== DRIVE_KIND_FILE) {
      continue;
    }
    const seen = new Set<string>();
    let parent = node.parentId ?? null;
    while (parent && !seen.has(parent)) {
      seen.add(parent);
      counts.set(parent, (counts.get(parent) ?? 0) + 1);
      parent = parents.get(parent) ?? null;
    }
  }
  return counts;
}

export function isDriveImageNode(node: DriveNode): boolean {
  return node.kind === DRIVE_KIND_FILE && node.file?.available === true && node.file.mime.startsWith('image/');
}

export function resolveDriveSendKind(node: DriveNode, imageMaxBytes: number): 'image' | 'file' {
  return isDriveImageNode(node) && node.size <= imageMaxBytes ? 'image' : 'file';
}

function extension(name: string): string {
  const dot = name.lastIndexOf('.');
  return dot > 0 ? name.slice(dot + 1).toLowerCase() : '';
}

export function driveFileTone(name: string): string {
  if (isImageFileName(name)) {
    return 'cyan';
  }
  const ext = extension(name);
  if (ext === 'pdf') {
    return 'rose';
  }
  if (['doc', 'docx', 'rtf', 'odt', 'pages'].includes(ext)) {
    return 'blue';
  }
  if (['xls', 'xlsx', 'csv', 'ods', 'numbers'].includes(ext)) {
    return 'green';
  }
  if (['ppt', 'pptx', 'odp', 'key'].includes(ext)) {
    return 'orange';
  }
  if (['zip', 'rar', '7z', 'tar', 'gz'].includes(ext)) {
    return 'amber';
  }
  return ['mp4', 'mov', 'avi', 'mkv', 'mp3', 'wav', 'm4a', 'flac'].includes(ext) ? 'violet' : 'slate';
}

export function driveFileBadge(name: string): string {
  return (extension(name) || '文件').slice(0, 4).toUpperCase();
}

export function formatDriveSize(bytes: number): string {
  const gb = 1024 * 1024 * 1024;
  return Number.isFinite(bytes) && bytes >= gb ?
    (bytes / gb).toFixed(bytes % gb === 0 ? 0 : 1) + ' GB' : formatFileSize(bytes);
}

export function driveUsageText(space: DriveSpace): string {
  const used = '已用 ' + formatDriveSize(space.usedBytes);
  return space.quotaBytes > 0 ? used + ' / ' + formatDriveSize(space.quotaBytes) : used;
}

export function driveUsageRatio(space: DriveSpace): number {
  return space.quotaBytes > 0 ? Math.min(1, Math.max(0, space.usedBytes / space.quotaBytes)) : 0;
}

export function validateDriveNodeName(raw: string): string {
  const name = raw.trim();
  if (!name || /^\.+$/.test(name)) {
    return '请输入名称';
  }
  if (splitCodePoints(name).length > DRIVE_MAX_NAME_CHARS) {
    return '名称不能超过 ' + DRIVE_MAX_NAME_CHARS + ' 个字';
  }
  return /[/\\:*?"<>|\u0000-\u001f\u007f-\u009f]/.test(name) ? '名称不能包含 / \\ : * ? " < > |' : '';
}

export function normalizeDriveNodeFileName(raw: string): string {
  const name = normalizeFileName(raw);
  const chars = splitCodePoints(name);
  if (chars.length <= DRIVE_MAX_NAME_CHARS) {
    return name;
  }
  const dot = chars.lastIndexOf('.');
  const suffix = dot > 0 && chars.length - dot <= 17 ? chars.slice(dot) : [];
  return chars.slice(0, DRIVE_MAX_NAME_CHARS - suffix.length).join('') + suffix.join('');
}

export function splitDriveBatches<T>(items: T[], batchSize: number = DRIVE_MAX_BATCH): T[][] {
  const size = Number.isSafeInteger(batchSize) && batchSize > 0 ? Math.min(batchSize, DRIVE_MAX_BATCH) : DRIVE_MAX_BATCH;
  const batches: T[][] = [];
  for (let i = 0; i < items.length; i += size) {
    batches.push(items.slice(i, i + size));
  }
  return batches;
}
