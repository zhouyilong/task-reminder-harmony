import { WORKBENCH_APP_KIND_BUILTIN, WORKBENCH_MAX_FAVORITES } from '../../common/constants';
import { normalizeWorkbenchFavorites } from '../../common/workbenchCatalog';
import {
  WorkbenchAppInfo, WorkbenchCatalog, WorkbenchCategory, WorkbenchPrefs, WorkbenchPrefsUpdate
} from '../../models/workbenchModels';
import { ApiClient, ApiError } from '../http/ApiClient';

function isStringList(value: string[]): boolean {
  return Array.isArray(value) && value.every((item: string): boolean => typeof item === 'string');
}

function isKey(value: string): boolean {
  return typeof value === 'string' && value.trim() !== '';
}

function isSortOrder(value: number): boolean {
  return Number.isInteger(value) && value >= -2147483648 && value <= 2147483647;
}

function isCategory(category: WorkbenchCategory | null): boolean {
  return category !== null && isKey(category.key) && typeof category.name === 'string' && isSortOrder(category.sortOrder);
}

function isApp(app: WorkbenchAppInfo | null): boolean {
  return app !== null && isKey(app.key) && isKey(app.category) && typeof app.name === 'string' &&
    typeof app.icon === 'string' && typeof app.color === 'string' &&
    (app.kind === undefined || typeof app.kind === 'string') &&
    (app.description === undefined || typeof app.description === 'string') &&
    (app.keywords === undefined || isStringList(app.keywords)) &&
    (app.sortOrder === undefined || isSortOrder(app.sortOrder)) &&
    (app.featured === undefined || typeof app.featured === 'boolean') &&
    (app.minClientVersion === undefined || app.minClientVersion === null || typeof app.minClientVersion === 'string');
}

export function checkedWorkbenchCatalog(value: WorkbenchCatalog | null | undefined): WorkbenchCatalog | null {
  if (value === undefined || value === null || !Number.isSafeInteger(value.catalogVersion) || value.catalogVersion < 0 ||
    !Array.isArray(value.categories) || !value.categories.every(isCategory) ||
    !Array.isArray(value.apps) || !value.apps.every(isApp)) {
    return null;
  }
  const categories = new Set<string>();
  for (const category of value.categories) {
    if (categories.has(category.key)) {
      return null;
    }
    categories.add(category.key);
  }
  const apps = new Set<string>();
  for (const app of value.apps) {
    if (apps.has(app.key)) {
      return null;
    }
    apps.add(app.key);
    app.kind = app.kind ?? WORKBENCH_APP_KIND_BUILTIN;
    app.description = app.description ?? '';
    app.keywords = app.keywords ?? [];
    app.sortOrder = app.sortOrder ?? 0;
    app.featured = app.featured ?? false;
    app.minClientVersion = app.minClientVersion ?? null;
  }
  return value;
}

function checkedPrefs(prefs: WorkbenchPrefs | null): WorkbenchPrefs {
  if (!prefs || !isStringList(prefs.favorites) || prefs.favorites.length > WORKBENCH_MAX_FAVORITES ||
    (prefs.updatedAt !== undefined && prefs.updatedAt !== null && typeof prefs.updatedAt !== 'string')) {
    throw new ApiError(0, 'invalid_response', '工作台常用应用响应无效');
  }
  return { favorites: normalizeWorkbenchFavorites(prefs.favorites), updatedAt: prefs.updatedAt ?? null };
}

export class WorkbenchService {
  private readonly api: ApiClient;

  constructor(api: ApiClient) {
    this.api = api;
  }

  async getCatalog(): Promise<WorkbenchCatalog> {
    const catalog = checkedWorkbenchCatalog(await this.api.getJson<WorkbenchCatalog | null>('/workbench/catalog'));
    if (catalog === null) {
      throw new ApiError(0, 'invalid_response', '工作台目录响应无效');
    }
    return catalog;
  }

  async getPrefs(): Promise<WorkbenchPrefs> {
    return checkedPrefs(await this.api.getJson<WorkbenchPrefs | null>('/workbench/prefs'));
  }

  async savePrefs(favorites: string[]): Promise<WorkbenchPrefs> {
    const request: WorkbenchPrefsUpdate = { favorites: normalizeWorkbenchFavorites(favorites) };
    return checkedPrefs(await this.api.putJson<WorkbenchPrefs | null>('/workbench/prefs', request));
  }
}
