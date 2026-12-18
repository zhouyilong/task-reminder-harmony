import { describe, expect, it } from '@ohos/hypium';
import {
  computeNextTrigger, computeRecurringAdvanceTrigger, createDefaultRecurringDraft, effectiveRecurringTrigger,
  firstRecurringTriggerInRange, formatRecurringAnniversary, formatRecurringEnd, formatRecurringRule, formatRestPeriods,
  isAdvanceWorkdayRecurring, isRecurringEnded, isRestingTime, isTodoOnTriggerRecurring, isWorkdayOnlyRecurring,
  MAX_REPEAT_COUNT, maxAdvanceDays, monthKeyOf, nextRestPeriod, parseRepeatOptions, PreparedRecurringResult,
  prepareCreateRecurring, prepareResumeRecurring, prepareUpdateRecurring, previewRecurringAdvanceTrigger,
  RecurringDraft, recurringDraftFromRow, recurringDraftNeedsRepeatOptions, regularReminderWindow, REPEAT_MODE_OPTIONS,
  RestPeriod, serializeRepeatOptions, supportsTodoOnTrigger, supportsWorkdayOnly, upcomingRecurringTriggers,
  validateRecurringDraft, WEEKDAY_MASK_ALL, WEEKDAY_MASK_WORKDAYS, weekdaysToMask, weekMondayOf
} from '../main/ets/common/recurrence';
import { RepeatMode, RepeatModeValue, TaskStatus, TaskType } from '../main/ets/models/kinds';
import { createDefaultRecurringRow, SyncRecurringTaskRow } from '../main/ets/models/syncModels';

const RECURRING_ID: string = 'recurring-test';
const RECURRING_TIMESTAMP: string = '2026-02-13T10:15:00';

interface RecurringCreateCase {
  mode: RepeatModeValue;
  trigger: string;
  rule: string;
}

function recurringBase(): Date {
  return new Date(2026, 1, 13, 10, 15);
}

function dailyRecurringDraft(): RecurringDraft {
  const draft = createDefaultRecurringDraft();
  draft.description = '例行提醒';
  draft.repeatMode = RepeatMode.DAILY;
  return draft;
}

function requireRecurringRow(prepared: PreparedRecurringResult): SyncRecurringTaskRow {
  expect(prepared.error).assertNull();
  if (prepared.row === null) {
    throw new Error(prepared.error ?? '缺少循环提醒');
  }
  return prepared.row;
}

