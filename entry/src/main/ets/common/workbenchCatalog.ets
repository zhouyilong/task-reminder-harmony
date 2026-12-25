import {
  WORKBENCH_APP_KIND_BUILTIN, WORKBENCH_DEFAULT_MAX_TABS, WORKBENCH_MAX_FAVORITES, WORKBENCH_MAX_RECENT,
  WORKBENCH_MAX_TABS_LIMIT, WORKBENCH_MIN_TABS
} from './constants';
import { WorkbenchAppInfo, WorkbenchCatalog, WorkbenchCategory, WorkbenchCategoryTab } from '../models/workbenchModels';

export const WORKBENCH_ALL_CATEGORY = 'all';
export const WORKBENCH_OTHER_CATEGORY = 'other';

export const BUILTIN_WORKBENCH_CATEGORIES: WorkbenchCategory[] = [
  { key: 'time', name: '时间日期', sortOrder: 10 },
  { key: 'dev', name: '开发工具', sortOrder: 20 },
  { key: 'efficiency', name: '效率', sortOrder: 30 },
  { key: 'life', name: '生活', sortOrder: 40 },
];

export const BUILTIN_WORKBENCH_APPS: WorkbenchAppInfo[] = [
  {
    key: 'family',
    kind: WORKBENCH_APP_KIND_BUILTIN,
    name: '家庭日历',
    description: '全家共用的日程与待办，到点提醒相关的人',
    keywords: ['家庭', '日历', '日程', '共同待办', '家人', '孩子', 'jtrl'],
    category: 'life',
    icon: 'users',
    color: 'rose',
    sortOrder: 3,
    featured: true,
    minClientVersion: '3.2.27'
  },
  {
    key: 'drive',
    kind: WORKBENCH_APP_KIND_BUILTIN,
    name: '微盘',
    description: '存放文件，与聊天会话共享',
    keywords: ['微盘', '网盘', '文件', '共享', '聊天文件', 'wp'],
    category: 'efficiency',
    icon: 'folder',
    color: 'blue',
    sortOrder: 4,
    featured: true,
    minClientVersion: '3.2.18'
  },
  {
    key: 'inventory',
    kind: WORKBENCH_APP_KIND_BUILTIN,
    name: '物品管理',
    description: '东西放在哪、采购与库存，家人一起管理',
    keywords: ['物品', '收纳', '采购', '购物', '补货', '找东西', '家庭', '到期', 'wpgl', 'wpsn'],
    category: 'life',
    icon: 'box',
    color: 'amber',
    sortOrder: 5,
    featured: true,
    minClientVersion: '3.2.9'
  },
  {
    key: 'reading',
    kind: WORKBENCH_APP_KIND_BUILTIN,
    name: '阅读成长',
    description: '读书计划与每日打卡，可为孩子代管',
    keywords: ['阅读', '读书', '计划', '打卡', '孩子', '书架', 'ydcz'],
    category: 'life',
    icon: 'book',
    color: 'green',
    sortOrder: 6,
    featured: true,
    minClientVersion: '3.2.14'
  },
  {
    key: 'workday-calc',
    kind: WORKBENCH_APP_KIND_BUILTIN,
    name: '工作日计算',
    description: '两个日期间的工作日数，加减 N 个工作日',
    keywords: ['工作日', '节假日', '日期', 'gzr'],
    category: 'time',
    icon: 'calendar-check',
    color: 'blue',
    sortOrder: 10,
    featured: true,
    minClientVersion: '3.2.8'
  },
  {
    key: 'timestamp',
    kind: WORKBENCH_APP_KIND_BUILTIN,
    name: '时间戳转换',
    description: '秒 / 毫秒时间戳与本地时间互转',
    keywords: ['timestamp', 'unix', '时间', 'sjc'],
    category: 'dev',
    icon: 'clock',
    color: 'cyan',
    sortOrder: 20,
    featured: true,
    minClientVersion: '3.2.8'
  },
  {
    key: 'json-format',
    kind: WORKBENCH_APP_KIND_BUILTIN,
    name: 'JSON 格式化',
    description: '格式化、压缩、校验并定位错误行列',
    keywords: ['json', '格式化', '校验', 'gsh'],
    category: 'dev',
    icon: 'braces',
    color: 'violet',
    sortOrder: 30,
    featured: true,
    minClientVersion: '3.2.8'
  },
  {
    key: 'qr-generate',
    kind: WORKBENCH_APP_KIND_BUILTIN,
    name: '二维码生成',
    description: '文本或链接生成二维码，一键复制为图片',
    keywords: ['二维码', 'qrcode', 'ewm'],
    category: 'efficiency',
    icon: 'qr',
    color: 'green',
    sortOrder: 40,
    featured: true,
    minClientVersion: '3.2.8'
  },
  {
    key: 'random-pick',
    kind: WORKBENCH_APP_KIND_BUILTIN,
    name: '随机抽签',
    description: '从名单抽取若干人，或随机分组',
    keywords: ['抽签', '抽奖', '分组', '随机', 'cq'],
    category: 'life',
    icon: 'shuffle',
    color: 'rose',
    sortOrder: 50,
    featured: false,
    minClientVersion: '3.2.8'
  },
  {
    key: 'password-gen',
    kind: WORKBENCH_APP_KIND_BUILTIN,
    name: '密码生成',
    description: '按长度和字符集生成强密码，不保存',
    keywords: ['密码', 'password', '随机', 'mm'],
    category: 'dev',
    icon: 'key',
    color: 'orange',
    sortOrder: 60,
    featured: false,
    minClientVersion: '3.2.8'
  },
];

