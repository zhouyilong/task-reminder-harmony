// 物品收纳的线性图标（24 网格、描边绘制）。分类图标键名与 `task_reminder_core::inventory::CATEGORY_ICONS` 一致（单测校验）。

export const CATEGORY_ICON_PATHS: Record<string, string> = {
  'shirt': "M8 3 3 6l2 5 3-1v11h8V10l3 1 2-5-5-3c0 2-2 3-4 3S8 5 8 3z",
  'cup': "M5 8h12v6a6 6 0 0 1-12 0zM17 10h2a2 2 0 0 1 0 4h-2M8 2v3M12 2v3",
  'pill': "M10.5 3.5a5 5 0 0 1 7 7l-7 7a5 5 0 0 1-7-7zM7 7l10 10",
  'file': "M6 3h9l4 4v14H6zM14 3v5h5M9 13h7M9 17h5",
  'device': "M5 4h14v11H5zM9 19h6M12 15v4",
  'tool': "M14 6a4 4 0 0 0 5 5l-9 9-3-3 9-9a4 4 0 0 1-2-2z",
  'home': "M3 11l9-7 9 7M5 10v10h14V10",
  'sparkle': "M12 3v4M12 17v4M3 12h4M17 12h4M6.5 6.5l2.5 2.5M15 15l2.5 2.5M6.5 17.5 9 15M15 9l2.5-2.5",
  'book': "M4 19.5A2.5 2.5 0 0 1 6.5 17H20V3H6.5A2.5 2.5 0 0 0 4 5.5zM4 19.5A2.5 2.5 0 0 0 6.5 22H20v-5",
  'toy': "M12 8a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM7 21v-6a5 5 0 0 1 10 0v6M5 11l2 2M19 11l-2 2",
  'gift': "M4 8h16v4H4zM5 12h14v9H5zM12 8v13M12 8S10.5 3 8 4.5 9.5 8 12 8zM12 8s1.5-5 4-3.5S14.5 8 12 8z",
  'box': "M21 8l-9-5-9 5v8l9 5 9-5V8zM3 8l9 5 9-5M12 13v8"
};

export const CATEGORY_ICON_KEYS = Object.keys(CATEGORY_ICON_PATHS);

/** 分类图标的色调（按图标固定，界面上一眼区分）。 */
export const CATEGORY_TONES: Record<string, string> = {
  'shirt': "rose",
  'cup': "amber",
  'pill': "rose",
  'file': "blue",
  'device': "violet",
  'tool': "slate",
  'home': "green",
  'sparkle': "violet",
  'book': "cyan",
  'toy': "amber",
  'gift': "orange",
  'box': "slate"
};

export const LOCATION_ICON_PATHS: Record<string, string> = {
  'room': "M5 21V4h11v17M3 21h18M13 12h.01",
  'furniture': "M4 3h16v18H4zM12 3v18M9 12h.01M15 12h.01",
  'container': "M3 4h18v4H3zM5 8v12h14V8M10 12h4",
  'area': "M12 3l9 5-9 5-9-5zM3 13l9 5 9-5"
};

export const PRESET_INVENTORY_ROOMS: string[] = ['客厅', '主卧', '次卧', '厨房', '卫生间', '书房', '阳台', '储藏室'];

export function resolveInventoryCategoryIconPath(icon?: string): string {
  return icon !== undefined && CATEGORY_ICON_KEYS.includes(icon) ? CATEGORY_ICON_PATHS[icon] : CATEGORY_ICON_PATHS['box'];
}

export function resolveInventoryCategoryTone(icon?: string): string {
  return icon !== undefined && CATEGORY_ICON_KEYS.includes(icon) ? CATEGORY_TONES[icon] : 'slate';
}

const LOCATION_ICON_KEYS: string[] = Object.keys(LOCATION_ICON_PATHS);

export function resolveInventoryLocationIconPath(kind: string): string {
  return LOCATION_ICON_KEYS.includes(kind) ? LOCATION_ICON_PATHS[kind] : LOCATION_ICON_PATHS['area'];
}
