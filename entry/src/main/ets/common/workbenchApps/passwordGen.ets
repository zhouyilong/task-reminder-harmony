import { RandomIntFn, secureRandomInt, shuffleItems } from './randomPick';

export interface PasswordOptions {
  length: number;
  lower: boolean;
  upper: boolean;
  digits: boolean;
  symbols: boolean;
  excludeAmbiguous: boolean;
}

export interface PasswordStrength {
  bits: number;
  label: string;
  level: number;
}

export const MIN_PASSWORD_LENGTH = 6;
export const MAX_PASSWORD_LENGTH = 64;
export const DEFAULT_PASSWORD_OPTIONS: PasswordOptions = {
  length: 16,
  lower: true,
  upper: true,
  digits: true,
  symbols: true,
  excludeAmbiguous: true
};

const AMBIGUOUS = 'Il1O0o|`\'"';

export function passwordCharsets(options: PasswordOptions): string[] {
  const sets: string[] = [];
  if (options.lower) {
    sets.push('abcdefghijklmnopqrstuvwxyz');
  }
  if (options.upper) {
    sets.push('ABCDEFGHIJKLMNOPQRSTUVWXYZ');
  }
  if (options.digits) {
    sets.push('0123456789');
  }
  if (options.symbols) {
    sets.push('!@#$%^&*()-_=+[]{};:,.?/~');
  }
  if (!options.excludeAmbiguous) {
    return sets;
  }
  return sets.map<string>((set: string): string =>
    set.split('').filter((ch: string): boolean => !AMBIGUOUS.includes(ch)).join(''));
}

export function clampPasswordLength(length: number): number {
  const rounded = Math.round(Number.isFinite(length) ? length : DEFAULT_PASSWORD_OPTIONS.length);
  return Math.max(MIN_PASSWORD_LENGTH, Math.min(MAX_PASSWORD_LENGTH, rounded));
}

export function generatePassword(options: PasswordOptions, randomInt: RandomIntFn = secureRandomInt): string | null {
  const sets = passwordCharsets(options);
  if (sets.length === 0) {
    return null;
  }
  const length = clampPasswordLength(options.length);
  const pool = sets.join('');
  const chars = sets.map<string>((set: string): string => set[randomInt(set.length)]);
  while (chars.length < length) {
    chars.push(pool[randomInt(pool.length)]);
  }
  return shuffleItems<string>(chars, randomInt).join('');
}

export function passwordStrength(options: PasswordOptions): PasswordStrength {
  const pool = passwordCharsets(options).join('').length;
  const bits = pool > 0 ? Math.round(clampPasswordLength(options.length) * Math.log2(pool)) : 0;
  const label = bits < 50 ? '弱' : bits < 70 ? '中' : bits < 100 ? '强' : '很强';
  const level = bits < 50 ? 1 : bits < 70 ? 2 : bits < 100 ? 3 : 4;
  return { bits: bits, label: label, level: level };
}