export const REGISTERED_WORKBENCH_APP_KEYS: string[] =
  BUILTIN_WORKBENCH_APPS.map<string>((app: WorkbenchAppInfo): string => app.key);

export function createBuiltinWorkbenchCatalog(): WorkbenchCatalog {
  return {
    catalogVersion: 0,
    categories: BUILTIN_WORKBENCH_CATEGORIES.map<WorkbenchCategory>((category: WorkbenchCategory): WorkbenchCategory => {
      return { key: category.key, name: category.name, sortOrder: category.sortOrder };
    }),
    apps: BUILTIN_WORKBENCH_APPS.map<WorkbenchAppInfo>((app: WorkbenchAppInfo): WorkbenchAppInfo => {
      return {
        key: app.key, kind: app.kind, name: app.name, description: app.description, keywords: app.keywords.slice(),
        category: app.category, icon: app.icon, color: app.color, sortOrder: app.sortOrder, featured: app.featured,
        minClientVersion: app.minClientVersion
      };
    })
  };
}

export function clientSupportsVersion(minVersion: string | null | undefined, clientVersion: string): boolean {
  const pattern = /^(\d+)\.(\d+)\.(\d+)/;
  const min = pattern.exec(minVersion?.trim() ?? '');
  const client = pattern.exec(clientVersion.trim());
  if (min === null || client === null) {
    return true;
  }
  for (let i = 1; i <= 3; i++) {
    const required = Number(min[i]);
    const installed = Number(client[i]);
    if (installed !== required) {
      return installed > required;
    }
  }
  return true;
}

export function visibleWorkbenchApps(apps: WorkbenchAppInfo[], registered: string[],
  clientVersion: string): WorkbenchAppInfo[] {
  return apps.filter((app: WorkbenchAppInfo): boolean => app.kind === WORKBENCH_APP_KIND_BUILTIN &&
    registered.includes(app.key) && clientSupportsVersion(app.minClientVersion, clientVersion))
    .sort((a: WorkbenchAppInfo, b: WorkbenchAppInfo): number => a.sortOrder - b.sortOrder || a.key.localeCompare(b.key));
}

export function workbenchCategoryTabs(categories: WorkbenchCategory[], apps: WorkbenchAppInfo[]): WorkbenchCategoryTab[] {
  const known = new Set<string>(categories.map<string>((category: WorkbenchCategory): string => category.key));
  const tabs: WorkbenchCategoryTab[] = [{ key: WORKBENCH_ALL_CATEGORY, name: '全部', count: apps.length }];
  const sorted = categories.slice().sort((a: WorkbenchCategory, b: WorkbenchCategory): number =>
    a.sortOrder - b.sortOrder || a.key.localeCompare(b.key));
  for (const category of sorted) {
    const count = apps.filter((app: WorkbenchAppInfo): boolean => app.category === category.key).length;
    if (count > 0) {
      tabs.push({ key: category.key, name: category.name, count: count });
    }
  }
  const others = apps.filter((app: WorkbenchAppInfo): boolean => !known.has(app.category)).length;
  if (others > 0) {
    tabs.push({ key: WORKBENCH_OTHER_CATEGORY, name: '其他', count: others });
  }
  return tabs;
}

export function appsInWorkbenchCategory(apps: WorkbenchAppInfo[], categories: WorkbenchCategory[],
  tab: string): WorkbenchAppInfo[] {
  if (tab === WORKBENCH_ALL_CATEGORY) {
    return apps;
  }
  if (tab === WORKBENCH_OTHER_CATEGORY) {
    const known = new Set<string>(categories.map<string>((category: WorkbenchCategory): string => category.key));
    return apps.filter((app: WorkbenchAppInfo): boolean => !known.has(app.category));
  }
  return apps.filter((app: WorkbenchAppInfo): boolean => app.category === tab);
}

