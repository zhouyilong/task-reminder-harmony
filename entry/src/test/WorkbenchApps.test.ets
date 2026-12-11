import { describe, expect, it } from '@ohos/hypium';
import { formatJson, jsonByteLength, minifyJson, validateJson } from '../main/ets/common/workbenchApps/jsonFormat';
import {
  clampPasswordLength, DEFAULT_PASSWORD_OPTIONS, generatePassword, passwordCharsets, PasswordOptions, passwordStrength
} from '../main/ets/common/workbenchApps/passwordGen';
import { checkQrText, QR_MAX_BYTES, QR_SIZES, qrUtf8Bytes } from '../main/ets/common/workbenchApps/qrGenerate';
import { groupNames, parseNames, pickNames, shuffleItems } from '../main/ets/common/workbenchApps/randomPick';
import {
  formatLocal, formatUtc, formatZone, parseDateTime, parseTimestamp, relativeLabel
} from '../main/ets/common/workbenchApps/timestamp';
import {
  addDayOffset, addWorkdays, diffDays, flagWindowFor, formatDay, parseDay, summarizeRange,
  weekdayName, workdayFlagsForRange
} from '../main/ets/common/workbenchApps/workdayCalc';

function firstRandom(_max: number): number {
  return 0;
}

export default function workbenchAppsTest(): void {
  describe('WorkbenchApps', (): void => {
    it('countsPublicHolidaysAndWeekendMakeupDays', 0, (): void => {
      const start = '2026-10-01';
      const flags = workdayFlagsForRange(start, 11);
      expect(flags).assertEqual('00000001110');
      const summary = summarizeRange('2026-10-11', start, flags, start);
      expect(summary?.natural).assertEqual(11);
      expect(summary?.workdays).assertEqual(3);
      expect(summary?.rest).assertEqual(8);
      expect(summary?.weekendRest).assertEqual(3);
      expect(summary?.holidayRest).assertEqual(5);
      expect(summary?.makeupWork).assertEqual(1);
      expect(summarizeRange(start, start, flags, start, false)?.natural).assertEqual(0);
      expect(summarizeRange(start, '2026-10-12', flags, start)).assertNull();
      expect(addWorkdays('2026-10-01', 3, flags, start)).assertEqual('2026-10-10');
      expect(addWorkdays('2026-10-11', -2, flags, start)).assertEqual('2026-10-09');
      expect(addWorkdays('2026-10-11', 1, flags, start)).assertNull();
      expect(workdayFlagsForRange(start, 3700).length).assertEqual(3700);
      expect(workdayFlagsForRange(start, 0)).assertEqual('');
      let errorMessage = '';
      try {
        workdayFlagsForRange(start, 3701);
      } catch (error) {
        errorMessage = (error as Error).message;
      }
      expect(errorMessage).assertEqual('一次最多查询 3700 天');
    });

    it('handlesCalendarOffsetsAndBuildsFlagWindows', 0, (): void => {
      const leapDay = '2024-02-29';
      expect(formatDay(parseDay(leapDay) ?? 0)).assertEqual(leapDay);
      expect(parseDay('2026-02-29')).assertNull();
      expect(addDayOffset(leapDay, 1)).assertEqual('2024-03-01');
      expect(diffDays('2026-12-31', '2027-01-02')).assertEqual(2);
      expect(weekdayName('2026-10-10')).assertEqual('周六');
      const window = flagWindowFor('2026-10-10', -2);
      expect(window.start).assertEqual('2026-09-04');
      expect(window.days).assertEqual(37);
      expect(flagWindowFor('2026-10-10', 2).start).assertEqual('2026-10-10');
    });

    it('convertsUnixSecondsMillisecondsAndDates', 0, (): void => {
      const seconds = parseTimestamp('1,700_000 000');
      const milliseconds = parseTimestamp('1700000000123');
      expect(seconds.unit).assertEqual('s');
      expect(seconds.ms).assertEqual(1700000000000);
      expect(milliseconds.unit).assertEqual('ms');
      expect(formatUtc(milliseconds.ms ?? 0)).assertEqual('2023-11-14T22:13:20.123Z');
      expect(formatUtc(seconds.ms ?? 0)).assertEqual('2023-11-14T22:13:20Z');
      expect(parseTimestamp('-1').ms).assertEqual(-1000);
      expect(parseTimestamp('1e9').ok).assertFalse();
      expect(parseTimestamp('123456789012345').ok).assertFalse();
      expect(parseDateTime('2026-12-10T09:00:00+08:00').ms).assertEqual(Date.UTC(2026, 11, 10, 1));
      expect(parseDateTime('2026-02-29').ok).assertFalse();
      const local = parseDateTime('2026/12/10 9:00:00.5').ms ?? 0;
      expect(formatLocal(local, false)).assertEqual('2026-12-10 09:00:00');
      expect(formatLocal(local)).assertEqual('2026-12-10 09:00:00 周四');
      expect(/^UTC[+-]\d{1,2}(:\d{2})?$/.test(formatZone(local))).assertTrue();
      expect(relativeLabel(59999, 0)).assertEqual('刚刚');
      expect(relativeLabel(0, 300000)).assertEqual('5 分钟前');
      expect(relativeLabel(3 * 86400000, 0)).assertEqual('3 天后');
    });

    it('retainsJsonKeyOrderRawNumbersAndEscapes', 0, (): void => {
      const input = ' { "10": 9007199254740993123, "2": 1.20e+05, "10": ["\\u4e2d", null, true, false] } ';
      const minified = minifyJson(input);
      expect(minified.ok).assertTrue();
      expect(minified.output).assertEqual('{"10":9007199254740993123,"2":1.20e+05,"10":["\\u4e2d",null,true,false]}');
      expect(minified.lines).assertEqual(1);
      expect(formatJson('{"b":[],"a":{}}').output).assertEqual('{\n  "b": [],\n  "a": {}\n}');
      expect(formatJson('{"b":-0}', '4').output).assertEqual('{\n    "b": -0\n}');
      expect(formatJson('["中"]', 'tab').output).assertEqual('[\n\t"中"\n]');
      expect(validateJson(input)).assertNull();
      expect(jsonByteLength('A中😀')).assertEqual(8);
    });

    it('reportsChineseJsonErrorsWithExactLineColumnAndOffset', 0, (): void => {
      const text = '{\n  "你好": [1,]\n}';
      const invalid = formatJson(text);
      expect(invalid.ok).assertFalse();
      expect(invalid.error?.message).assertEqual('最后一项后面多了逗号');
      expect(invalid.error?.offset).assertEqual(text.indexOf(']'));
      expect(invalid.error?.line).assertEqual(2);
      expect(invalid.error?.column).assertEqual(12);
      expect(validateJson('01')?.message).assertEqual('数字格式不正确');
      expect(validateJson('{"a" 1}')?.message).assertEqual('键名后缺少冒号');
      expect(validateJson('"\\u0x00"')?.message).assertEqual('\\u 后应是 4 位十六进制数');
    });

    it('measuresQrByteModeCapacityWithoutTrimmingPayload', 0, (): void => {
      expect(QR_SIZES.join(',')).assertEqual('256,512,1024');
      expect(qrUtf8Bytes('中😀a')).assertEqual(8);
      expect(checkQrText('   ').ok).assertFalse();
      expect(checkQrText(' 中 ').bytes).assertEqual(5);
      expect(checkQrText('中'.repeat(777)).bytes).assertEqual(QR_MAX_BYTES);
      expect(checkQrText('中'.repeat(777)).ok).assertTrue();
      expect(checkQrText('中'.repeat(777) + 'x').ok).assertFalse();
    });

    it('deduplicatesNamesAndDrawsAndBalancesGroups', 0, (): void => {
      const names = parseNames(' 甲\r\n 乙，甲、丙;丁；戊 ');
      expect(names.join(',')).assertEqual('甲,乙,丙,丁,戊');
      expect(shuffleItems<string>(names, firstRandom).join(',')).assertEqual('乙,丙,丁,戊,甲');
      expect(pickNames(names, 2, firstRandom).join(',')).assertEqual('乙,丙');
      expect(pickNames(names, 10, firstRandom).length).assertEqual(5);
      expect(pickNames(names, 0, firstRandom).length).assertEqual(0);
      const groups = groupNames(names, 2, firstRandom);
      expect(groups[0].join(',')).assertEqual('乙,丁,甲');
      expect(groups[1].join(',')).assertEqual('丙,戊');
      expect(groupNames([], 3, firstRandom).length).assertEqual(1);
      expect(names.join(',')).assertEqual('甲,乙,丙,丁,戊');
    });

    it('generatesFromEverySelectedCharsetAndReportsStrength', 0, (): void => {
      const sets = passwordCharsets(DEFAULT_PASSWORD_OPTIONS);
      const password = generatePassword(DEFAULT_PASSWORD_OPTIONS, firstRandom) ?? '';
      expect(password.length).assertEqual(16);
      expect(sets.length).assertEqual(4);
      for (const set of sets) {
        expect(password.split('').some((char: string): boolean => set.includes(char))).assertTrue();
      }
      expect(/[Il1O0o]/.test(password)).assertFalse();
      expect(clampPasswordLength(2)).assertEqual(6);
      expect(clampPasswordLength(130)).assertEqual(64);
      expect(clampPasswordLength(Number.NaN)).assertEqual(16);
      const options: PasswordOptions = {
        length: 6, lower: false, upper: false, digits: true, symbols: false, excludeAmbiguous: false
      };
      expect(generatePassword(options, firstRandom)).assertEqual('000000');
      expect(passwordStrength(options).level).assertEqual(1);
      expect(passwordStrength(options).bits).assertEqual(20);
      expect(passwordStrength(DEFAULT_PASSWORD_OPTIONS).label).assertEqual('很强');
      options.digits = false;
      expect(generatePassword(options, firstRandom)).assertNull();
    });
  });
}
