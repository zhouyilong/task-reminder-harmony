import { afterEach, describe, expect, it } from '@ohos/hypium';
import { QR_LOGIN_SCHEME } from '../main/ets/common/constants';
import {
  computeQrRemainingSeconds, formatQrClientKindLabel, formatQrLoginError, formatSessionDeviceKind,
  isValidQrLoginCode, parseQrLoginContent
} from '../main/ets/common/qrLogin';
import { fixNow } from '../main/ets/common/time';

const CODE: string = 'Ab3dEf6hIj9kLmN0pQrStUvWxYz12345';
const INVALID_MESSAGE: string = '不是任务提醒的登录二维码';

export default function qrLoginTest(): void {
  describe('QrLogin', () => {
    afterEach(() => {
      fixNow(null);
    });

    it('validatesOnlyAsciiAlphanumericCodesWithinLengthBounds', 0, () => {
      expect(isValidQrLoginCode(CODE)).assertTrue();
      expect(isValidQrLoginCode('A7'.repeat(8))).assertTrue();
      expect(isValidQrLoginCode('A7'.repeat(32))).assertTrue();
      expect(isValidQrLoginCode('A'.repeat(15))).assertFalse();
      expect(isValidQrLoginCode('A'.repeat(65))).assertFalse();
      expect(isValidQrLoginCode('')).assertFalse();
      expect(isValidQrLoginCode(' ' + CODE)).assertFalse();
      expect(isValidQrLoginCode(CODE + '\n')).assertFalse();
      expect(isValidQrLoginCode(CODE + '-')).assertFalse();
      expect(isValidQrLoginCode(CODE + '中')).assertFalse();
    });

    it('parsesCompleteUrisReorderedParametersAndTrimmedBareCodes', 0, () => {
      const full = parseQrLoginContent('taskreminder://qr-login?v=1&code=' + CODE);
      expect(full.ok).assertTrue();
      expect(full.code).assertEqual(CODE);
      expect(full.errorKind).assertEqual('');
      expect(full.errorMessage).assertEqual('');

      const reordered = parseQrLoginContent('  ' + QR_LOGIN_SCHEME + '?code=' + CODE + '&other=a=b&v=1\n');
      expect(reordered.ok).assertTrue();
      expect(reordered.code).assertEqual(CODE);
      expect(parseQrLoginContent(QR_LOGIN_SCHEME + '?code=' + CODE).code).assertEqual(CODE);
      const bare = parseQrLoginContent('\t' + CODE + ' ');
      expect(bare.ok).assertTrue();
      expect(bare.code).assertEqual(CODE);
    });

    it('rejectsNewerVersionsAndMalformedVersionValues', 0, () => {
      const versions: string[] = ['2', 'abc', '0', '-1', '', '1.0', '1e0', '1=2'];
      for (const version of versions) {
        const parsed = parseQrLoginContent(QR_LOGIN_SCHEME + '?code=' + CODE + '&v=' + version);
        expect(parsed.ok).assertFalse();
        expect(parsed.code).assertEqual('');
        expect(parsed.errorKind).assertEqual('unsupported_version');
        expect(parsed.errorMessage).assertEqual('二维码版本较新，请升级轻醒 App');
      }
      expect(parseQrLoginContent(QR_LOGIN_SCHEME + '?v&code=' + CODE).errorKind).assertEqual('unsupported_version');
    });

    it('classifiesForeignContentAndInvalidLoginUris', 0, () => {
      const foreign = parseQrLoginContent('https://example.com/?code=' + CODE);
      expect(foreign.ok).assertFalse();
      expect(foreign.code).assertEqual('');
      expect(foreign.errorKind).assertEqual('not_qr_login');
      expect(foreign.errorMessage).assertEqual(INVALID_MESSAGE);
      expect(parseQrLoginContent('  ').errorKind).assertEqual('not_qr_login');
      expect(parseQrLoginContent('abc').errorKind).assertEqual('not_qr_login');

      const suffixes: string[] = [
        '', 'extra?code=' + CODE, '?', '?v=1', '?code', '?code=', '?code=abc', '?code=' + CODE + '-',
        '?code=' + CODE + '=extra', '?code=' + CODE + '#extra', '?code=%41' + CODE, '?code=' + 'A'.repeat(65)
      ];
      for (const suffix of suffixes) {
        const parsed = parseQrLoginContent(QR_LOGIN_SCHEME + suffix);
        expect(parsed.ok).assertFalse();
        expect(parsed.code).assertEqual('');
        expect(parsed.errorKind).assertEqual('invalid_code');
        expect(parsed.errorMessage).assertEqual(INVALID_MESSAGE);
      }
    });

    it('labelsKnownQrClientKindsAndFallsBackForNewKinds', 0, () => {
      expect(formatQrClientKindLabel('desktop')).assertEqual('桌面客户端');
      expect(formatQrClientKindLabel('console')).assertEqual('Web 管理后台');
      expect(formatQrClientKindLabel('tablet')).assertEqual('其他设备');
      expect(formatQrClientKindLabel('')).assertEqual('其他设备');
    });

    it('roundsCountdownUpAndClampsExpiredOrInvalidTimes', 0, () => {
      const refMs = Date.UTC(2026, 11, 9, 6, 35, 37);
      const expiry = '2026-12-09T06:35:39.001Z';
      expect(computeQrRemainingSeconds(expiry, refMs)).assertEqual(3);
      expect(computeQrRemainingSeconds('2026-12-09T14:35:39+08:00', refMs)).assertEqual(2);
      expect(computeQrRemainingSeconds(expiry, refMs + 2000)).assertEqual(1);
      expect(computeQrRemainingSeconds(expiry, refMs + 2001)).assertEqual(0);
      expect(computeQrRemainingSeconds(expiry, refMs + 2002)).assertEqual(0);
      expect(computeQrRemainingSeconds('2026-12-09T06:35:39', refMs)).assertEqual(0);
      expect(computeQrRemainingSeconds('2026-02-30T06:35:39Z', refMs)).assertEqual(0);
      expect(computeQrRemainingSeconds('', refMs)).assertEqual(0);
      expect(computeQrRemainingSeconds(expiry, NaN)).assertEqual(0);
      fixNow(new Date(refMs));
      expect(computeQrRemainingSeconds(expiry)).assertEqual(3);
    });

    it('mapsQrRequestErrorsAndUsesServerMessagesWhereAllowed', 0, () => {
      const serverMessage = '服务器返回的详情';
      expect(formatQrLoginError(400, serverMessage)).assertEqual(INVALID_MESSAGE);
      expect(formatQrLoginError(401, serverMessage)).assertEqual('登录已失效，请重新登录');
      expect(formatQrLoginError(404, serverMessage)).assertEqual('二维码已失效，请在电脑上刷新后重新扫描');
      expect(formatQrLoginError(403)).assertEqual('无权限执行此扫码登录');
      expect(formatQrLoginError(403, serverMessage)).assertEqual(serverMessage);
      expect(formatQrLoginError(409, '')).assertEqual('该二维码已被处理，请刷新后重试');
      expect(formatQrLoginError(409, serverMessage)).assertEqual(serverMessage);
      expect(formatQrLoginError(429, '  ')).assertEqual('操作太频繁，请稍后再试');
      expect(formatQrLoginError(429, serverMessage)).assertEqual(serverMessage);
      expect(formatQrLoginError(0)).assertEqual('网络连接失败，请稍后重试');
      expect(formatQrLoginError(0, serverMessage)).assertEqual(serverMessage);
      expect(formatQrLoginError(500, '')).assertEqual('扫码登录请求失败，请稍后重试');
      expect(formatQrLoginError(503, serverMessage)).assertEqual(serverMessage);
    });

    it('labelsSessionDevicesByTheirIdPrefixes', 0, () => {
      expect(formatSessionDeviceKind('web-console-abc')).assertEqual('Web 管理后台');
      expect(formatSessionDeviceKind('harmony-abc')).assertEqual('鸿蒙手机');
      expect(formatSessionDeviceKind('desktop-abc')).assertEqual('桌面客户端');
      expect(formatSessionDeviceKind('other-harmony-abc')).assertEqual('桌面客户端');
      expect(formatSessionDeviceKind('harmony')).assertEqual('桌面客户端');
      expect(formatSessionDeviceKind('')).assertEqual('桌面客户端');
    });
  });
}