export function searchWorkbenchApps(apps: WorkbenchAppInfo[], query: string): WorkbenchAppInfo[] {
  const normalized = query.trim().toLowerCase();
  if (normalized === '') {
    return apps;
  }
  const terms = normalized.split(/\s+/);
  return apps.filter((app: WorkbenchAppInfo): boolean => {
    const haystack = [app.name, app.description, app.key].concat(app.keywords ?? []).join('\n').toLowerCase();
    return terms.every((term: string): boolean => haystack.includes(term));
  });
}

export function resolveWorkbenchFavorites(favorites: string[], apps: WorkbenchAppInfo[]): WorkbenchAppInfo[] {
  const result: WorkbenchAppInfo[] = [];
  for (const key of favorites) {
    const app = apps.find((item: WorkbenchAppInfo): boolean => item.key === key);
    if (app !== undefined) {
      result.push(app);
    }
  }
  return result;
}

export function normalizeWorkbenchFavorites(favorites: Object | null | undefined): string[] {
  const result: string[] = [];
  if (!Array.isArray(favorites)) {
    return result;
  }
  const keys = favorites as (Object | null)[];
  for (const item of keys) {
    if (typeof item === 'string') {
      const key = item.trim();
      if (key !== '' && !result.includes(key)) {
        result.push(key);
        if (result.length === WORKBENCH_MAX_FAVORITES) {
          break;
        }
      }
    }
  }
  return result;
}

export function toggleWorkbenchFavorite(favorites: string[], key: string): string[] {
  if (favorites.includes(key)) {
    return favorites.filter((item: string): boolean => item !== key);
  }
  return favorites.length >= WORKBENCH_MAX_FAVORITES ? favorites : favorites.concat(key);
}

export function moveWorkbenchFavorite(favorites: string[], from: number, to: number): string[] {
  if (from === to || from < 0 || from >= favorites.length) {
    return favorites;
  }
  const next = favorites.slice();
  const item = next.splice(from, 1)[0];
  next.splice(Math.max(0, Math.min(to, next.length)), 0, item);
  return next;
}

export function pushWorkbenchRecent(recent: string[], key: string): string[] {
  return [key].concat(recent.filter((item: string): boolean => item !== key)).slice(0, WORKBENCH_MAX_RECENT);
}

export function normalizeWorkbenchMaxTabs(value: number | null | undefined): number {
  return typeof value === 'number' && Number.isInteger(value) &&
    value >= WORKBENCH_MIN_TABS && value <= WORKBENCH_MAX_TABS_LIMIT ? value : WORKBENCH_DEFAULT_MAX_TABS;
}

export function touchWorkbenchTab(usage: string[], key: string): string[] {
  return Array.from(new Set<string>([key].concat(usage)));
}

export function trimWorkbenchTabs(open: string[], max: number, usage: string[], keep: string | null = null): string[] {
  const limit = Math.max(WORKBENCH_MIN_TABS, max);
  if (open.length <= limit) {
    return open;
  }
  const tabs = open.slice();
  while (tabs.length > limit) {
    let oldestIndex = -1;
    let oldestRank = -1;
    for (let i = 0; i < tabs.length; i++) {
      if (tabs[i] === keep) {
        continue;
      }
      const index = usage.indexOf(tabs[i]);
      const rank = index < 0 ? Number.MAX_SAFE_INTEGER : index;
      // 按打开顺序扫描，同一排名只淘汰最先打开的标签。
      if (rank > oldestRank) {
        oldestIndex = i;
        oldestRank = rank;
      }
    }
    if (oldestIndex < 0) {
      break;
    }
    tabs.splice(oldestIndex, 1);
  }
  return tabs;
}

export function openWorkbenchTab(open: string[], key: string, max: number = WORKBENCH_DEFAULT_MAX_TABS,
  usage: string[] = []): string[] {
  return open.includes(key) ? open : trimWorkbenchTabs(open.concat(key), max, usage, key);
}

export function nextActiveAfterCloseWorkbenchTab(open: string[], closing: string, active: string | null): string | null {
  if (active !== closing) {
    return active;
  }
  const index = open.indexOf(closing);
  const rest = open.filter((item: string): boolean => item !== closing);
  return rest[Math.min(index, rest.length - 1)] ?? null;
}
