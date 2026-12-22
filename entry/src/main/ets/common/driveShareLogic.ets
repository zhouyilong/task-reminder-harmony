import {
  DRIVE_KIND_FILE, DRIVE_KIND_FOLDER, DRIVE_SHARE_CODE_LEN, DRIVE_SHARE_DEFAULT_EXPIRES_DAYS,
  DRIVE_SHARE_PASSWORD_MAX, DRIVE_SHARE_PASSWORD_MIN
} from './constants';
import { ChatAttachment } from '../models/chatModels';
import { DriveShare, ParsedShareLink, SharedNode } from '../models/driveModels';

export interface DriveShareExpiryOption {
  days: number | null;
  label: string;
}

// 系统随机提取码字符集：去掉容易混淆的 0 o 1 l i。
export const DRIVE_SHARE_PASSWORD_ALPHABET = 'abcdefghjkmnpqrstuvwxyz23456789';

export const DRIVE_SHARE_EXPIRY_OPTIONS: DriveShareExpiryOption[] = [
  { days: 1, label: '1 天' },
  { days: DRIVE_SHARE_DEFAULT_EXPIRES_DAYS, label: '7 天' },
  { days: 30, label: '30 天' },
  { days: null, label: '永久' }
];

const MS_PER_HOUR = 3600000;
const MS_PER_DAY = 86400000;

export function randomDriveSharePassword(random: () => number = (): number => Math.random()): string {
  let out = '';
  for (let i = 0; i < 4; i++) {
    const raw = random();
    const clamped = raw >= 0 && raw < 1 ? raw : 0;
    const idx = Math.floor(clamped * DRIVE_SHARE_PASSWORD_ALPHABET.length);
    out += DRIVE_SHARE_PASSWORD_ALPHABET.charAt(idx);
  }
  return out;
}

export function normalizeDriveSharePassword(raw: string): string {
  return raw.trim().toLowerCase();
}

export function validateDriveSharePassword(raw: string): string {
  const normalized = normalizeDriveSharePassword(raw);
  if (normalized.length < DRIVE_SHARE_PASSWORD_MIN || normalized.length > DRIVE_SHARE_PASSWORD_MAX ||
    !/^[a-z0-9]+$/.test(normalized)) {
    return `提取码须为 ${DRIVE_SHARE_PASSWORD_MIN}–${DRIVE_SHARE_PASSWORD_MAX} 位字母或数字`;
  }
  return '';
}

export function isValidDriveShareCode(code: string): boolean {
  return code.length === DRIVE_SHARE_CODE_LEN && /^[A-Za-z0-9]+$/.test(code);
}

export function buildDriveShareLink(share: DriveShare, serverUrl: string, withPassword: boolean = false): string {
  const base = (share.url && share.url.trim().length > 0)
    ? share.url.trim()
    : `${serverUrl.replace(/\/+$/, '')}/s/${share.code}`;
  if (withPassword && share.password && share.password.length > 0) {
    return `${base}?pwd=${share.password}`;
  }
  return base;
}

export function buildDriveShareText(share: DriveShare, serverUrl: string, withPassword: boolean = false): string {
  const lines: string[] = [
    `「${share.title}」来自任务提醒微盘的分享`,
    `链接：${buildDriveShareLink(share, serverUrl, withPassword)}`
  ];
  if (share.password && share.password.length > 0) {
    lines.push(`提取码：${share.password}`);
  }
  return lines.join('\n');
}

export function parseDriveShareText(text: string): ParsedShareLink | null {
  const link = /\/s\/([A-Za-z0-9]{10})(?![A-Za-z0-9])(?:\?[^\s]*?\bpwd=([A-Za-z0-9]{4,8}))?/.exec(text);
  const bare = link ? null : /^\s*([A-Za-z0-9]{10})\s*$/.exec(text);
  const code = link ? link[1] : (bare ? bare[1] : '');
  if (!code) {
    return null;
  }
  const labelled = /提取码\s*[:：]?\s*([A-Za-z0-9]{4,8})(?![A-Za-z0-9])/.exec(text);
  const pwd = link && link[2] ? link[2] : (labelled && labelled[1] ? labelled[1] : '');
  return {
    code: code,
    password: normalizeDriveSharePassword(pwd)
  };
}

