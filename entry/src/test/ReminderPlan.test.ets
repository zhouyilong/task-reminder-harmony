import { describe, expect, it } from '@ohos/hypium';
import {
  foregroundReminderDelay, isForegroundReminderDue, MIN_REMINDER_NOTIFICATION_ID, reminderOccurrenceKey,
  ReminderNotificationIds, ReminderPlan
} from '../main/ets/services/reminder/ReminderPlanUtils';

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
  });
}
