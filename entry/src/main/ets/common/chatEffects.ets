// 聊天特效：消息里提到“下雪”时会话里飘一阵雪。触发规则与粒子计算与桌面端 chatEffects.ts 一致。

// 0 不触发，1 小雪，2 下雪，3 大雪。
export type SnowLevel = number;

interface SnowRule {
  level: SnowLevel;
  pattern: RegExp;
}

// 太长的多半是粘贴的资料，不触发。
const MAX_SNOW_TEXT_CHARS = 120;
const NEGATED_SNOW = /[没不别未无][有会]?(?:再)?下(?:了|着|过|起)?(?:一场|场)?[大小]?雪/g;
const SNOW_RULES: SnowRule[] = [
  { level: 3, pattern: /暴风雪|暴雪|鹅毛大雪|下(?:了|着|起|起了)?(?:一场|场|好)?大雪|雪(?:下得)?(?:好|真|很|太)大|\bblizzard\b/i },
  { level: 1, pattern: /下(?:了|着|起|起了|点|点儿)?(?:一场|场)?小雪|飘(?:着|起|起了)?(?:小雪|雪花|雪)|零星小雪/ },
  {
    level: 2,
    pattern: /下(?:了|着|起|起了|点|点儿)?(?:一场|场)?雪|初雪|落雪|瑞雪|雪天|看雪|赏雪|堆雪人|打雪仗|\blet it snow\b|\bsnow(?:ing|y)?\b|[❄☃⛄🌨]/iu
  }
];

export const SNOW_DURATION_MS: number[] = [0, 7000, 9000, 12000];
const SNOW_DENSITY: number[] = [0, 1.1, 2.2, 4.6];
const MAX_FLAKES = 420;
export const SNOW_FADE_MS = 1200;

function countCodePoints(value: string): number {
  let count = 0;
  let index = 0;
  while (index < value.length) {
    index += (value.codePointAt(index) ?? 0) > 0xffff ? 2 : 1;
    count++;
  }
  return count;
}

export function snowLevel(text: string): SnowLevel {
  const value = text.replace(/\s+/g, ' ').trim().replace(NEGATED_SNOW, '');
  if (value.length === 0 || countCodePoints(value) > MAX_SNOW_TEXT_CHARS) {
    return 0;
  }
  const rule = SNOW_RULES.find((item: SnowRule): boolean => item.pattern.test(value));
  return rule === undefined ? 0 : rule.level;
}

export interface SnowFlake {
  x: number;
  y: number;
  radius: number;
  speed: number;
  sway: number;
  frequency: number;
  phase: number;
  alpha: number;
}

export type SnowRandom = () => number;

function levelIndex(level: SnowLevel): number {
  return Math.max(0, Math.min(3, Math.trunc(level)));
}

export function snowDuration(level: SnowLevel): number {
  return SNOW_DURATION_MS[levelIndex(level)];
}

export function flakeCount(level: SnowLevel, width: number, height: number): number {
  return Math.min(MAX_FLAKES, Math.round((SNOW_DENSITY[levelIndex(level)] * width * height) / 10000));
}

// 大的近、落得快、更清楚，小的远、慢、更淡。
export function createFlake(level: SnowLevel, width: number, y: number, random: SnowRandom = Math.random): SnowFlake {
  const depth = Math.pow(random(), 1.6);
  const heavy = levelIndex(level) === 3;
  return {
    x: random() * width,
    y: y,
    radius: (1 + depth * 2.8) * (heavy ? 1.25 : 1),
    speed: (32 + depth * 62) * (heavy ? 1.7 : 1),
    sway: 6 + random() * 16,
    frequency: 0.5 + random() * 0.9,
    phase: random() * Math.PI * 2,
    alpha: 0.35 + depth * 0.6
  };
}

// 落出底部后从顶部重新落下。
export function stepFlake(flake: SnowFlake, seconds: number, width: number, height: number,
  random: SnowRandom = Math.random): void {
  flake.y += flake.speed * seconds;
  flake.phase += flake.frequency * seconds;
  if (flake.y - flake.radius > height) {
    flake.y = -flake.radius - random() * 20;
    flake.x = random() * width;
  }
}

export function snowOpacity(elapsed: number, duration: number): number {
  return Math.max(0, Math.min(1, elapsed / SNOW_FADE_MS, (duration - elapsed) / SNOW_FADE_MS));
}
