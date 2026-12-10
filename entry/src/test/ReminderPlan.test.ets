import { describe, expect, it } from '@ohos/hypium';
import { normalizeReviewPrefs, ReviewState } from '../main/ets/common/review';
import {
  findReminderOccurrence, foregroundReminderDelay, isForegroundReminderDue, MIN_REMINDER_NOTIFICATION_ID,
  OFFWORK_REVIEW_KEY, offworkReviewPlan, reminderOccurrenceKey, parseReminderPlanTarget, pendingTaskReminderCursor,
  recurringReminderPlans, ReminderNotificationIds, ReminderPlan, taskReminderPlans
} from '../main/ets/services/reminder/ReminderPlanUtils';
import { RepeatMode, TaskStatus } from '../main/ets/models/kinds';
import { createDefaultRecurringRow, createDefaultTaskRow } from '../main/ets/models/syncModels';

function planAt(hour: number): ReminderPlan {
  return {
    key: 'task:sample',
    triggerAt: `2028-03-01T${hour}:00:00`,
    date: new Date(2028, 2, 1, hour),
    title: '待办提醒',
    content: '待办内容'
  };
}

export default function reminderPlanTest(): void {
  describe('ReminderPlan', (): void => {
    it('suppressesStaleHolidayOccurrencesAndTheirAdvanceReminders', 0, (): void => {
      const ref = new Date(2027, 1, 1);
      const row = createDefaultRecurringRow('workday-only', '2027-01-01T09:00:00');
      row.repeatMode = RepeatMode.MONTHLY;
      row.scheduleDay = 5;
      row.scheduleTime = '09:00';
      row.nextTrigger = '2027-02-05T09:00:00';
      row.repeatOptions = '{"advanceDays":2,"workdayOnly":true}';
      expect(recurringReminderPlans(row, ref).length).assertEqual(0);
      row.repeatOptions = '{"advanceDays":2}';
      expect(recurringReminderPlans(row, ref).length).assertEqual(2);
      row.repeatOptions = '{"advanceDays":2,"workdayOnly":true}';
      row.scheduleDay = 14;
      row.nextTrigger = '2027-02-14T09:00:00';
      const plans = recurringReminderPlans(row, ref);
      expect(plans.length).assertEqual(2);
      expect(plans[0].triggerAt).assertEqual('2027-02-14T09:00:00');
      expect(plans[1].triggerAt).assertEqual('2027-02-12T09:00:00');
    });

    it('assignsStablePositiveIdsInTheReminderRange', 0, (): void => {
      const ids = new ReminderNotificationIds();
      const nextSession = new ReminderNotificationIds();
      const taskId = ids.forKey('task:sample');
      const recurringId = ids.forKey('recurring:sample');
      expect(Number.isInteger(taskId)).assertTrue();
      expect(taskId >= MIN_REMINDER_NOTIFICATION_ID && taskId <= 2147483646).assertTrue();
      expect(recurringId !== taskId).assertTrue();
      expect(ids.forKey('task:sample')).assertEqual(taskId);
      expect(nextSession.forKey('task:sample')).assertEqual(taskId);
    });

    it('resolvesHashCollisionsWithoutChangingAssignedIds', 0, (): void => {
      const ids = new ReminderNotificationIds();
      const otherIds = new ReminderNotificationIds();
      const firstKey = 'task:jyxpfz';
      const secondKey = 'task:1n9p3qd';
      const firstId = ids.forKey(firstKey);
      expect(otherIds.forKey(secondKey)).assertEqual(firstId);
      const secondId = ids.forKey(secondKey);
      expect(secondId !== firstId).assertTrue();
      expect(ids.forKey(firstKey)).assertEqual(firstId);
      expect(ids.forKey(secondKey)).assertEqual(secondId);
    });

    it('firesOnOrAfterTheDeadlineOnlyOncePerOccurrence', 0, (): void => {
      const first = planAt(10);
      const later = planAt(11);
      const fired = new Set<string>();
      const deadline = first.date.getTime();
      expect(isForegroundReminderDue(first, deadline - 1, fired)).assertFalse();
      expect(isForegroundReminderDue(first, deadline, fired)).assertTrue();
      expect(isForegroundReminderDue(first, deadline + 1, fired)).assertTrue();
      fired.add(reminderOccurrenceKey(first));
      expect(isForegroundReminderDue(first, deadline + 1, fired)).assertFalse();
      expect(isForegroundReminderDue(later, later.date.getTime(), fired)).assertTrue();
    });

    it('capsLongWaitsAndRecalculatesFromTheCurrentTime', 0, (): void => {
      const plan = planAt(10);
      const deadline = plan.date.getTime();
      expect(foregroundReminderDelay(plan, deadline - 60001)).assertEqual(60000);
      expect(foregroundReminderDelay(plan, deadline - 1700)).assertEqual(1700);
      expect(foregroundReminderDelay(plan, deadline)).assertEqual(0);
      expect(foregroundReminderDelay(plan, deadline + 25)).assertEqual(0);
    });

    it('makesIndependentPlansAndKeepsTheOrdinalWhenTheCursorAdvances', 0, () => {
      const task = createDefaultTaskRow('sample', '2026-12-01T08:00:00');
      task.dueAt = '2026-12-07T15:00:00';
      task.reminderTime = '2026-12-07T14:00:00';
      task.reminderOffsets = '[10,60,0]';
      const plans = taskReminderPlans(task);
      expect(plans.map<string>((plan: ReminderPlan): string => plan.key).join(','))
        .assertEqual('task:sample@60,task:sample@10,task:sample@0');
      expect(plans[1].title).assertEqual('待办提醒（第 2/3 次）');
      expect(plans[1].triggerAt).assertEqual('2026-12-07T14:50:00');
      expect(parseReminderPlanTarget(plans[1].key)?.id).assertEqual('sample');
      expect(parseReminderPlanTarget(plans[1].key)?.offset).assertEqual(10);
      const ref = new Date(2026, 11, 7, 14);
      task.reminderTime = pendingTaskReminderCursor(task, ref);
      expect(task.reminderTime).assertEqual('2026-12-07T14:50:00');
      expect(pendingTaskReminderCursor(task, ref)).assertNull();
      expect(findReminderOccurrence(taskReminderPlans(task), plans[0])?.triggerAt).assertEqual(plans[0].triggerAt);
      task.dueAt = '2026-12-08T15:00:00';
      expect(pendingTaskReminderCursor(task, ref)).assertEqual('2026-12-08T14:00:00');
      expect(findReminderOccurrence(taskReminderPlans(task), plans[0])).assertNull();
      task.status = TaskStatus.COMPLETED;
      expect(taskReminderPlans(task).length).assertEqual(0);
      expect(pendingTaskReminderCursor(task, ref)).assertNull();
      task.status = TaskStatus.PENDING;
      task.reminderOffsets = null;
      expect(taskReminderPlans(task)[0].key).assertEqual('task:sample');
      expect(parseReminderPlanTarget('task:sample')?.offset).assertNull();
    });

    it('plansAnnualAndAdvanceOccurrencesWithIndependentKeysAndAnniversaries', 0, () => {
      const row = createDefaultRecurringRow('birthday', '2026-01-01T08:00:00');
      row.description = '纪念日';
      row.repeatMode = RepeatMode.YEARLY;
      row.nextTrigger = '2026-12-10T09:00:00';
      row.repeatOptions = '{"month":12,"sinceYear":2016,"advanceDays":3}';
      const ref = new Date(2026, 11, 5);
      const plans = recurringReminderPlans(row, ref);
      expect(plans.length).assertEqual(2);
      expect(plans[0].key).assertEqual('recurring:birthday');
      expect(plans[0].content).assertEqual('纪念日（第 10 周年）');
      expect(plans[1].key).assertEqual('recurring:birthday#advance');
      expect(plans[1].title).assertEqual('提前提醒');
      expect(plans[1].content).assertEqual('还有 3 天 · 2026-12-10 · 纪念日（第 10 周年）');
      expect(plans[1].triggerAt).assertEqual('2026-12-07T09:00:00');
      expect(parseReminderPlanTarget(plans[1].key)?.id).assertEqual('birthday');
      expect(parseReminderPlanTarget(plans[1].key)?.advance).assertTrue();
      expect(parseReminderPlanTarget(plans[0].key)?.advance).assertFalse();
      const ids = new ReminderNotificationIds();
      expect(ids.forKey(plans[0].key) === ids.forKey(plans[1].key)).assertFalse();
      row.tempTrigger = '2026-12-09T09:00:00';
      row.tempReplaces = row.nextTrigger;
      expect(recurringReminderPlans(row, ref).length).assertEqual(1);
      expect(findReminderOccurrence(recurringReminderPlans(row, ref), plans[1])).assertNull();
      row.isPaused = true;
      expect(recurringReminderPlans(row, ref).length).assertEqual(0);
    });

    it('plansOffworkReviewOnMakeupDaysAndSkipsAlreadyViewedDays', 0, (): void => {
      const prefs = normalizeReviewPrefs({ offworkTime: '18:00' });
      const state: ReviewState = { daily: '', weekly: '' };
      const ref = new Date(2026, 1, 14, 17);
      const first = offworkReviewPlan(prefs, state, ref);
      expect(first?.key).assertEqual(OFFWORK_REVIEW_KEY);
      expect(first?.title).assertEqual('今日回顾');
      expect(first?.triggerAt).assertEqual('2026-02-14T18:00:00');
      expect(parseReminderPlanTarget(OFFWORK_REVIEW_KEY)).assertNull();
      state.daily = '2026-02-14';
      expect(offworkReviewPlan(prefs, state, ref)?.triggerAt).assertEqual('2026-02-24T18:00:00');
      prefs.workdaysOnly = false;
      expect(offworkReviewPlan(prefs, state, ref)?.triggerAt).assertEqual('2026-02-15T18:00:00');
      prefs.offworkTime = '';
      expect(offworkReviewPlan(prefs, state, ref)).assertNull();
    });
  });
}
