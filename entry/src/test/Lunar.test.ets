import { describe, expect, it } from '@ohos/hypium';
import {
  leapMonth, lunarDayLabel, LunarDayLabel, lunarDayName, lunarMonthDays, lunarMonthName, lunarToSolar, solarToLunar,
  LUNAR_DAY_OPTIONS, LUNAR_MAX_YEAR, LUNAR_MIN_YEAR, LUNAR_MONTH_OPTIONS
} from '../main/ets/common/lunar';
import { addDays, formatDate } from '../main/ets/common/time';

function solarKey(date: Date | null): string {
  return date === null ? '' : formatDate(date);
}

export default function lunarTest(): void {
  describe('Lunar', (): void => {
    it('convertsLunarNewYearsAndLeapMonthsUsingTheSharedTable', 0, (): void => {
      expect(solarKey(lunarToSolar(1900, 1, 1, false))).assertEqual('1900-01-31');
      expect(solarKey(lunarToSolar(2026, 1, 1, false))).assertEqual('2026-02-17');
      expect(solarKey(lunarToSolar(2027, 1, 1, false))).assertEqual('2027-02-06');
      expect(leapMonth(1987)).assertEqual(6);
      expect(leapMonth(2025)).assertEqual(6);
      expect(leapMonth(2026)).assertNull();
      expect(solarKey(lunarToSolar(2025, 6, 1, true))).assertEqual('2025-07-25');
      const leap = solarToLunar(new Date(2025, 6, 25, 23, 45));
      expect(leap?.year).assertEqual(2025);
      expect(leap?.month).assertEqual(6);
      expect(leap?.day).assertEqual(1);
      expect(leap?.isLeap).assertTrue();
    });

    it('rejectsInvalidDatesAndCoversTheFullLunarYearRange', 0, (): void => {
      expect(lunarToSolar(1899, 1, 1, false)).assertNull();
      expect(lunarToSolar(2101, 1, 1, false)).assertNull();
      expect(lunarToSolar(2026, 6, 1, true)).assertNull();
      expect(lunarToSolar(2025, 12, 30, false)).assertNull();
      expect(lunarMonthDays(2025, 12, false)).assertEqual(29);
      expect(solarToLunar(new Date(1900, 0, 30))).assertNull();
      const finalDate = lunarToSolar(2100, 12, lunarMonthDays(2100, 12, false) ?? 0, false);
      expect(finalDate === null).assertFalse();
      if (finalDate !== null) {
        expect(solarToLunar(finalDate)?.year).assertEqual(2100);
        expect(solarToLunar(addDays(finalDate, 1))).assertNull();
      }
      const leapOptions: boolean[] = [false, true];
      for (let year = LUNAR_MIN_YEAR; year <= LUNAR_MAX_YEAR; year++) {
        for (let month = 1; month <= 12; month++) {
          for (const isLeap of leapOptions) {
            const days = lunarMonthDays(year, month, isLeap);
            if (days === null) {
              continue;
            }
            const solar = lunarToSolar(year, month, days, isLeap);
            if (solar === null) {
              throw new Error('农历月末无法转换');
            }
            const lunar = solarToLunar(solar);
            expect(lunar?.year).assertEqual(year);
            expect(lunar?.month).assertEqual(month);
            expect(lunar?.day).assertEqual(days);
            expect(lunar?.isLeap).assertEqual(isLeap);
          }
        }
      }
    });

    it('labelsTraditionalFestivalsAndNamesRegularOrLeapMonths', 0, (): void => {
      const months: number[] = [1, 1, 5, 7, 8, 9, 12, 12, 12];
      const days: number[] = [1, 15, 5, 7, 15, 9, 8, 23, 29];
      const festivals: string[] = ['春节', '元宵', '端午', '七夕', '中秋', '重阳', '腊八', '小年', '除夕'];
      for (let index = 0; index < months.length; index++) {
        const date = lunarToSolar(2025, months[index], days[index], false);
        const label: LunarDayLabel | null = date === null ? null : lunarDayLabel(date);
        expect(label?.text).assertEqual(festivals[index]);
        expect(label?.festival).assertTrue();
      }
      expect(lunarDayLabel(new Date(2025, 6, 25))?.text).assertEqual('闰六月');
      expect(lunarDayLabel(new Date(2025, 6, 25))?.festival).assertFalse();
      expect(lunarDayLabel(new Date(2025, 6, 26))?.text).assertEqual('初二');
      expect(lunarMonthName(11)).assertEqual('冬月');
      expect(lunarMonthName(6, true)).assertEqual('闰六月');
      expect(lunarDayName(20)).assertEqual('二十');
      expect(lunarDayName(29)).assertEqual('廿九');
      expect(lunarDayName(31)).assertEqual('');
      expect(LUNAR_MONTH_OPTIONS[11].label).assertEqual('腊月');
      expect(LUNAR_DAY_OPTIONS[29].label).assertEqual('三十');
    });
  });
}
