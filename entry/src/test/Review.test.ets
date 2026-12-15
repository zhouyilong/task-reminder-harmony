import { describe, expect, it } from '@ohos/hypium';
import { isChinaWorkday } from '../main/ets/common/holidays';
import {
  advanceReviewState, buildReviewData, isReviewEmpty, nextOffworkTrigger, normalizeReviewPrefs, parseReviewState,
  pendingReview, ReviewBuildInput, ReviewRequest, reviewSubtitle, reviewTitle
} from '../main/ets/common/review';
import { formatDateTime } from '../main/ets/common/time';
import { ReminderAction, ReminderKind, RepeatMode, TaskStatus, TimeSessionKind } from '../main/ets/models/kinds';
import { createDefaultRecordRow, createDefaultRecurringRow, createDefaultTaskRow, createDefaultTimeSessionRow,
  SyncTaskRow } from '../main/ets/models/syncModels';

const MONDAY = new Date(2026, 11, 7, 18);
const LAST_WEEK: ReviewRequest = { scope: 'week', key: '2026-11-30' };

export default function reviewTest(): void {
  describe('Review', (): void => {
    it('normalizesClockAndPreservesMonotonicReadState', 0, (): void => {
      expect(normalizeReviewPrefs({ offworkTime: ' 9:05:01 ' }).offworkTime).assertEqual('09:05');
      expect(normalizeReviewPrefs({ offworkTime: '24:00' }).offworkTime).assertEqual('');
      expect(normalizeReviewPrefs(null).weekly).assertTrue();
      let state = parseReviewState('{"daily":"2026-12-07","weekly":"2026-02-30"}');
      state = advanceReviewState(state, 'day', '2026-12-06');
      state = advanceReviewState(state, 'week', '2026-11-30');
      state = advanceReviewState(state, 'week', 'not-a-date');
      expect(state.daily).assertEqual('2026-12-07');
      expect(state.weekly).assertEqual('2026-11-30');
    });

    it('prioritizesLastWeekThenTodayThenYesterday', 0, (): void => {
      const prefs = normalizeReviewPrefs({ offworkTime: '18:00' });
      const initial = parseReviewState(null);
      expect(pendingReview(prefs, initial, MONDAY, true)?.scope).assertEqual('week');
      expect(pendingReview(prefs, initial, MONDAY, true)?.key).assertEqual('2026-11-30');
      const weeklyRead = advanceReviewState(initial, 'week', '2026-11-30');
      expect(pendingReview(prefs, weeklyRead, MONDAY, true)?.key).assertEqual('2026-12-07');
      expect(pendingReview(prefs, weeklyRead, new Date(2026, 11, 7, 17, 59), true)?.key).assertEqual('2026-12-06');
      const todayRead = advanceReviewState(weeklyRead, 'day', '2026-12-07');
      expect(pendingReview(prefs, todayRead, new Date(2026, 11, 8, 9), true)).assertNull();
    });

    it('looksAheadAcrossSpringFestivalAndHonorsMakeupDays', 0, (): void => {
      const prefs = normalizeReviewPrefs({ offworkTime: '18:00', weekly: false, onFirstOpen: false });
      const initial = parseReviewState(null);
      const makeup = new Date(2026, 1, 14, 18);
      const holiday = new Date(2026, 1, 16, 18);
      expect(pendingReview(prefs, initial, makeup, isChinaWorkday(makeup))?.key).assertEqual('2026-02-14');
      expect(pendingReview(prefs, initial, holiday, isChinaWorkday(holiday))).assertNull();
      const next = nextOffworkTrigger(prefs, makeup);
      expect(next === null ? '' : formatDateTime(next)).assertEqual('2026-02-24T18:00:00');
      const noDates = nextOffworkTrigger(prefs, makeup, (_date: Date): boolean => false);
      expect(noDates).assertNull();
      prefs.workdaysOnly = false;
      expect(pendingReview(prefs, initial, holiday, false)?.key).assertEqual('2026-02-16');
    });

    it('buildsEmptyReviewWithoutMarkingAnythingRead', 0, (): void => {
      const empty: ReviewBuildInput = { now: MONDAY, tasks: [], recurringTasks: [], records: [], sessions: [] };
      const data = buildReviewData(LAST_WEEK, empty);
      expect(isReviewEmpty(data)).assertTrue();
      expect(data.handledRate).assertNull();
      expect(data.buckets.length).assertEqual(7);
      expect(reviewTitle(LAST_WEEK, MONDAY)).assertEqual('上周回顾');
      expect(reviewSubtitle(LAST_WEEK)).assertEqual('11/30 - 12/06');
    });

    it('keepsCompletedNotesAndExcludesOpenNotesFromOverdueAndPlan', 0, (): void => {
      const overdue = createDefaultTaskRow('overdue-note', '2026-11-30T09:00:00');
      overdue.isNote = true;
      overdue.dueAt = '2026-12-01T09:00:00';
      const upcoming = createDefaultTaskRow('upcoming-note', overdue.createdAt);
      upcoming.isNote = true;
      upcoming.dueAt = '2026-12-08T09:00:00';
      const completed = createDefaultTaskRow('completed-note', overdue.createdAt);
      completed.isNote = true;
      completed.status = TaskStatus.COMPLETED;
      completed.completedAt = '2026-12-02T09:00:00';
      const input: ReviewBuildInput = {
        now: MONDAY, tasks: [overdue, upcoming, completed], recurringTasks: [], records: [], sessions: []
      };
      const data = buildReviewData(LAST_WEEK, input);
      expect(data.overdueTotal).assertEqual(0);
      expect(data.planTotal).assertEqual(0);
      expect(data.completedTotal).assertEqual(1);
      expect(data.completed[0].id).assertEqual(completed.id);
    });

    it('buildsWeeklyCountsTruncatedListsAndEarliestRecurringPlan', 0, (): void => {
      const tasks: SyncTaskRow[] = [];
      for (let index = 0; index < 10; index++) {
        const task = createDefaultTaskRow('done-' + index, '2026-11-30T08:00:00');
        task.status = TaskStatus.COMPLETED;
        task.completedAt = '2026-12-01T10:00:00';
        task.tags = '工作';
        task.description = '现有任务标题';
        tasks.push(task);
      }
      for (let index = 0; index < 9; index++) {
        const task = createDefaultTaskRow('open-' + index, '2026-11-30T08:00:00');
        task.dueAt = '2026-12-07T12:00:00';
        tasks.push(task);
      }
      const recurring = createDefaultRecurringRow('daily', '2026-12-06T09:00:00');
      recurring.repeatMode = RepeatMode.DAILY;
      recurring.scheduleTime = '09:00';
      recurring.tags = '工作,健康';
      recurring.tempReplaces = '2026-12-07T09:00:00';
      recurring.tempTrigger = '2026-12-07T10:30:00';
      const done = createDefaultRecordRow('a', recurring.id, '2026-12-01T09:00:00');
      done.type = ReminderKind.RECURRING;
      done.action = ReminderAction.COMPLETED;
      const dismissed = createDefaultRecordRow('b', recurring.id, '2026-12-01T09:30:00');
      dismissed.type = ReminderKind.RECURRING;
      dismissed.action = ReminderAction.DISMISSED;
      const snoozed = createDefaultRecordRow('c', 'done-0', '2026-12-02T09:00:00');
      snoozed.action = ReminderAction.SNOOZED;
      const session = createDefaultTimeSessionRow('focus', '2026-12-06T23:59:59.123');
      session.taskId = 'done-0';
      session.durationSeconds = 1500;
      session.kind = TimeSessionKind.POMODORO;
      const input: ReviewBuildInput = {
        now: MONDAY, tasks: tasks, recurringTasks: [recurring, recurring], records: [done, dismissed, snoozed],
        sessions: [session]
      };
      const data = buildReviewData(LAST_WEEK, input);
      expect(isReviewEmpty(data)).assertFalse();
      expect(data.completed.length).assertEqual(8);
      expect(data.completedTotal).assertEqual(10);
      expect(data.overdue.length).assertEqual(8);
      expect(data.overdueTotal).assertEqual(9);
      expect(data.plan.length).assertEqual(8);
      expect(data.planTotal).assertEqual(10);
      expect(data.plan[0].key).assertEqual('recurring-daily');
      expect(data.plan[0].time).assertEqual('2026-12-07T10:30:00');
      expect(data.recurringDone).assertEqual(2);
      expect(data.buckets[1].completions).assertEqual(11);
      expect(data.reminderTotal).assertEqual(3);
      expect(data.handledRate).assertEqual(2 / 3);
      expect(data.topTags[0].tag).assertEqual('工作');
      expect(data.topTags[0].handledRate).assertEqual(2 / 3);
      expect(data.focusSeconds).assertEqual(1500);
      expect(data.pomodoros).assertEqual(1);
      expect(data.topFocus[0].title).assertEqual('现有任务标题');
      expect(data.planLabel).assertEqual('本周要做什么');
    });

    it('switchesBetweenTodayYesterdayAndLastWeekDistinctly', 0, (): void => {
      const ref = new Date(2026, 11, 14, 15, 30);
      const todayDone = createDefaultTaskRow('today-done', '2026-12-14T08:00:00');
      todayDone.status = TaskStatus.COMPLETED;
      todayDone.completedAt = '2026-12-14T10:00:00';
      todayDone.description = '今日完成任务';

      const yesterdayDone = createDefaultTaskRow('yesterday-done', '2026-12-13T08:00:00');
      yesterdayDone.status = TaskStatus.COMPLETED;
      yesterdayDone.completedAt = '2026-12-13T11:00:00';
      yesterdayDone.description = '昨日完成任务';

      const lastWeekDone = createDefaultTaskRow('week-done', '2026-12-09T08:00:00');
      lastWeekDone.status = TaskStatus.COMPLETED;
      lastWeekDone.completedAt = '2026-12-09T14:00:00';
      lastWeekDone.description = '上周完成任务';

      const tomorrowPlan = createDefaultTaskRow('tomorrow-plan', '2026-12-14T08:00:00');
      tomorrowPlan.dueAt = '2026-12-15T10:00:00';
      tomorrowPlan.description = '明日安排';

      const todayPlan = createDefaultTaskRow('today-plan', '2026-12-13T08:00:00');
      todayPlan.dueAt = '2026-12-14T18:00:00';
      todayPlan.description = '今日安排';

      const input: ReviewBuildInput = {
        now: ref,
        tasks: [todayDone, yesterdayDone, lastWeekDone, tomorrowPlan, todayPlan],
        recurringTasks: [],
        records: [],
        sessions: []
      };

      const todayData = buildReviewData({ scope: 'day', key: '2026-12-14' }, input);
      const yesterdayData = buildReviewData({ scope: 'day', key: '2026-12-13' }, input);
      const lastWeekData = buildReviewData({ scope: 'week', key: '2026-12-07' }, input);

      expect(todayData.completedTotal).assertEqual(1);
      expect(todayData.completed[0].id).assertEqual('today-done');
      expect(todayData.planLabel).assertEqual('明天要做什么');
      expect(todayData.plan[0].title).assertEqual('明日安排');
      expect(todayData.buckets.length).assertEqual(0);

      expect(yesterdayData.completedTotal).assertEqual(1);
      expect(yesterdayData.completed[0].id).assertEqual('yesterday-done');
      expect(yesterdayData.planLabel).assertEqual('今天要做什么');
      expect(yesterdayData.plan[0].title).assertEqual('今日安排');
      expect(yesterdayData.buckets.length).assertEqual(0);

      expect(lastWeekData.completedTotal).assertEqual(2);
      expect(lastWeekData.planLabel).assertEqual('本周要做什么');
      expect(lastWeekData.buckets.length).assertEqual(7);
      expect(lastWeekData.buckets[2].completions).assertEqual(1);
      expect(lastWeekData.buckets[6].completions).assertEqual(1);
    });
  });
}