export default function recurringTest(): void {
  describe('RecurringDraft', () => {
    it('providesDefaultValuesAndAllModeOptionsInOrder', 0, () => {
      const draft = createDefaultRecurringDraft();
      expect(draft.description).assertEqual('');
      expect(draft.repeatMode).assertEqual(RepeatMode.INTERVAL_RANGE);
      expect(draft.intervalMinutes).assertEqual(60);
      expect(draft.startTime).assertEqual('08:00');
      expect(draft.endTime).assertEqual('17:30');
      expect(draft.scheduleTime).assertEqual('09:00');
      expect(draft.scheduleWeekdays).assertEqual(0x1f);
      expect(draft.scheduleDay).assertEqual(1);
      expect(draft.cronExpression).assertEqual('0 9 * * *');
      expect(draft.tagsText).assertEqual('');
      expect(draft.endsOn).assertEqual('');
      expect(draft.remainingCount).assertNull();
      const expectedModes: RepeatModeValue[] = [
        RepeatMode.INTERVAL_RANGE, RepeatMode.DAILY, RepeatMode.WORKDAY, RepeatMode.WEEKLY, RepeatMode.MONTHLY,
        RepeatMode.MONTHLY_LAST_DAY, RepeatMode.MONTHLY_LAST_WORKDAY, RepeatMode.YEARLY, RepeatMode.LUNAR_YEARLY,
        RepeatMode.EVERY_N_WEEKS, RepeatMode.EVERY_N_MONTHS, RepeatMode.CRON
      ];
      expect(REPEAT_MODE_OPTIONS.length).assertEqual(expectedModes.length);
      for (let index = 0; index < expectedModes.length; index++) {
        expect(REPEAT_MODE_OPTIONS[index].value).assertEqual(expectedModes[index]);
      }
    });

    it('readsStoredFieldsAndKeepsLegacyWeekdaysEditable', 0, () => {
      const row = createDefaultRecurringRow(RECURRING_ID, RECURRING_TIMESTAMP);
      row.description = '旧循环';
      row.repeatMode = RepeatMode.WEEKLY;
      row.intervalMinutes = 30;
      row.scheduleTime = '12:15';
      row.scheduleWeekday = 7;
      row.tags = 'one,二';
      row.endsOn = '2026-12-31T22:00:00';
      row.remainingCount = 0;
      const draft = recurringDraftFromRow(row);
      expect(draft.description).assertEqual(row.description);
      expect(draft.repeatMode).assertEqual(RepeatMode.WEEKLY);
      expect(draft.intervalMinutes).assertEqual(30);
      expect(draft.scheduleTime).assertEqual('12:15');
      expect(draft.scheduleWeekdays).assertEqual(0x40);
      expect(draft.endsOn).assertEqual('2026-12-31');
      expect(draft.remainingCount).assertEqual(0);
      expect(draft.tagsText).assertEqual(row.tags);
      expect(formatRecurringRule(row)).assertEqual('周日 12:15');

      row.scheduleWeekdays = 0x05;
      expect(recurringDraftFromRow(row).scheduleWeekdays).assertEqual(0x05);
      row.scheduleWeekdays = 0x80;
      row.scheduleWeekday = 8;
      row.endsOn = null;
      row.remainingCount = null;
      const fallback = recurringDraftFromRow(row);
      expect(fallback.scheduleWeekdays).assertEqual(WEEKDAY_MASK_WORKDAYS);
      expect(fallback.endsOn).assertEqual('');
      expect(fallback.remainingCount).assertNull();
    });

    it('validatesDescriptionsModesAndIntervalClocks', 0, () => {
      const draft = createDefaultRecurringDraft();
      draft.description = ' \t ';
      expect(validateRecurringDraft(draft)).assertEqual('请输入循环提醒内容');
      draft.description = '有效提醒';
      draft.repeatMode = 'BIWEEKLY';
      expect(validateRecurringDraft(draft)).assertEqual('未知的循环模式');
      draft.repeatMode = RepeatMode.INTERVAL_RANGE;
      draft.intervalMinutes = 0;
      expect(validateRecurringDraft(draft)).assertEqual('间隔分钟数必须大于 0');
      draft.intervalMinutes = Number.POSITIVE_INFINITY;
      expect(validateRecurringDraft(draft)).assertEqual('间隔分钟数必须大于 0');
      draft.intervalMinutes = 1;
      draft.startTime = '24:00';
      expect(validateRecurringDraft(draft)).assertEqual('开始和结束时间格式无效，应为 HH:MM');
      draft.startTime = '9:60';
      expect(validateRecurringDraft(draft)).assertEqual('开始和结束时间格式无效，应为 HH:MM');
      draft.startTime = '9:5';
      draft.endTime = '08:59';
      expect(validateRecurringDraft(draft)).assertEqual('开始时间不能晚于结束时间');
      draft.endTime = '09:05';
      expect(validateRecurringDraft(draft)).assertNull();
    });

    it('validatesCalendarModeFieldsAndCronPresence', 0, () => {
      const draft = dailyRecurringDraft();
      draft.scheduleTime = '';
      expect(validateRecurringDraft(draft)).assertEqual('触发时间格式无效，应为 HH:MM');
      draft.scheduleTime = '09:05';
      draft.repeatMode = RepeatMode.WEEKLY;
      draft.scheduleWeekdays = 0;
      expect(validateRecurringDraft(draft)).assertEqual('每周模式至少需要选择一天');
      draft.scheduleWeekdays = WEEKDAY_MASK_ALL + 2;
      expect(validateRecurringDraft(draft)).assertEqual('每周模式中的周几无效');
      draft.scheduleWeekdays = WEEKDAY_MASK_ALL;
      expect(validateRecurringDraft(draft)).assertNull();
      draft.repeatMode = RepeatMode.MONTHLY;
      const invalidDays: number[] = [0, 1.5, 32];
      for (const day of invalidDays) {
        draft.scheduleDay = day;
        expect(validateRecurringDraft(draft)).assertEqual('每月模式中的几号必须是 1 到 31 之间的整数');
      }
      draft.scheduleDay = 31;
      expect(validateRecurringDraft(draft)).assertNull();
      draft.repeatMode = RepeatMode.CRON;
      draft.cronExpression = '   ';
      expect(validateRecurringDraft(draft)).assertEqual('Cron 表达式不能为空');
    });

    it('validatesRealCalendarDatesAndIntegerRepeatCounts', 0, () => {
      const draft = dailyRecurringDraft();
      const invalidDates: string[] = ['2026-02-30', '2026-02-29', '2026-13-01', '2026-1-01', '2026-01-01T12:00:00'];
      for (const date of invalidDates) {
        draft.endsOn = date;
        expect(validateRecurringDraft(draft)).assertEqual('结束日期格式无效');
      }
      draft.endsOn = '2028-02-29';
      const invalidCounts: number[] = [-1, 1.5, MAX_REPEAT_COUNT + 1, Number.NaN];
      for (const count of invalidCounts) {
        draft.remainingCount = count;
        expect(validateRecurringDraft(draft)).assertEqual('次数需为 0 到 9999 之间的整数');
      }
      draft.remainingCount = MAX_REPEAT_COUNT;
      expect(validateRecurringDraft(draft)).assertNull();
      draft.remainingCount = 0;
      expect(validateRecurringDraft(draft)).assertNull();
    });
  });

  describe('RecurringPreparation', () => {
    it('createsAndEditsAnIntervalWithoutTimeBounds', 0, () => {
      const draft = createDefaultRecurringDraft();
      draft.description = '全天提醒';
      draft.startTime = '';
      draft.endTime = '';
      expect(validateRecurringDraft(draft)).assertNull();
      const created = requireRecurringRow(prepareCreateRecurring(draft, recurringBase(), RECURRING_ID));
      expect(created.startTime).assertNull();
      expect(created.endTime).assertNull();
      expect(created.nextTrigger).assertEqual('2026-02-13T11:15:00');

      const synced = createDefaultRecurringRow(RECURRING_ID, RECURRING_TIMESTAMP);
      synced.description = '桌面端同步的全天提醒';
      const edit = recurringDraftFromRow(synced);
      expect(edit.startTime).assertEqual('');
      expect(edit.endTime).assertEqual('');
      edit.description = '更新全天提醒';
      const updated = requireRecurringRow(prepareUpdateRecurring(synced, edit, recurringBase()));
      expect(updated.description).assertEqual('更新全天提醒');
      expect(updated.startTime).assertNull();
      expect(updated.endTime).assertNull();
      expect(updated.nextTrigger).assertEqual('2026-02-13T11:15:00');
    });

    it('acceptsEitherTimeBoundAndRejectsInvalidNonemptyClocks', 0, () => {
      const draft = createDefaultRecurringDraft();
      draft.description = '单侧时段';
      draft.startTime = ' 11:5 ';
      draft.endTime = ' \t ';
      const startOnly = requireRecurringRow(prepareCreateRecurring(draft, recurringBase(), RECURRING_ID));
      expect(startOnly.startTime).assertEqual('11:05');
      expect(startOnly.endTime).assertNull();
      expect(startOnly.nextTrigger).assertEqual('2026-02-13T11:05:00');

      draft.startTime = ' \t ';
      draft.endTime = ' 10:00 ';
      const endOnly = requireRecurringRow(prepareCreateRecurring(draft, recurringBase(), RECURRING_ID));
      expect(endOnly.startTime).assertNull();
      expect(endOnly.endTime).assertEqual('10:00');
      expect(endOnly.nextTrigger).assertEqual('2026-02-14T00:00:00');

      draft.startTime = '24:00';
      draft.endTime = '';
      expect(validateRecurringDraft(draft)).assertEqual('开始和结束时间格式无效，应为 HH:MM');
      draft.startTime = '';
      draft.endTime = ' 24:00 ';
      expect(validateRecurringDraft(draft)).assertEqual('开始和结束时间格式无效，应为 HH:MM');
    });

    it('trimsEndDatesBeforeValidationAndStorage', 0, () => {
      const draft = dailyRecurringDraft();
      draft.endsOn = ' 2026-02-14\t';
      const created = requireRecurringRow(prepareCreateRecurring(draft, recurringBase(), RECURRING_ID));
      expect(created.endsOn).assertEqual('2026-02-14');

      draft.endsOn = ' \t ';
      const updated = requireRecurringRow(prepareUpdateRecurring(created, draft, recurringBase()));
      expect(updated.endsOn).assertNull();

      draft.endsOn = ' 2026-02-30 ';
      expect(validateRecurringDraft(draft)).assertEqual('结束日期格式无效');
    });

    it('createsAllModesWithOnlyTheirScheduleFieldsAndNormalizesTags', 0, () => {
      const cases: RecurringCreateCase[] = [
        { mode: RepeatMode.INTERVAL_RANGE, trigger: '2026-02-13T11:15:00', rule: '每 60 分钟（08:05 - 17:03）' },
        { mode: RepeatMode.DAILY, trigger: '2026-02-14T09:05:00', rule: '每天 09:05' },
        { mode: RepeatMode.WORKDAY, trigger: '2026-02-14T09:05:00', rule: '法定工作日 09:05' },
        { mode: RepeatMode.WEEKLY, trigger: '2026-02-15T09:05:00', rule: '周三、周五、周日 09:05' },
        { mode: RepeatMode.MONTHLY, trigger: '2026-02-28T09:05:00', rule: '每月 31 日 09:05' },
        { mode: RepeatMode.MONTHLY_LAST_DAY, trigger: '2026-02-28T09:05:00', rule: '每月最后一天 09:05' },
        { mode: RepeatMode.MONTHLY_LAST_WORKDAY, trigger: '2026-02-28T09:05:00', rule: '每月最后一个工作日 09:05' },
        { mode: RepeatMode.CRON, trigger: '2026-02-14T09:05:00', rule: '5 9 * * *' }
      ];
      const draft = dailyRecurringDraft();
      draft.description = ' 例行提醒 ';
      draft.startTime = ' 8:5 ';
      draft.endTime = '17:3';
      draft.scheduleTime = '9:5:00';
      draft.scheduleWeekdays = weekdaysToMask([7, 3, 5]);
      draft.scheduleDay = 31;
      draft.cronExpression = ' 5 9 * * * ';
      draft.tagsText = ' #Work，＃复盘,,work， 每周，';
      for (const item of cases) {
        draft.repeatMode = item.mode;
        const row = requireRecurringRow(prepareCreateRecurring(draft, recurringBase(), RECURRING_ID, RECURRING_TIMESTAMP));
        expect(row.id).assertEqual(RECURRING_ID);
        expect(row.createdAt).assertEqual(RECURRING_TIMESTAMP);
        expect(row.updatedAt).assertEqual(RECURRING_TIMESTAMP);
        expect(row.type).assertEqual(TaskType.RECURRING);
        expect(row.status).assertEqual(TaskStatus.PENDING);
        expect(row.isPaused).assertFalse();
        expect(row.description).assertEqual('例行提醒');
        expect(row.repeatMode).assertEqual(item.mode);
        expect(row.tags).assertEqual('Work,复盘,每周');
        expect(row.nextTrigger).assertEqual(item.trigger);
        expect(row.endsOn).assertNull();
        expect(row.remainingCount).assertNull();
        expect(formatRecurringRule(row)).assertEqual(item.rule);
        const interval = item.mode === RepeatMode.INTERVAL_RANGE;
        const weekly = item.mode === RepeatMode.WEEKLY;
        const cron = item.mode === RepeatMode.CRON;
        if (interval) {
          expect(row.startTime).assertEqual('08:05');
          expect(row.endTime).assertEqual('17:03');
        } else {
          expect(row.startTime).assertNull();
          expect(row.endTime).assertNull();
        }
        if (weekly) {
          expect(row.scheduleWeekday).assertEqual(3);
          expect(row.scheduleWeekdays).assertEqual(0x54);
        } else {
          expect(row.scheduleWeekday).assertNull();
          expect(row.scheduleWeekdays).assertNull();
        }
        if (interval || cron) {
          expect(row.scheduleTime).assertNull();
        } else {
          expect(row.scheduleTime).assertEqual('09:05');
        }
        if (item.mode === RepeatMode.MONTHLY) {
          expect(row.scheduleDay).assertEqual(31);
        } else {
          expect(row.scheduleDay).assertNull();
        }
        if (cron) {
          expect(row.cronExpression).assertEqual('5 9 * * *');
        } else {
          expect(row.cronExpression).assertNull();
        }
      }
    });

    it('rejectsInvalidOrExhaustedCronSchedules', 0, () => {
      const draft = dailyRecurringDraft();
      draft.repeatMode = RepeatMode.CRON;
      const invalidSchedules: string[] = ['*/0 9 * * *', '0 0 9 1 1 * 2020'];
      for (const schedule of invalidSchedules) {
        draft.cronExpression = schedule;
        const prepared = prepareCreateRecurring(draft, recurringBase(), RECURRING_ID);
        expect(prepared.row).assertNull();
        expect(prepared.error).assertEqual('Cron 表达式无效或没有未来触发时间');
      }
    });

    it('rejectsCreationAfterTheEndConditionAndIncludesTheEndDay', 0, () => {
      const draft = dailyRecurringDraft();
      draft.remainingCount = 0;
      const exhausted = prepareCreateRecurring(draft, recurringBase(), RECURRING_ID);
      expect(exhausted.row).assertNull();
      expect(exhausted.error).assertEqual('提醒次数需大于 0');

      draft.remainingCount = 3;
      draft.endsOn = '2026-02-13';
      const expired = prepareCreateRecurring(draft, recurringBase(), RECURRING_ID);
      expect(expired.row).assertNull();
      expect(expired.error).assertEqual('结束日期早于第一次提醒（2026-02-14 09:00:00）');

      draft.endsOn = '2026-02-14';
      const row = requireRecurringRow(prepareCreateRecurring(draft, recurringBase(), RECURRING_ID));
      expect(row.nextTrigger).assertEqual('2026-02-14T09:00:00');
      expect(row.endsOn).assertEqual('2026-02-14');
      expect(row.remainingCount).assertEqual(3);
      expect(isRecurringEnded(row)).assertFalse();
    });

    it('reopensEndedRowsOnEditAndPreservesTheirHistoryAndTemporaryTrigger', 0, () => {
      const draft = dailyRecurringDraft();
      const existing = requireRecurringRow(prepareCreateRecurring(draft, recurringBase(), RECURRING_ID));
      existing.isPaused = true;
      existing.remainingCount = 0;
      existing.lastTriggered = '2026-02-13T09:00:00';
      existing.tempTrigger = '2026-02-15T10:00:00';
      existing.tempReplaces = '2026-02-15T09:00:00';
      existing.status = TaskStatus.COMPLETED;
      existing.completedAt = '2026-02-13T09:05:00';
      draft.repeatMode = RepeatMode.CRON;
      const row = requireRecurringRow(prepareUpdateRecurring(existing, draft, recurringBase()));
      expect(row.isPaused).assertFalse();
      expect(row.remainingCount).assertNull();
      expect(row.scheduleTime).assertNull();
      expect(row.cronExpression).assertEqual('0 9 * * *');
      expect(row.nextTrigger).assertEqual('2026-02-14T09:00:00');
      expect(row.id).assertEqual(existing.id);
      expect(row.createdAt).assertEqual(existing.createdAt);
      expect(row.updatedAt).assertEqual(existing.updatedAt);
      expect(row.lastTriggered).assertEqual(existing.lastTriggered);
      expect(row.tempTrigger).assertEqual(existing.tempTrigger);
      expect(row.tempReplaces).assertEqual(existing.tempReplaces);
      expect(row.status).assertEqual(existing.status);
      expect(row.completedAt).assertEqual(existing.completedAt);
      expect(existing.isPaused).assertTrue();
      expect(existing.repeatMode).assertEqual(RepeatMode.DAILY);
    });

    it('pausesRunningRowsWhenEditTightensTheEndAndKeepsManualPauses', 0, () => {
      const draft = dailyRecurringDraft();
      const existing = requireRecurringRow(prepareCreateRecurring(draft, recurringBase(), RECURRING_ID));
      draft.endsOn = '2026-02-13';
      const ended = requireRecurringRow(prepareUpdateRecurring(existing, draft, recurringBase()));
      expect(ended.isPaused).assertTrue();
      expect(ended.nextTrigger).assertEqual('2026-02-14T09:00:00');
      expect(isRecurringEnded(ended)).assertTrue();
      expect(computeNextTrigger(ended, recurringBase())).assertNull();

      draft.endsOn = '2026-02-15';
      const reopened = requireRecurringRow(prepareUpdateRecurring(ended, draft, recurringBase()));
      expect(reopened.isPaused).assertFalse();
      existing.isPaused = true;
      const manuallyPaused = requireRecurringRow(prepareUpdateRecurring(existing, draft, recurringBase()));
      expect(manuallyPaused.isPaused).assertTrue();
      expect(isRecurringEnded(manuallyPaused)).assertFalse();
    });

    it('recomputesTheNextTriggerBeforeCheckingWhetherResumeCanProceed', 0, () => {
      const draft = dailyRecurringDraft();
      draft.endsOn = '2026-02-14';
      const existing = requireRecurringRow(prepareCreateRecurring(draft, recurringBase(), RECURRING_ID));
      existing.isPaused = true;
      const later = new Date(2026, 1, 14, 10);
      expect(isRecurringEnded(existing)).assertFalse();
      const expired = prepareResumeRecurring(existing, later);
      expect(expired.row).assertNull();
      expect(expired.error).assertEqual('已到结束条件（到 2月14日），请先编辑结束条件');

      existing.endsOn = '2026-02-15';
      existing.remainingCount = 0;
      const exhausted = prepareResumeRecurring(existing, later);
      expect(exhausted.row).assertNull();
      expect(exhausted.error).assertEqual('已到结束条件（到 2月15日，剩 0 次），请先编辑结束条件');

      existing.remainingCount = 1;
      const resumed = requireRecurringRow(prepareResumeRecurring(existing, later));
      expect(resumed.isPaused).assertFalse();
      expect(resumed.nextTrigger).assertEqual('2026-02-15T09:00:00');
      expect(resumed.remainingCount).assertEqual(1);
      expect(existing.nextTrigger).assertEqual('2026-02-14T09:00:00');
      expect(existing.isPaused).assertTrue();
    });

    it('preservesUnknownModesAndRejectsEditingAndResumingThem', 0, () => {
      const existing = createDefaultRecurringRow(RECURRING_ID, RECURRING_TIMESTAMP);
      existing.repeatMode = 'BIWEEKLY';
      existing.isPaused = true;
      expect(recurringDraftFromRow(existing).repeatMode).assertEqual('BIWEEKLY');
      expect(formatRecurringRule(existing)).assertEqual('需升级（BIWEEKLY）');
      const updated = prepareUpdateRecurring(existing, dailyRecurringDraft(), recurringBase());
      const resumed = prepareResumeRecurring(existing, recurringBase());
      expect(updated.row).assertNull();
      expect(resumed.row).assertNull();
      expect(updated.error).assertEqual('该循环模式当前版本仅支持只读展示');
      expect(resumed.error).assertEqual(updated.error);
    });
  });

  describe('RecurringFormatting', () => {
    it('formatsOpenIntervalsAndMissingCron', 0, () => {
      const row = createDefaultRecurringRow(RECURRING_ID, RECURRING_TIMESTAMP);
      expect(formatRecurringRule(row)).assertEqual('每 60 分钟（00:00 - 23:59）');
      row.repeatMode = RepeatMode.CRON;
      expect(formatRecurringRule(row)).assertEqual('-');
    });

    it('formatsEndDateAndCountIndependentlyOrTogether', 0, () => {
      const row = createDefaultRecurringRow(RECURRING_ID, RECURRING_TIMESTAMP);
      const ref = recurringBase();
      expect(formatRecurringEnd(row, ref)).assertEqual('');
      row.remainingCount = 3;
      expect(formatRecurringEnd(row, ref)).assertEqual('剩 3 次');
      row.endsOn = '2026-12-31T23:59:00';
      expect(formatRecurringEnd(row, ref)).assertEqual('到 12月31日，剩 3 次');
      row.remainingCount = null;
      row.endsOn = '2027-01-15';
      expect(formatRecurringEnd(row, ref)).assertEqual('到 2027年1月15日');
      row.nextTrigger = '2027-01-16T00:00:00';
      expect(isRecurringEnded(row)).assertTrue();
      row.nextTrigger = '2027-01-15T23:59:59';
      expect(isRecurringEnded(row)).assertFalse();
    });

    it('clampsSolarAnniversariesAndRespectsThePreviewEndConditions', 0, () => {
      const base = new Date(2027, 0, 1);
      const draft = createDefaultRecurringDraft(base);
      draft.description = '公历周年';
      draft.repeatMode = RepeatMode.YEARLY;
      draft.scheduleMonth = 2;
      draft.scheduleDay = 29;
      draft.sinceYear = 2017;
      const row = requireRecurringRow(prepareCreateRecurring(draft, base, RECURRING_ID));
      expect(row.nextTrigger).assertEqual('2027-02-28T09:00:00');
      expect(formatRecurringAnniversary(row)).assertEqual('第 10 周年');
      expect(formatRecurringAnniversary(row, '2017-02-28T09:00:00')).assertEqual('');
      expect(upcomingRecurringTriggers(row, 3, base).join(','))
        .assertEqual('2027-02-28T09:00:00,2028-02-29T09:00:00,2029-02-28T09:00:00');
      row.endsOn = '2028-02-29';
      expect(upcomingRecurringTriggers(row, 5, base).length).assertEqual(2);
      row.remainingCount = 1;
      expect(upcomingRecurringTriggers(row, 5, base).length).assertEqual(1);
      row.remainingCount = 0;
      expect(upcomingRecurringTriggers(row, 5, base).length).assertEqual(0);
      draft.scheduleMonth = 4;
      draft.scheduleDay = 31;
      expect(validateRecurringDraft(draft)).assertEqual('4 月没有 31 日');
    });

    it('choosesLunarLeapOccurrencesAndFallsBackToTheRegularMonth', 0, () => {
      const base = new Date(2025, 5, 1);
      const draft = createDefaultRecurringDraft(base);
      draft.description = '农历周年';
      draft.repeatMode = RepeatMode.LUNAR_YEARLY;
      draft.scheduleMonth = 6;
      draft.scheduleDay = 1;
      draft.lunarIncludeLeap = true;
      const both = requireRecurringRow(prepareCreateRecurring(draft, base, RECURRING_ID));
      expect(upcomingRecurringTriggers(both, 3, base).join(','))
        .assertEqual('2025-06-25T09:00:00,2025-07-25T09:00:00,2026-07-14T09:00:00');
      draft.lunarLeap = true;
      const leap = requireRecurringRow(prepareCreateRecurring(draft, base, RECURRING_ID));
      expect(upcomingRecurringTriggers(leap, 2, base).join(','))
        .assertEqual('2025-07-25T09:00:00,2026-07-14T09:00:00');
      expect(parseRepeatOptions(leap.repeatOptions).includeLeap === undefined).assertTrue();
      draft.lunarLeap = false;
      draft.lunarIncludeLeap = false;
      draft.scheduleMonth = 12;
      draft.scheduleDay = 30;
      draft.sinceYear = 2000;
      const eve = requireRecurringRow(prepareCreateRecurring(draft, new Date(2026, 0, 1), RECURRING_ID));
      expect(eve.nextTrigger).assertEqual('2026-02-16T09:00:00');
      expect(formatRecurringAnniversary(eve)).assertEqual('第 25 周年');
      expect(computeNextTrigger(eve, new Date(2101, 2, 1))).assertNull();
    });

    it('anchorsAlternatingWeeksAcrossYearsAndSetsTheLegacyWeekday', 0, () => {
      const base = new Date(2026, 11, 1);
      const draft = createDefaultRecurringDraft(base);
      draft.description = '双周复盘';
      draft.repeatMode = RepeatMode.EVERY_N_WEEKS;
      draft.scheduleWeekdays = weekdaysToMask([4, 1]);
      draft.repeatInterval = 2;
      draft.anchorDate = '2026-12-09';
      const row = requireRecurringRow(prepareCreateRecurring(draft, base, RECURRING_ID));
      expect(weekMondayOf(new Date(2027, 0, 1))).assertEqual('2026-12-28');
      expect(parseRepeatOptions(row.repeatOptions).anchor).assertEqual('2026-12-07');
      expect(row.scheduleWeekday).assertEqual(1);
      expect(row.scheduleWeekdays).assertEqual(9);
      expect(upcomingRecurringTriggers(row, 5, base).join(',')).assertEqual(
        '2026-12-07T09:00:00,2026-12-10T09:00:00,2026-12-21T09:00:00,2026-12-24T09:00:00,2027-01-04T09:00:00');
      draft.repeatInterval = 53;
      expect(validateRecurringDraft(draft)).assertEqual('间隔需为 2 到 52 周');
    });

    it('anchorsMonthlyIntervalsAndClampsShortMonths', 0, () => {
      const base = new Date(2026, 11, 1);
      const draft = createDefaultRecurringDraft(base);
      draft.description = '每隔几个月';
      draft.repeatMode = RepeatMode.EVERY_N_MONTHS;
      draft.repeatInterval = 2;
      draft.anchorMonth = '2026-12';
      draft.scheduleDay = 31;
      const row = requireRecurringRow(prepareCreateRecurring(draft, base, RECURRING_ID));
      expect(monthKeyOf(base)).assertEqual('2026-12');
      expect(upcomingRecurringTriggers(row, 3, base).join(','))
        .assertEqual('2026-12-31T09:00:00,2027-02-28T09:00:00,2027-04-30T09:00:00');
      draft.repeatInterval = 3;
      draft.scheduleDay = 15;
      const quarterly = requireRecurringRow(prepareCreateRecurring(draft, base, RECURRING_ID));
      expect(formatRecurringRule(quarterly)).assertEqual('每季度 15 日 09:00');
      draft.anchorMonth = '2026-13';
      expect(validateRecurringDraft(draft)).assertEqual('起始月格式无效');
    });

    it('preservesUnknownRepeatOptionsAndDropsStaleRuleKeys', 0, () => {
      const raw = '{"month":6,"lunar":true,"includeLeap":true,"interval":3,"future":{"flag":[null,true]},"n":0}';
      const serialized = serializeRepeatOptions(RepeatMode.MONTHLY, { advanceDays: 3 }, raw);
      expect(serialized).assertEqual('{"advanceDays":3,"lunar":true,"future":{"flag":[null,true]},"n":0}');
      expect(serializeRepeatOptions(RepeatMode.DAILY, {}, '{"month":6}')).assertNull();
      expect(serializeRepeatOptions('FUTURE', {}, raw)).assertEqual(raw);
      expect(parseRepeatOptions('{"month":"6","interval":2.5,"leap":1,"anchor":"2026-12"}').anchor)
        .assertEqual('2026-12');
      expect(parseRepeatOptions('{"month":"6"}').month === undefined).assertTrue();
      expect(parseRepeatOptions('[1,2]').interval === undefined).assertTrue();
      const draft = dailyRecurringDraft();
      expect(recurringDraftNeedsRepeatOptions(draft)).assertFalse();
      draft.sinceYear = 2000;
      expect(recurringDraftNeedsRepeatOptions(draft)).assertTrue();
    });

    it('limitsAndComputesAdvanceRemindersWithNoRetroactiveAlerts', 0, () => {
      expect(maxAdvanceDays(RepeatMode.MONTHLY_LAST_WORKDAY)).assertEqual(14);
      expect(maxAdvanceDays(RepeatMode.EVERY_N_WEEKS, 2)).assertEqual(13);
      expect(maxAdvanceDays(RepeatMode.EVERY_N_WEEKS, 5)).assertEqual(30);
      expect(maxAdvanceDays(RepeatMode.EVERY_N_MONTHS)).assertEqual(30);
      expect(maxAdvanceDays(RepeatMode.DAILY)).assertEqual(0);
      const ref = new Date(2026, 2, 2);
      const draft = createDefaultRecurringDraft(ref);
      draft.description = '提前提醒';
      draft.repeatMode = RepeatMode.MONTHLY;
      draft.scheduleDay = 10;
      draft.advanceDays = 15;
      expect(validateRecurringDraft(draft)).assertEqual('提前天数最多 14 天');
      draft.advanceDays = 3;
      const row = requireRecurringRow(prepareCreateRecurring(draft, ref, RECURRING_ID));
      expect(computeRecurringAdvanceTrigger(row, ref)).assertEqual('2026-03-07T09:00:00');
      expect(computeRecurringAdvanceTrigger(row, new Date(2026, 2, 8))).assertEqual('2026-03-07T09:00:00');
      expect(computeRecurringAdvanceTrigger(row, new Date(2026, 2, 10, 9))).assertNull();
      expect(formatRecurringRule(row)).assertEqual('每月 10 日 09:00（提前 3 天）');
      row.updatedAt = '2026-03-07T09:00:00';
      expect(computeRecurringAdvanceTrigger(row, ref)).assertNull();
      row.updatedAt = null;
      row.isPaused = true;
      expect(computeRecurringAdvanceTrigger(row, ref)).assertNull();
      row.isPaused = false;
      row.endsOn = '2026-03-09';
      expect(computeRecurringAdvanceTrigger(row, ref)).assertNull();
      row.endsOn = null;
      row.tempReplaces = '2026-03-10T09:00';
      row.tempTrigger = '2026-03-09T09:00:00';
      expect(computeRecurringAdvanceTrigger(row, ref)).assertNull();
    });
  });

  describe('RecurringTodoOnTrigger', (): void => {
    it('readsBooleanOnlyAndDoesNotSerializeFalse', 0, (): void => {
      expect(createDefaultRecurringDraft().todoOnTrigger).assertFalse();
      expect(parseRepeatOptions('{"todoOnTrigger":true}').todoOnTrigger).assertTrue();
      expect(parseRepeatOptions('{"todoOnTrigger":false}').todoOnTrigger).assertFalse();
      expect(parseRepeatOptions('{"todoOnTrigger":"true"}').todoOnTrigger === undefined).assertTrue();
      expect(serializeRepeatOptions(RepeatMode.DAILY, { todoOnTrigger: true }, '{"future":{"keep":true}}'))
        .assertEqual('{"todoOnTrigger":true,"future":{"keep":true}}');
      expect(serializeRepeatOptions(RepeatMode.DAILY, { todoOnTrigger: false }, '{"todoOnTrigger":true}')).assertNull();
    });

    it('appendsTheRuleLabelAndPreservesTheFlagForLegacyEdits', 0, (): void => {
      const base = new Date(2027, 1, 1);
      const draft = dailyRecurringDraft();
      draft.workdayOnly = true;
      draft.todoOnTrigger = true;
      expect(recurringDraftNeedsRepeatOptions(draft)).assertTrue();
      const row = requireRecurringRow(prepareCreateRecurring(draft, base, RECURRING_ID));
      expect(isTodoOnTriggerRecurring(row)).assertTrue();
      expect(recurringDraftFromRow(row, base).todoOnTrigger).assertTrue();
      expect(formatRecurringRule(row)).assertEqual('每天 09:00 · 仅工作日 · 生成待办');
      draft.todoOnTrigger = undefined;
      expect(isTodoOnTriggerRecurring(requireRecurringRow(prepareUpdateRecurring(row, draft, base)))).assertTrue();
      draft.todoOnTrigger = false;
      expect(isTodoOnTriggerRecurring(requireRecurringRow(prepareUpdateRecurring(row, draft, base)))).assertFalse();
    });

    it('dropsTheKeyOnIntervalModeButPreservesFutureOptions', 0, (): void => {
      const base = new Date(2027, 1, 1);
      const row = createDefaultRecurringRow(RECURRING_ID, RECURRING_TIMESTAMP);
      row.repeatOptions = '{"todoOnTrigger":true,"future":1}';
      expect(isTodoOnTriggerRecurring(row)).assertFalse();
      expect(recurringDraftFromRow(row, base).todoOnTrigger).assertFalse();
      expect(formatRecurringRule(row).includes('生成待办')).assertFalse();
      const draft = createDefaultRecurringDraft(base);
      draft.description = '区间提醒';
      draft.todoOnTrigger = true;
      expect(recurringDraftNeedsRepeatOptions(draft)).assertFalse();
      const updated = requireRecurringRow(prepareUpdateRecurring(row, draft, base));
      expect(updated.repeatOptions).assertEqual('{"future":1}');
      expect(supportsTodoOnTrigger(RepeatMode.CRON)).assertTrue();
      expect(supportsTodoOnTrigger('FUTURE')).assertFalse();
    });
  });

  describe('RecurringWorkdayOnly', (): void => {
    it('parsesAndSerializesTheManagedKeyAndKeepsOtherKeys', 0, (): void => {
      const base = new Date(2027, 1, 1);
      const draft = dailyRecurringDraft();
      draft.repeatMode = RepeatMode.MONTHLY;
      draft.scheduleDay = 14;
      draft.advanceDays = 2;
      expect(draft.workdayOnly).assertFalse();
      draft.workdayOnly = true;
      expect(recurringDraftNeedsRepeatOptions(draft)).assertTrue();
      const row = requireRecurringRow(prepareCreateRecurring(draft, base, RECURRING_ID));
      expect(isWorkdayOnlyRecurring(row)).assertTrue();
      expect(recurringDraftFromRow(row, base).workdayOnly).assertTrue();
      expect(formatRecurringRule(row)).assertEqual('每月 14 日 09:00（提前 2 天） · 仅工作日');
      expect(parseRepeatOptions('{"workdayOnly":"true"}').workdayOnly === undefined).assertTrue();
      draft.workdayOnly = undefined;
      const legacyEdit = requireRecurringRow(prepareUpdateRecurring(row, draft, base));
      expect(isWorkdayOnlyRecurring(legacyEdit)).assertTrue();
      const options = parseRepeatOptions('{"workdayOnly":true}');
      expect(serializeRepeatOptions(RepeatMode.MONTHLY, options, '{"future":{"keep":true}}'))
        .assertEqual('{"workdayOnly":true,"future":{"keep":true}}');
      expect(serializeRepeatOptions(RepeatMode.MONTHLY, { workdayOnly: false }, '{"workdayOnly":true}')).assertNull();
    });

    it('skipsHolidaysAndWeekendsButUsesMakeupWorkdays', 0, (): void => {
      const base = new Date(2027, 1, 4, 10);
      const draft = dailyRecurringDraft();
      draft.workdayOnly = true;
      const row = requireRecurringRow(prepareCreateRecurring(draft, base, RECURRING_ID));
      expect(row.nextTrigger).assertEqual('2027-02-14T09:00:00');
      expect(computeNextTrigger(row, new Date(2027, 1, 19, 10))).assertEqual('2027-02-22T09:00:00');
      row.nextTrigger = '2027-02-05T09:00:00';
      row.remainingCount = 1;
      expect(upcomingRecurringTriggers(row, 3, base).join(',')).assertEqual('2027-02-14T09:00:00');
      expect(firstRecurringTriggerInRange(row, '2027-02-05T00:00:00', '2027-02-14T23:59:59'))
        .assertEqual('2027-02-14T09:00:00');
    });

    it('reportsWhenNoWorkdayCanBeReached', 0, (): void => {
      const base = new Date(2028, 0, 1);
      const draft = dailyRecurringDraft();
      draft.repeatMode = RepeatMode.WEEKLY;
      draft.scheduleWeekdays = weekdaysToMask([7]);
      draft.workdayOnly = true;
      const result = prepareCreateRecurring(draft, base, RECURRING_ID);
      expect(result.row).assertNull();
      expect(result.error).assertEqual('该规则在可预见的时间内都不会落在法定工作日，请取消“仅法定工作日生效”或修改规则');
    });

    it('doesNotWriteTheFlagForModesThatAlreadyUseWorkdays', 0, (): void => {
      const base = new Date(2027, 1, 4, 10);
      const draft = dailyRecurringDraft();
      draft.repeatMode = RepeatMode.WORKDAY;
      draft.workdayOnly = true;
      expect(recurringDraftNeedsRepeatOptions(draft)).assertFalse();
      const row = requireRecurringRow(prepareCreateRecurring(draft, base, RECURRING_ID));
      expect(row.repeatOptions).assertNull();
      expect(row.nextTrigger).assertEqual('2027-02-14T09:00:00');
      row.repeatOptions = '{"workdayOnly":true,"future":1}';
      expect(isWorkdayOnlyRecurring(row)).assertFalse();
      expect(serializeRepeatOptions(RepeatMode.WORKDAY, { workdayOnly: true }, row.repeatOptions))
        .assertEqual('{"future":1}');
      expect(supportsWorkdayOnly(RepeatMode.MONTHLY_LAST_WORKDAY)).assertFalse();
      expect(supportsWorkdayOnly('FUTURE')).assertFalse();
    });

    it('skipsIntervalOccurrencesInsideRestPeriodsWithoutChangingRhythm', 0, (): void => {
      const base = new Date(2026, 11, 16, 7, 0);
      const lunch: RestPeriod[] = [{ start: '12:00', end: '14:00' }];
      const hourlyDraft = createDefaultRecurringDraft(base);
      hourlyDraft.description = '喝水';
      hourlyDraft.repeatMode = RepeatMode.INTERVAL_RANGE;
      hourlyDraft.intervalMinutes = 60;
      hourlyDraft.startTime = '08:00';
      hourlyDraft.endTime = '17:30';
      hourlyDraft.restPeriods = lunch;
      expect(recurringDraftNeedsRepeatOptions(hourlyDraft)).assertTrue();
      const hourly = requireRecurringRow(prepareCreateRecurring(hourlyDraft, base, RECURRING_ID));
      expect(formatRecurringRule(hourly)).assertEqual('每 60 分钟（08:00 - 17:30，12:00 - 14:00 不提醒）');
      const hourlyClocks = upcomingRecurringTriggers(hourly, 8, base)
        .map((at: string): string => at.slice(11, 16));
      expect(hourlyClocks.join(',')).assertEqual('08:00,09:00,10:00,11:00,14:00,15:00,16:00,17:00');
      expect(computeNextTrigger(hourly, new Date(2026, 11, 16, 13, 50))).assertEqual('2026-12-16T14:50:00');

      const every50Draft = createDefaultRecurringDraft(base);
      every50Draft.description = '拉伸';
      every50Draft.repeatMode = RepeatMode.INTERVAL_RANGE;
      every50Draft.intervalMinutes = 50;
      every50Draft.startTime = '08:00';
      every50Draft.endTime = '17:30';
      every50Draft.restPeriods = lunch;
      const every50 = requireRecurringRow(prepareCreateRecurring(every50Draft, base, RECURRING_ID));
      const every50Clocks = upcomingRecurringTriggers(every50, 9, base)
        .map((at: string): string => at.slice(11, 16));
      expect(every50Clocks.join(',')).assertEqual('08:00,08:50,09:40,10:30,11:20,14:40,15:30,16:20,17:10');

      // 跨午夜、多段、相邻段与旧端写入落在休息时段时不触发
      const overnightDraft = createDefaultRecurringDraft(base);
      overnightDraft.description = '夜间休息';
      overnightDraft.repeatMode = RepeatMode.INTERVAL_RANGE;
      overnightDraft.intervalMinutes = 90;
      overnightDraft.startTime = '';
      overnightDraft.endTime = '';
      overnightDraft.restPeriods = [{ start: '22:00', end: '07:00' }];
      const overnight = requireRecurringRow(prepareCreateRecurring(overnightDraft, base, RECURRING_ID));
      expect(computeNextTrigger(overnight, new Date(2026, 11, 16, 21, 0))).assertEqual('2026-12-17T07:30:00');

      const stale = requireRecurringRow(prepareCreateRecurring(hourlyDraft, base, RECURRING_ID));
      stale.nextTrigger = '2026-12-16T12:00:00';
      expect(isRestingTime(stale, new Date(2026, 11, 16, 12, 0))).assertTrue();
      expect(isRestingTime(stale, new Date(2026, 11, 16, 14, 0))).assertFalse();
      expect(effectiveRecurringTrigger(stale)).assertNull();
      expect(regularReminderWindow(stale, new Date(2026, 11, 16, 11, 50), 2).join(','))
        .assertEqual('2026-12-16T14:00:00,2026-12-16T15:00:00');
    });

    it('validatesNormalizesAndRejectsFullCoverRestPeriods', 0, (): void => {
      const base = new Date(2026, 11, 16, 10, 0);
      const draft = createDefaultRecurringDraft(base);
      draft.description = '全覆盖';
      draft.repeatMode = RepeatMode.INTERVAL_RANGE;
      draft.intervalMinutes = 1;
      draft.startTime = '08:00';
      draft.endTime = '17:30';
      draft.restPeriods = [{ start: '08:00', end: '18:00' }];
      const fullCover = prepareCreateRecurring(draft, base, RECURRING_ID);
      expect(fullCover.row).assertNull();
      expect((fullCover.error ?? '').includes('全部落在休息时段')).assertTrue();

      draft.restPeriods = [{ start: '12:00', end: '12:00' }];
      expect(validateRecurringDraft(draft)).assertEqual('休息时段的开始和结束不能相同');

      const multi: RestPeriod[] = [
        { start: '18:00', end: '19:00' },
        { start: '12:00:00', end: '14:00' },
        { start: '12:00', end: '14:00' }
      ];
      const serialized = serializeRepeatOptions(RepeatMode.INTERVAL_RANGE, { restPeriods: multi }, '{"future":1}');
      expect(serialized).assertEqual('{"restPeriods":[{"start":"12:00","end":"14:00"},{"start":"18:00","end":"19:00"}],"future":1}');
      expect(formatRestPeriods(parseRepeatOptions(serialized).restPeriods ?? []))
        .assertEqual('12:00 - 14:00、18:00 - 19:00 不提醒');
      expect(serializeRepeatOptions(RepeatMode.DAILY, { restPeriods: multi }, serialized)).assertEqual('{"future":1}');
      expect(nextRestPeriod([]).start).assertEqual('12:00');
      expect(nextRestPeriod([{ start: '12:00', end: '14:00' }]).start).assertEqual('18:00');
    });

    it('shiftsAdvanceAlertBackToWorkdayWithinModeLimit', 0, (): void => {
      const base = new Date(2026, 8, 10, 9, 0);
      const draft = createDefaultRecurringDraft(base);
      draft.description = '房贷';
      draft.repeatMode = RepeatMode.MONTHLY;
      draft.scheduleDay = 8;
      draft.scheduleTime = '09:00';
      draft.advanceDays = 1;
      draft.advanceWorkday = true;
      const row = requireRecurringRow(prepareCreateRecurring(draft, base, RECURRING_ID));
      expect(row.nextTrigger).assertEqual('2026-10-08T09:00:00');
      expect(isAdvanceWorkdayRecurring(row)).assertTrue();
      expect(formatRecurringRule(row)).assertEqual('每月 8 日 09:00（提前 1 天，避开非工作日）');
      // 2026-10-07 为国庆假期，往前跳过 10-01..10-07 落到 2026-09-30（周三）。
      expect(previewRecurringAdvanceTrigger(row)).assertEqual('2026-09-30T09:00:00');
      expect(computeRecurringAdvanceTrigger(row, base)).assertEqual('2026-09-30T09:00:00');

      // 超过模式提前上限（每月 14 天）仍找不到工作日时回退原提前日
      const neverWorkday = (): boolean => false;
      expect(previewRecurringAdvanceTrigger(row, neverWorkday)).assertEqual('2026-10-07T09:00:00');

      // 未设置 advanceDays 时不写入 advanceWorkday，且保留未知键
      expect(serializeRepeatOptions(RepeatMode.MONTHLY, { advanceDays: 0, advanceWorkday: true }, '{"future":1}'))
        .assertEqual('{"future":1}');
    });
  });
}
