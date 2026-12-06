// 与协议的估算一致，按 UTF-8 字节数计量而非 UTF-16 长度。
export function utf8Length(value: string): number {
  let bytes = 0;
  for (let index = 0; index < value.length; index++) {
    const point = value.codePointAt(index) ?? 0;
    if (point <= 0x7f) {
      bytes++;
    } else if (point <= 0x7ff) {
      bytes += 2;
    } else if (point <= 0xffff) {
      bytes += 3;
    } else {
      bytes += 4;
      index++;
    }
  }
  return bytes;
}

export function isJsonField(value: string | null | undefined, maxBytes: number, array: boolean): boolean {
  if (value === null || value === undefined) {
    return true;
  }
  if (typeof value !== 'string' || utf8Length(value) > maxBytes) {
    return false;
  }
  try {
    const parsed = JSON.parse(value) as Object | null;
    return array ? Array.isArray(parsed) : parsed !== null && typeof parsed === 'object' && !Array.isArray(parsed);
  } catch {
    return false;
  }
}
