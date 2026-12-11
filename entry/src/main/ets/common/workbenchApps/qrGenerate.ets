import { utf8Length } from '../jsonFields';

// 纠错等级 M、字节模式下 40 版二维码的容量。
export const QR_MAX_BYTES = 2331;
export const QR_SIZES: number[] = [256, 512, 1024];

export interface QrCheckResult {
  ok: boolean;
  bytes: number;
  error?: string;
}

export function qrUtf8Bytes(text: string): number {
  return utf8Length(text);
}

export function checkQrText(text: string): QrCheckResult {
  const bytes = qrUtf8Bytes(text);
  if (text.trim() === '') {
    return { ok: false, bytes: bytes, error: '请输入文本或链接' };
  }
  if (bytes > QR_MAX_BYTES) {
    return { ok: false, bytes: bytes, error: `内容过长（${bytes} 字节），二维码最多 ${QR_MAX_BYTES} 字节` };
  }
  return { ok: true, bytes: bytes };
}
