import { DEVICE_ID_PREFIX, QR_LOGIN_CONTENT_VERSION, QR_LOGIN_SCHEME } from './constants';
import { now, parseUtcIso } from './time';

export interface QrLoginParseResult {
  ok: boolean;
  code: string;
  errorKind: string;
  errorMessage: string;
}

type QrLoginParseErrorKind = 'not_qr_login' | 'unsupported_version' | 'invalid_code';

const INVALID_QR_MESSAGE: string = '不是任务提醒的登录二维码';

function parseError(kind: QrLoginParseErrorKind): QrLoginParseResult {
  return {
    ok: false,
    code: '',
    errorKind: kind,
    errorMessage: kind === 'unsupported_version' ? '二维码版本较新，请升级轻醒 App' : INVALID_QR_MESSAGE
  };
}

export function isValidQrLoginCode(code: string): boolean {
  return /^[A-Za-z0-9]{16,64}$/.test(code);
}

export function parseQrLoginContent(raw: string): QrLoginParseResult {
  const text = raw.trim();
  if (isValidQrLoginCode(text)) {
    return { ok: true, code: text, errorKind: '', errorMessage: '' };
  }
  if (!text.startsWith(QR_LOGIN_SCHEME)) {
    return parseError('not_qr_login');
  }
  const prefix = QR_LOGIN_SCHEME + '?';
  if (!text.startsWith(prefix)) {
    return parseError('invalid_code');
  }

  let code: string | undefined;
  for (const pair of text.slice(prefix.length).split('&')) {
    const separator = pair.indexOf('=');
    const name = separator === -1 ? pair : pair.slice(0, separator);
    const value = separator === -1 ? '' : pair.slice(separator + 1);
    if (name === 'v') {
      const version = Number(value);
      if (!/^[0-9]+$/.test(value) || version < 1 || version > QR_LOGIN_CONTENT_VERSION) {
        return parseError('unsupported_version');
      }
    } else if (name === 'code' && separator !== -1 && code === undefined) {
      code = value;
    }
  }
  if (code === undefined || !isValidQrLoginCode(code)) {
    return parseError('invalid_code');
  }
  return { ok: true, code: code, errorKind: '', errorMessage: '' };
}

export function formatQrClientKindLabel(clientKind: string): string {
  switch (clientKind) {
    case 'desktop':
      return '桌面客户端';
    case 'console':
      return 'Web 管理后台';
    default:
      return '其他设备';
  }
}

export function computeQrRemainingSeconds(expiresAtIso: string, nowMs?: number): number {
  const expiresAt = parseUtcIso(expiresAtIso);
  const refMs = nowMs ?? now().getTime();
  if (expiresAt === null || !Number.isFinite(refMs)) {
    return 0;
  }
  return Math.max(0, Math.ceil((expiresAt.getTime() - refMs) / 1000));
}

export function formatQrLoginError(status: number, serverMessage?: string): string {
  const message = serverMessage !== undefined && serverMessage.trim().length > 0 ? serverMessage : undefined;
  switch (status) {
    case 400:
      return INVALID_QR_MESSAGE;
    case 401:
      return '登录已失效，请重新登录';
    case 403:
      return message ?? '无权限执行此扫码登录';
    case 404:
      return '二维码已失效，请在电脑上刷新后重新扫描';
    case 409:
      return message ?? '该二维码已被处理，请刷新后重试';
    case 429:
      return message ?? '操作太频繁，请稍后再试';
    case 0:
      return message ?? '网络连接失败，请稍后重试';
    default:
      return message ?? '扫码登录请求失败，请稍后重试';
  }
}

export function formatSessionDeviceKind(deviceId: string): string {
  if (deviceId.startsWith('web-console-')) {
    return 'Web 管理后台';
  }
  if (deviceId.startsWith(DEVICE_ID_PREFIX)) {
    return '鸿蒙手机';
  }
  return '桌面客户端';
}
