import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x3200;

export class Logger {
  static info(tag: string, message: string): void {
    hilog.info(DOMAIN, tag, '%{private}s', message);
  }

  static warn(tag: string, message: string): void {
    hilog.warn(DOMAIN, tag, '%{private}s', message);
  }

  static error(tag: string, message: string): void {
    hilog.error(DOMAIN, tag, '%{private}s', message);
  }

  static debug(tag: string, message: string): void {
    hilog.debug(DOMAIN, tag, '%{private}s', message);
  }
}

export function maskSecret(value: string | null | undefined): string {
  return value ? '********' : '';
}
