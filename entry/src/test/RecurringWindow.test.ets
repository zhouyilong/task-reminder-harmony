import { describe, expect, it } from '@ohos/hypium';
import { MAX_AGENT_REMINDER_SLOTS } from '../main/ets/common/constants';
import { effectiveRecurringTrigger, recurringForDisplay } from '../main/ets/common/recurrence';
import { RepeatMode, TaskStatus } from '../main/ets/models/kinds';
import { createDefaultRecurringRow, SyncRecurringTaskRow } from '../main/ets/models/syncModels';
import {
  currentRecurringOccurrence, parseReminderPlanTarget, projectedRecurringPlans, reminderOccurrenceKey,
  ReminderPlan, reminderPlanTargetUri
} from '../main/ets/services/reminder/ReminderPlanUtils';

function daily(): SyncRecurringTaskRow {
  const row = createDefaultRecurringRow('daily', '2026-11-30T08:30:00');
  row.repeatMode = RepeatMode.DAILY;
  row.nextTrigger = '2026-12-01T09:00:00';
  row.scheduleTime = '09:00';
  return row;
}

export default function recurringWindowTest(): void {
  describe('RecurringWindow', (): void => {
    it('rollsAfterFiringAndKeepsIdentityAcrossDesktopAdvance', 0, () => {
      const row = daily();
      const before = projectedRecurringPlans(row, new Date(2026, 11, 1, 8));
      expect(before.length).assertEqual(MAX_AGENT_REMINDER_SLOTS);
      expect(new Set(before.map<string>((p: ReminderPlan): string => p.key)).size).assertEqual(before.length);
      const after = projectedRecurringPlans(row, before[0].date);
      expect(after[0].triggerAt).assertEqual('2026-12-02T09:00:00');
      expect(after[0].key).assertEqual(before[1].key);
      expect(parseReminderPlanTarget(after[0].key)?.id).assertEqual(row.id);
      expect(reminderPlanTargetUri(after[0].key)).assertEqual(reminderPlanTargetUri('recurring:daily'));
      expect(currentRecurringOccurrence(row, after[0])?.key).assertEqual(after[0].key);
      expect(row.nextTrigger).assertEqual('2026-12-01T09:00:00');
      row.nextTrigger = after[0].triggerAt;
      expect(reminderOccurrenceKey(projectedRecurringPlans(row, before[0].date)[0]))
        .assertEqual(reminderOccurrenceKey(after[0]));
      expect(currentRecurringOccurrence(row, before[0])).assertNull();
    });

    it('displaysTheProjectedTimeWithoutChangingTheEditorSource', 0, () => {
      const row = daily();
      row.remainingCount = 2;
      row.tempTrigger = '2026-12-01T08:40:00';
      row.tempReplaces = row.nextTrigger;
      const display = recurringForDisplay(row, new Date(2026, 11, 1, 8, 41));
      expect(effectiveRecurringTrigger(display)).assertEqual('2026-12-02T09:00:00');
      expect(effectiveRecurringTrigger(recurringForDisplay(row, new Date(2026, 11, 2, 9)))).assertNull();
      expect(row.nextTrigger).assertEqual('2026-12-01T09:00:00');
      expect(row.tempTrigger).assertEqual('2026-12-01T08:40:00');
    });

    it('respectsRemainingCountAndInclusiveEndAcrossRestarts', 0, () => {
      const row = daily();
      row.remainingCount = 3;
      const plans = projectedRecurringPlans(row, new Date(2026, 11, 2, 10));
      expect(plans.length).assertEqual(1);
      expect(plans[0].triggerAt).assertEqual('2026-12-03T09:00:00');
      expect(projectedRecurringPlans(row, plans[0].date).length).assertEqual(0);
      expect(row.remainingCount).assertEqual(3);
      row.endsOn = '2026-12-02';
      expect(projectedRecurringPlans(row, new Date(2026, 11, 1, 10)).length).assertEqual(1);
      row.remainingCount = 0;
      expect(projectedRecurringPlans(row, new Date(2026, 11, 1)).length).assertEqual(0);
    });

    it('dropsCancelledOrChangedOccurrencesAndNeverProjectsUnknownRules', 0, () => {
      const row = daily();
      const ref = new Date(2026, 11, 1, 10);
      const plan = projectedRecurringPlans(row, ref)[0];
      row.scheduleTime = '10:00';
      expect(currentRecurringOccurrence(row, plan)).assertNull();
      row.isPaused = true;
      expect(projectedRecurringPlans(row, ref).length).assertEqual(0);
      row.isPaused = false;
      row.status = TaskStatus.COMPLETED;
      expect(projectedRecurringPlans(row, ref).length).assertEqual(0);
      row.status = TaskStatus.PENDING;
      row.deletedAt = row.nextTrigger;
      expect(projectedRecurringPlans(row, ref).length).assertEqual(0);
      row.deletedAt = null;
      row.repeatMode = 'FUTURE';
      row.tempTrigger = '2026-12-03T10:00:00';
      expect(projectedRecurringPlans(row, ref).length).assertEqual(0);
    });

    it('countsAReplacementOnlyOnceAndMergesTemporaryDuplicates', 0, () => {
      const row = daily();
      row.remainingCount = 3;
      row.tempTrigger = '2026-12-02T08:45:00';
      row.tempReplaces = '2026-12-02T09:00:00';
      const plans = projectedRecurringPlans(row, new Date(2026, 11, 1));
      expect(plans.length).assertEqual(3);
      expect(plans[1].triggerAt).assertEqual(row.tempTrigger);
      expect(projectedRecurringPlans(row, plans[1].date)[0].triggerAt).assertEqual('2026-12-03T09:00:00');
      row.tempReplaces = null;
      expect(projectedRecurringPlans(row, new Date(2026, 11, 1)).length).assertEqual(4);
      row.tempTrigger = row.nextTrigger;
      expect(projectedRecurringPlans(row, new Date(2026, 11, 1)).length).assertEqual(3);
    });

    it('keepsIntervalPhaseAndSkipsExpiredSlotsAtTheDailyBoundary', 0, () => {
      const row = createDefaultRecurringRow('interval', '2026-12-01T09:05:00');
      row.intervalMinutes = 15;
      const ref = new Date(2026, 11, 1, 10, 6);
      expect(projectedRecurringPlans(row, ref)[0].triggerAt).assertEqual('2026-12-01T10:20:00');
      row.startTime = '09:05';
      row.endTime = '10:05';
      row.remainingCount = 6;
      const plans = projectedRecurringPlans(row, ref);
      expect(plans.length).assertEqual(1);
      expect(plans[0].triggerAt).assertEqual('2026-12-02T09:05:00');
      expect(projectedRecurringPlans(row, plans[0].date).length).assertEqual(0);
    });

    it('continuesBeyondQuietHoursWithoutResettingPhaseOrCount', 0, () => {
      const row = createDefaultRecurringRow('quiet', '2026-12-01T22:01:00');
      row.intervalMinutes = 5;
      const ref = new Date(2026, 11, 1, 22);
      const plans = projectedRecurringPlans(row, ref, 25, '22:00', '07:00');
      expect(plans.length).assertEqual(25);
      expect(plans[0].triggerAt).assertEqual('2026-12-02T07:01:00');
      row.remainingCount = 108;
      expect(projectedRecurringPlans(row, ref, 25, '22:00', '07:00').length).assertEqual(0);
      expect(projectedRecurringPlans(daily(), ref, 25, '08:00', '10:00').length).assertEqual(0);
    });

    it('rollsAdvanceMessagesAndSuppressesReplacedAdvance', 0, () => {
      const row = daily();
      row.repeatMode = RepeatMode.MONTHLY;
      row.scheduleDay = 1;
      row.repeatOptions = '{"advanceDays":2}';
      const ref = new Date(2026, 11, 2);
      const plans = projectedRecurringPlans(row, ref, 2);
      expect(plans[0].triggerAt).assertEqual('2026-12-30T09:00:00');
      expect(parseReminderPlanTarget(plans[0].key)?.advance).assertTrue();
      expect(parseReminderPlanTarget(plans[0].key)?.id).assertEqual('daily');
      expect(currentRecurringOccurrence(row, plans[0])?.key).assertEqual(plans[0].key);
      expect(plans[1].triggerAt).assertEqual('2027-01-01T09:00:00');
      row.tempTrigger = '2027-01-01T08:45:00';
      row.tempReplaces = plans[1].triggerAt;
      expect(currentRecurringOccurrence(row, plans[0])).assertNull();
    });
  });
}
