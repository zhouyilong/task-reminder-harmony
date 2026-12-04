import { afterEach, describe, expect, it } from '@ohos/hypium';
import {
  addDays, addMinutes, compareBusinessDateTime, fixNow, formatChatTimestamp, formatDate, formatDateTime,
  formatRelativeBusinessTime, formatTimeHM, isOverdue, isToday, monthsAgoCutoff, now, nowString,
  parseBusinessDateTime, parseUtcIso
} from '../main/ets/common/time';
import {
  computeNextTrigger, describeRepeatMode, earliestWeekdayFromMask, effectiveRecurringTrigger, isQuietTime,
  weekdayMaskToLabels, weekdaysToMask
} from '../main/ets/common/recurrence';
import { RepeatMode } from '../main/ets/models/kinds';
import { createDefaultRecurringRow } from '../main/ets/models/syncModels';

export default function timeTest(): void {
  describe('Time', () => {
    afterEach(() => {
      fixNow(null);
    });

    it('parsesLocalBusinessTimeAndValidatesCalendarFields', 0, () => {
      const date = parseBusinessDateTime(' 2028-02-29T07:08:09.123 ');
      expect(date?.getMilliseconds()).assertEqual(123);
      expect(date !== null && formatDateTime(date)).assertEqual('2028-02-29T07:08:09');
      expect(compareBusinessDateTime('2028-02-29T07:08', '2028-02-29T07:08:00.000')).assertEqual(0);
      expect(compareBusinessDateTime('2028-02-29T07:08:00.002', '2028-02-29T07:08:00.001')).assertEqual(1);
      expect(parseBusinessDateTime('2026-02-29T07:08')).assertNull();
      expect(parseBusinessDateTime('2026-03-01T24:00')).assertNull();
      expect(parseBusinessDateTime('2026-03-01T07:08:00Z')).assertNull();
    });

    it('convertsUtcChatTimestampsIntoTheLocalTimeZone', 0, () => {
      const utc = '2026-08-04T23:30:17.123Z';
      const local = new Date(Date.UTC(2026, 7, 4, 23, 30, 17, 123));
      expect(parseUtcIso(utc)?.getTime()).assertEqual(local.getTime());
      expect(parseUtcIso('2026-08-05T07:30:17.123+08:00')?.getTime()).assertEqual(local.getTime());
      expect(formatChatTimestamp(utc, local)).assertEqual(formatTimeHM(local));
      expect(formatChatTimestamp(utc, addDays(local, 1))).assertEqual('昨天 ' + formatTimeHM(local));
      expect(parseUtcIso('2026-02-30T07:08:00Z')).assertNull();
      expect(parseUtcIso('2026-08-04T23:30:17')).assertNull();
    });

    it('usesAnIsolatedClockAndClampsMonthEnd', 0, () => {
      const pinned = new Date(2028, 2, 31, 10, 15);
      fixNow(pinned);
      pinned.setFullYear(2000);
      now().setFullYear(2001);
      expect(nowString()).assertEqual('2028-03-31T10:15:00');
      expect(formatDate(addMinutes(now(), 900))).assertEqual('2028-04-01');
      expect(formatRelativeBusinessTime('2028-04-01T12:20')).assertEqual('明天 12:20');
      expect(isToday('2028-03-31T23:59')).assertTrue();
      expect(isOverdue('2028-03-31T10:14')).assertTrue();
      expect(isOverdue('2028-03-31T10:15')).assertFalse();
      expect(monthsAgoCutoff(1)).assertEqual('2028-02-29T10:15:00');
    });
  });

  describe('Recurrence', () => {
    it('computesIntervalDailyAndWeeklyAcrossTheCalendar', 0, () => {
      const row = createDefaultRecurringRow('interval');
      const base = new Date(2026, 7, 3, 17, 25);
      row.intervalMinutes = 15;
      row.startTime = '08:00';
      row.endTime = '17:30';
      expect(computeNextTrigger(row, base)).assertEqual('2026-08-04T08:00:00');

      row.repeatMode = RepeatMode.DAILY;
      row.scheduleTime = '17:25';
      expect(computeNextTrigger(row, base)).assertEqual('2026-08-04T17:25:00');

      row.repeatMode = RepeatMode.WEEKLY;
      row.scheduleWeekday = 7;
      expect(computeNextTrigger(row, base)).assertEqual('2026-08-09T17:25:00');
      row.scheduleWeekdays = weekdaysToMask([1, 3, 3, 7, 8]);
      expect(row.scheduleWeekdays).assertEqual(69);
      expect(earliestWeekdayFromMask(row.scheduleWeekdays)).assertEqual(1);
      expect(weekdayMaskToLabels(row.scheduleWeekdays).join(',')).assertEqual('周一,周三,周日');
      expect(computeNextTrigger(row, base)).assertEqual('2026-08-05T17:25:00');
    });

    it('computesWorkdaysAndAllMonthlyModes', 0, () => {
      const row = createDefaultRecurringRow('calendar');
      row.scheduleTime = '09:00';
      row.repeatMode = RepeatMode.WORKDAY;
      expect(computeNextTrigger(row, new Date(2026, 1, 13, 10))).assertEqual('2026-02-14T09:00:00');
      expect(computeNextTrigger(row, new Date(2026, 1, 14, 10))).assertEqual('2026-02-24T09:00:00');

      const base = new Date(2026, 1, 20, 10);
      row.repeatMode = RepeatMode.MONTHLY;
      row.scheduleDay = 31;
      expect(computeNextTrigger(row, base)).assertEqual('2026-02-28T09:00:00');
      row.repeatMode = RepeatMode.MONTHLY_LAST_DAY;
      expect(computeNextTrigger(row, base)).assertEqual('2026-02-28T09:00:00');
      row.repeatMode = RepeatMode.MONTHLY_LAST_WORKDAY;
      expect(computeNextTrigger(row, base)).assertEqual('2026-02-28T09:00:00');
      expect(computeNextTrigger(row, new Date(2026, 4, 22, 10))).assertEqual('2026-05-29T09:00:00');
    });

    it('computesCronFieldsAndRejectsInvalidSchedules', 0, () => {
      const row = createDefaultRecurringRow('cron');
      const base = new Date(2026, 7, 7, 9, 30);
      row.repeatMode = RepeatMode.CRON;
      row.cronExpression = '*/15 9-10 * * 1-5';
      expect(computeNextTrigger(row, base)).assertEqual('2026-08-07T09:45:00');
      row.cronExpression = '0 9 * * 7';
      expect(computeNextTrigger(row, base)).assertEqual('2026-08-09T09:00:00');
      row.cronExpression = '15 30 9 29 FEB ? 2028';
      expect(computeNextTrigger(row, base)).assertEqual('2028-02-29T09:30:15');
      row.cronExpression = '*/0 9 * * *';
      expect(computeNextTrigger(row, base)).assertNull();
    });

    it('respectsEndConditionsTemporaryTriggersAndQuietHours', 0, () => {
      const row = createDefaultRecurringRow('temporary', '2026-08-07T09:00:00');
      const base = new Date(2026, 7, 7, 9);
      row.repeatMode = RepeatMode.DAILY;
      row.scheduleTime = '09:00';
      row.endsOn = '2026-08-08';
      expect(computeNextTrigger(row, base)).assertEqual('2026-08-08T09:00:00');
      expect(computeNextTrigger(row, addDays(base, 1))).assertNull();
      row.tempTrigger = '2026-08-07T09:15:00';
      row.tempReplaces = row.nextTrigger;
      expect(effectiveRecurringTrigger(row)).assertEqual(row.tempTrigger);
      row.tempReplaces = '2026-08-08T09:00:00';
      expect(effectiveRecurringTrigger(row)).assertEqual(row.nextTrigger);
      row.remainingCount = 0;
      expect(computeNextTrigger(row, base)).assertNull();
      expect(effectiveRecurringTrigger(row)).assertEqual(row.tempTrigger);
      row.repeatMode = 'BIWEEKLY';
      expect(effectiveRecurringTrigger(row)).assertNull();
      expect(computeNextTrigger(row, base)).assertNull();
      expect(describeRepeatMode(row.repeatMode)).assertContain('BIWEEKLY');
      expect(isQuietTime('22:00', '08:00', new Date(2026, 7, 7, 22))).assertTrue();
      expect(isQuietTime('22:00', '08:00', new Date(2026, 7, 8, 8))).assertFalse();
      expect(isQuietTime('08:00', '08:00', new Date(2026, 7, 8, 8))).assertFalse();
    });
  });
}
