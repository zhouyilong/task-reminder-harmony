import { describe, expect, it } from '@ohos/hypium';
import { daysUntil, dueCountdown, recurringCountdown } from '../main/ets/common/countdown';
import { RepeatMode, RepeatModeValue } from '../main/ets/models/kinds';
import { createDefaultRecurringRow } from '../main/ets/models/syncModels';

export default function countdownTest(): void {
  describe('Countdown', (): void => {
    const ref = new Date(2026, 2, 7, 23, 59);
    it('usesCalendarDaysAcrossClockChangesAndRejectsInvalidDates', 0, (): void => {
      expect(daysUntil('2026-03-08T00:00:00', ref)).assertEqual(1);
      expect(daysUntil('2026-03-09', ref)).assertEqual(2);
      expect(daysUntil('2026-02-30', ref)).assertNull();
      expect(daysUntil(undefined, ref)).assertNull();
    });

    it('labelsOverdueTodayTomorrowAndUpcomingDeadlines', 0, (): void => {
      const overdue = dueCountdown('2026-03-05T23:59:00', ref);
      expect(overdue?.label).assertEqual('已逾期 2 天');
      expect(overdue?.tone).assertEqual('overdue');
      expect(overdue?.days).assertEqual(-2);
      expect(dueCountdown('2026-03-07T00:00:00', ref)?.label).assertEqual('今天到期');
      expect(dueCountdown('2026-03-07', ref)?.tone).assertEqual('today');
      expect(dueCountdown('2026-03-08', ref)?.label).assertEqual('明天到期');
      expect(dueCountdown('2026-03-14', ref)?.tone).assertEqual('soon');
      expect(dueCountdown('2026-03-15', ref)?.label).assertEqual('还剩 8 天');
      expect(dueCountdown('2026-03-15', ref)?.tone).assertEqual('later');
      expect(dueCountdown(null, ref)).assertNull();
    });

    it('limitsRecurringCountdownsToLongPeriodModes', 0, (): void => {
      const row = createDefaultRecurringRow('countdown');
      row.nextTrigger = '2026-03-10T10:00:00';
      const modes: RepeatModeValue[] = [
        RepeatMode.MONTHLY, RepeatMode.MONTHLY_LAST_DAY, RepeatMode.MONTHLY_LAST_WORKDAY,
        RepeatMode.EVERY_N_MONTHS, RepeatMode.YEARLY, RepeatMode.LUNAR_YEARLY
      ];
      for (const mode of modes) {
        row.repeatMode = mode;
        expect(recurringCountdown(row, ref)).assertEqual('3 天后');
      }
      row.nextTrigger = '2026-03-07T10:00:00';
      expect(recurringCountdown(row, ref)).assertEqual('今天');
      row.nextTrigger = '2026-03-08T10:00:00';
      expect(recurringCountdown(row, ref)).assertEqual('明天');
      row.isPaused = true;
      expect(recurringCountdown(row, ref)).assertEqual('');
      row.isPaused = false;
      row.repeatMode = RepeatMode.EVERY_N_WEEKS;
      expect(recurringCountdown(row, ref)).assertEqual('');
    });
  });
}
