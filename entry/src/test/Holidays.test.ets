import { describe, expect, it } from '@ohos/hypium';
import { coveredHolidayYears, isChinaWorkday, parseHolidayCalendar } from '../main/ets/common/holidays';
import { computeNextTrigger } from '../main/ets/common/recurrence';
import { RepeatMode } from '../main/ets/models/kinds';
import { createDefaultRecurringRow } from '../main/ets/models/syncModels';

export default function holidaysTest(): void {
  describe('Holidays', (): void => {
    it('usesOfficialDaysOffAndMakeupWeekends', 0, (): void => {
      expect(coveredHolidayYears().join(',')).assertEqual('2025,2026,2027');
      expect(isChinaWorkday(new Date(2025, 0, 28))).assertFalse();
      expect(isChinaWorkday(new Date(2025, 9, 8))).assertFalse();
      expect(isChinaWorkday(new Date(2025, 0, 26))).assertTrue();
      expect(isChinaWorkday(new Date(2026, 1, 23))).assertFalse();
      expect(isChinaWorkday(new Date(2026, 9, 7))).assertFalse();
      expect(isChinaWorkday(new Date(2026, 1, 14))).assertTrue();
      expect(isChinaWorkday(new Date(2026, 8, 20))).assertTrue();
      expect(isChinaWorkday(new Date(2026, 9, 10))).assertTrue();
      expect(isChinaWorkday(new Date(2027, 0, 1))).assertFalse();
      expect(isChinaWorkday(new Date(2027, 1, 5))).assertFalse();
      expect(isChinaWorkday(new Date(2027, 1, 13))).assertFalse();
      expect(isChinaWorkday(new Date(2027, 5, 9))).assertFalse();
      expect(isChinaWorkday(new Date(2027, 8, 15))).assertFalse();
      expect(isChinaWorkday(new Date(2027, 9, 7))).assertFalse();
      expect(isChinaWorkday(new Date(2027, 0, 31))).assertTrue();
      expect(isChinaWorkday(new Date(2027, 1, 14))).assertTrue();
      expect(isChinaWorkday(new Date(2027, 4, 8))).assertTrue();
      expect(isChinaWorkday(new Date(2027, 8, 26))).assertTrue();
      expect(isChinaWorkday(new Date(2027, 9, 9))).assertTrue();
    });

    it('expandsRangesAndIgnoresInvalidEntries', 0, (): void => {
      const calendar = parseHolidayCalendar(`{"_comment":"ignored","2030":{"off":["2030-01-01",
        ["2030-02-04","2030-02-07"],["2030-03-03","2030-03-01"],"2030-02-29",null],
        "work":[["2030-02-06","2030-02-08"]]},"2028":{"off":["2028-02-29"],"work":[]}}`);
      expect(coveredHolidayYears(calendar).join(',')).assertEqual('2028,2030');
      expect(calendar.off.size).assertEqual(6);
      expect(calendar.work.size).assertEqual(3);
      expect(calendar.off.has('2030-03-01')).assertFalse();
      expect(calendar.off.has('2030-02-29')).assertFalse();
      expect(calendar.off.has('2028-02-29')).assertTrue();
      expect(isChinaWorkday(new Date(2030, 1, 4), calendar)).assertFalse();
      expect(isChinaWorkday(new Date(2030, 1, 6), calendar)).assertTrue();
      expect(coveredHolidayYears(parseHolidayCalendar('[')).length).assertEqual(0);
    });

    it('usesWeekdaysWhenNoYearIsCovered', 0, (): void => {
      expect(isChinaWorkday(new Date(2030, 0, 1))).assertTrue();
      expect(isChinaWorkday(new Date(2030, 0, 5))).assertFalse();
    });

    it('appliesTheSameCalendarToRecurringWorkdays', 0, (): void => {
      const row = createDefaultRecurringRow('workday', '2026-02-13T09:00:00');
      row.repeatMode = RepeatMode.WORKDAY;
      row.scheduleTime = '09:00';
      expect(computeNextTrigger(row, new Date(2026, 1, 13, 10))).assertEqual('2026-02-14T09:00:00');
      expect(computeNextTrigger(row, new Date(2026, 1, 14, 10))).assertEqual('2026-02-24T09:00:00');
      expect(computeNextTrigger(row, new Date(2030, 0, 4, 10))).assertEqual('2030-01-07T09:00:00');
    });
  });
}
