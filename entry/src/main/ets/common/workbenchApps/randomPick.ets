import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';

export type RandomIntFn = (max: number) => number;

export function secureRandomInt(max: number): number {
  const range = 0x100000000;
  if (!Number.isInteger(max) || max <= 0 || max > range) {
    throw new RangeError('随机数上限无效');
  }
  const limit = range - range % max;
  let sample: number;
  do {
    let bytes: Uint8Array;
    try {
      bytes = cryptoFramework.createRandom().generateRandomSync(4).data;
    } catch {
      // v4 UUID 的前 32 位均来自系统安全随机源，不含版本或变体位。
      bytes = util.generateRandomBinaryUUID(false);
    }
    sample = bytes[0] * 0x1000000 + bytes[1] * 0x10000 + bytes[2] * 0x100 + bytes[3];
  } while (sample >= limit);
  return sample % max;
}

export function parseNames(text: string): string[] {
  const names = new Set<string>();
  for (const item of text.split(/[\n\r,，、;；]+/)) {
    const name = item.trim();
    if (name !== '') {
      names.add(name);
    }
  }
  return Array.from(names);
}

/** Fisher–Yates 洗牌，保留原数组。 */
export function shuffleItems<T>(items: T[], randomInt: RandomIntFn = secureRandomInt): T[] {
  const shuffled = items.slice();
  for (let i = shuffled.length - 1; i > 0; i--) {
    const j = randomInt(i + 1);
    const item = shuffled[i];
    shuffled[i] = shuffled[j];
    shuffled[j] = item;
  }
  return shuffled;
}

export function pickNames(names: string[], count: number, randomInt: RandomIntFn = secureRandomInt): string[] {
  return shuffleItems<string>(names, randomInt).slice(0, Math.max(0, Math.min(count, names.length)));
}

export function groupNames(names: string[], groups: number, randomInt: RandomIntFn = secureRandomInt): string[][] {
  const count = Number.isNaN(groups) ? 1 : Math.max(1, Math.min(Math.trunc(groups), names.length || 1));
  const result: string[][] = [];
  for (let index = 0; index < count; index++) {
    result.push([]);
  }
  const shuffled = shuffleItems<string>(names, randomInt);
  for (let index = 0; index < shuffled.length; index++) {
    result[index % count].push(shuffled[index]);
  }
  return result;
}