export function parseDriveShareUrl(url: string): ParsedShareLink | null {
  const trimmed = url.trim();
  if (!/^https?:\/\/[^/\s]+/i.test(trimmed)) {
    return null;
  }
  const withoutHash = trimmed.split('#')[0];
  const queryIdx = withoutHash.indexOf('?');
  const pathPart = queryIdx >= 0 ? withoutHash.slice(0, queryIdx) : withoutHash;
  const queryPart = queryIdx >= 0 ? withoutHash.slice(queryIdx + 1) : '';
  const match = /\/s\/([A-Za-z0-9]{10})\/?$/.exec(pathPart);
  if (!match) {
    return null;
  }
  let pwd = '';
  if (queryPart.length > 0) {
    for (const pair of queryPart.split('&')) {
      const eq = pair.indexOf('=');
      if (eq > 0 && pair.slice(0, eq) === 'pwd') {
        const val = decodeURIComponent(pair.slice(eq + 1));
        if (/^[A-Za-z0-9]{4,8}$/.test(val)) {
          pwd = val.toLowerCase();
        }
        break;
      }
    }
  }
  return { code: match[1], password: pwd };
}

export function formatDriveShareExpiry(expiresAt: string | null | undefined, nowMs: number = Date.now()): string {
  if (!expiresAt) {
    return '永久有效';
  }
  const ts = new Date(expiresAt).getTime();
  if (Number.isNaN(ts)) {
    return '永久有效';
  }
  const left = ts - nowMs;
  if (left <= 0) {
    return '已过期';
  }
  if (left > MS_PER_DAY) {
    return `${Math.ceil(left / MS_PER_DAY)} 天后过期`;
  }
  return `${Math.ceil(left / MS_PER_HOUR)} 小时后过期`;
}

export function driveShareStatusLabel(status: string): string {
  if (status === 'active') {
    return '有效';
  }
  if (status === 'expired') {
    return '已过期';
  }
  if (status === 'invalid') {
    return '已失效';
  }
  return status;
}

export function driveShareInvalidReason(share: DriveShare): string {
  if (share.status !== 'invalid') {
    return '';
  }
  return share.liveCount === 0 ? '分享的文件已被删除' : '你已不能访问这个微盘';
}

export function sharedNodeToAttachment(node: SharedNode): ChatAttachment {
  return {
    id: node.id,
    name: node.name,
    size: node.size,
    mime: node.mime,
    sha256: node.sha256,
    thumbnailSha256: node.thumbnailSha256 ?? null,
    available: node.sha256.length > 0
  };
}

export function isSharedImageNode(node: SharedNode): boolean {
  return node.kind === DRIVE_KIND_FILE && node.sha256.length > 0 && node.mime.startsWith('image/');
}

export function sharedChildrenOf(nodes: SharedNode[], parentId: string | null): SharedNode[] {
  const list = nodes.filter((node: SharedNode): boolean => (node.parentId ?? null) === parentId);
  return list.sort((a: SharedNode, b: SharedNode): number => {
    if (a.kind !== b.kind) {
      return a.kind === DRIVE_KIND_FOLDER ? -1 : 1;
    }
    return a.name.localeCompare(b.name, 'zh-Hans-CN', { numeric: true });
  });
}

export function sharedFolderPath(nodes: SharedNode[], folderId: string | null): SharedNode[] {
  if (!folderId) {
    return [];
  }
  const byId = new Map<string, SharedNode>();
  for (const node of nodes) {
    byId.set(node.id, node);
  }
  const path: SharedNode[] = [];
  const visited = new Set<string>();
  let current: string | null | undefined = folderId;
  while (current && !visited.has(current)) {
    visited.add(current);
    const hit = byId.get(current);
    if (!hit || hit.kind !== DRIVE_KIND_FOLDER) {
      break;
    }
    path.unshift(hit);
    current = hit.parentId ?? null;
  }
  return path;
}

export function sharedFolderChildCounts(nodes: SharedNode[]): Map<string, number> {
  const counts = new Map<string, number>();
  for (const node of nodes) {
    if (node.parentId) {
      counts.set(node.parentId, (counts.get(node.parentId) ?? 0) + 1);
    }
  }
  return counts;
}
