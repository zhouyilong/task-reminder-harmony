import { resolveDisplayStickyColor } from '../common/normalize';

export interface StickyColorTheme {
  key: string;
  label: string;
  bg: Resource;
  border: Resource;
  accent: Resource;
}

export const STICKY_COLOR_THEMES: StickyColorTheme[] = [
  {
    key: 'green',
    label: '绿色',
    bg: $r('app.color.sticky_green_bg'),
    border: $r('app.color.sticky_green_border'),
    accent: $r('app.color.sticky_green_accent')
  },
  {
    key: 'yellow',
    label: '黄色',
    bg: $r('app.color.sticky_yellow_bg'),
    border: $r('app.color.sticky_yellow_border'),
    accent: $r('app.color.sticky_yellow_accent')
  },
  {
    key: 'blue',
    label: '蓝色',
    bg: $r('app.color.sticky_blue_bg'),
    border: $r('app.color.sticky_blue_border'),
    accent: $r('app.color.sticky_blue_accent')
  },
  {
    key: 'pink',
    label: '粉色',
    bg: $r('app.color.sticky_pink_bg'),
    border: $r('app.color.sticky_pink_border'),
    accent: $r('app.color.sticky_pink_accent')
  },
  {
    key: 'purple',
    label: '紫色',
    bg: $r('app.color.sticky_purple_bg'),
    border: $r('app.color.sticky_purple_border'),
    accent: $r('app.color.sticky_purple_accent')
  },
  {
    key: 'gray',
    label: '灰色',
    bg: $r('app.color.sticky_gray_bg'),
    border: $r('app.color.sticky_gray_border'),
    accent: $r('app.color.sticky_gray_accent')
  }
];

export function getStickyColorTheme(rawColor: string | null | undefined): StickyColorTheme {
  const key = resolveDisplayStickyColor(rawColor);
  for (let i = 0; i < STICKY_COLOR_THEMES.length; i++) {
    if (STICKY_COLOR_THEMES[i].key === key) {
      return STICKY_COLOR_THEMES[i];
    }
  }
  return STICKY_COLOR_THEMES[0];
}
