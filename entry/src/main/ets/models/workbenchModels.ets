export interface WorkbenchCategory {
  key: string;
  name: string;
  sortOrder: number;
}

export interface WorkbenchAppInfo {
  key: string;
  kind: string;
  name: string;
  description: string;
  keywords: string[];
  category: string;
  icon: string;
  color: string;
  sortOrder: number;
  featured: boolean;
  minClientVersion?: string | null;
}

export interface WorkbenchCatalog {
  catalogVersion: number;
  categories: WorkbenchCategory[];
  apps: WorkbenchAppInfo[];
}

export interface WorkbenchPrefs {
  favorites: string[];
  updatedAt?: string | null;
}

export interface WorkbenchPrefsUpdate {
  favorites: string[];
}

export interface WorkbenchEventPayload {
  catalogVersion: number;
}

export type WorkbenchCatalogSource = 'server' | 'builtin' | 'cache';

export interface WorkbenchCategoryTab {
  key: string;
  name: string;
  count: number;
}
