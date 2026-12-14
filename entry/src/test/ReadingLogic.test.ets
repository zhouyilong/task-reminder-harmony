import { describe, expect, it } from '@ohos/hypium';
import { isPositiveZero } from './numberEquality';
import {
  readingAddDays, readingAgeOf, readingCoverGlyph, readingCoverTone, readingDaysBetween, readingDefaultPlanTitle,
  readingDefaultRange, readingDiffDays, readingFormatClock, readingFormatMinutes, readingHeatLevel, readingLastPage,
  readingMinutesBetween, readingMinutesByDay, readingMonthGrid, readingNextRange, readingPaceText, readingPaceTone,
  readingPercent, readingPlanProgress, readingReminderDraft, readingShortDate, readingStreakOf, readingTimerMinutes, readingTodayYmd,
  readingYearStats, sortReadingBooks, sortReadingPlans, validateReadingLogDate, validateReadingPlanRange,
  READING_CATEGORY_KEYS, READING_CATEGORY_LABELS, READING_PERIOD_KEYS, READING_PLAN_TEMPLATES, READING_QUICK_MINUTES,
  READING_STATUS_KEYS
} from '../main/ets/common/readingLogic';
import { prepareCreateRecurring } from '../main/ets/common/recurrence';
import { BookStatus, ReadingBook, ReadingLog, ReadingPlan } from '../main/ets/models/readingModels';

function log(day: string, minutes: number, page: number | null = null, time: string = '10:00'): ReadingLog {
  return {
    id: day + time, bookId: 'a', bookTitle: '书', readOn: day, minutes: minutes, pageTo: page, note: '',
    together: false, recordedBy: 'u1', recordedByName: '我', createdAt: day + 'T' + time + ':00Z'
  };
}

function book(id: string, status: BookStatus = 'reading', date: string = '2026-12-12'): ReadingBook {
  return {
    id: id, title: id, author: '', totalPages: null, category: 'other', status: status, startedOn: null,
    finishedOn: status === 'finished' ? date : null, rating: null, review: '', cover: null, createdBy: 'u1',
    createdAt: date, updatedAt: date
  };
}

function plan(start: string = '2026-12-01', end: string = '2026-12-31'): ReadingPlan {
  return {
    id: start, title: '阅读', period: 'month', startDate: start, endDate: end, dailyMinutes: null, weeklyDays: null,
    books: [], note: '', createdBy: 'u1', createdByName: '我', createdAt: '', updatedAt: ''
  };
}

export default function readingLogicTest(): void {
  describe('ReadingLogic', (): void => {
    it('matchesDesktopOptionsAndTemplates', 0, (): void => {
      expect(READING_CATEGORY_KEYS.length).assertEqual(10);
      expect(READING_CATEGORY_LABELS['science']).assertEqual('科普');
      expect(READING_STATUS_KEYS.join(',')).assertEqual('want,reading,finished,abandoned');
      expect(READING_PERIOD_KEYS.join(',')).assertEqual('week,month,custom');
      expect(READING_QUICK_MINUTES.join(',')).assertEqual('10,15,20,30,45,60');
      expect(READING_PLAN_TEMPLATES[3].days).assertEqual(42);
      expect(READING_PLAN_TEMPLATES[3].title).assertEqual('假期阅读计划');
    });

    it('usesLocalCalendarDatesAndBirthYears', 0, (): void => {
      expect(readingTodayYmd(new Date(2026, 0, 2, 23))).assertEqual('2026-01-02');
      expect(readingAddDays('2026-12-31', 1)).assertEqual('2027-01-01');
      expect(readingAddDays('2024-03-01', -1)).assertEqual('2024-02-29');
      expect(readingDiffDays('2026-03-01', '2026-04-01')).assertEqual(31);
      expect(readingDiffDays('2026-12-12', '2026-12-09')).assertEqual(-3);
      expect(readingShortDate('2026-12-08')).assertEqual('12月8日');
      expect(readingAgeOf(2018, '2026-01-01')).assertEqual(8);
      expect(readingAgeOf(2027, '2026-01-01')).assertEqual(0);
      expect(readingAgeOf(null, '2026-01-01')).assertNull();
    });

    it('usesMondayWeeksFullMonthsAndThirtyDayCustomRanges', 0, (): void => {
      for (const date of ['2026-12-07', '2026-12-12', '2026-12-13']) {
        const week = readingDefaultRange('week', date);
        expect(week.start).assertEqual('2026-12-07');
        expect(week.end).assertEqual('2026-12-13');
      }
      const month = readingDefaultRange('month', '2024-02-10');
      expect(month.start).assertEqual('2024-02-01');
      expect(month.end).assertEqual('2024-02-29');
      expect(readingDefaultRange('custom', '2026-12-12').end).assertEqual('2027-01-10');
    });

    it('advancesPeriodsAndBuildsDefaultTitles', 0, (): void => {
      const month = readingNextRange('month', '2026-12-01', '2026-12-31');
      expect(month.start).assertEqual('2027-01-01');
      expect(month.end).assertEqual('2027-01-31');
      const week = readingNextRange('week', '2026-12-07', '2026-12-13');
      expect(week.start).assertEqual('2026-12-14');
      expect(week.end).assertEqual('2026-12-20');
      const custom = readingNextRange('custom', '2026-07-01', '2026-08-31');
      expect(custom.start).assertEqual('2026-09-01');
      expect(custom.end).assertEqual('2026-11-01');
      expect(readingDefaultPlanTitle('week', week.start, week.end)).assertEqual('12/14–12/20 周计划');
      expect(readingDefaultPlanTitle('month', month.start, month.end)).assertEqual('1 月阅读计划');
      expect(readingDefaultPlanTitle('custom', custom.start, custom.end)).assertEqual('阅读计划');
    });

    it('countsDistinctDaysAndAllowsTodayToRemainOpen', 0, (): void => {
      const logs = [log('2026-12-09', 5), log('2026-12-10', 20), log('2026-12-11', 5), log('2026-12-11', 10)];
      expect(readingMinutesBetween(logs, '2026-12-10', '2026-12-11')).assertEqual(35);
      expect(readingDaysBetween(logs, '2026-12-10', '2026-12-11')).assertEqual(2);
      expect(readingMinutesByDay(logs).get('2026-12-11')).assertEqual(15);
      expect(readingStreakOf(logs, '2026-12-12').days).assertEqual(3);
      expect(readingStreakOf(logs, '2026-12-12').readToday).assertFalse();
      expect(readingStreakOf(logs, '2026-12-13').days).assertEqual(0);
      logs.push(log('2026-12-12', 10));
      expect(readingStreakOf(logs, '2026-12-12').days).assertEqual(4);
      expect(readingStreakOf(logs, '2026-12-12').readToday).assertTrue();
    });

    it('fillsWholeWeeksAndCombinesHeat', 0, (): void => {
      expect([0, 1, 14, 15, 29, 30, 59, 60].map<number>(readingHeatLevel).join(',')).assertEqual('0,1,1,2,2,3,3,4');
      const grid = readingMonthGrid(2026, 12, [log('2026-12-12', 10), log('2026-12-12', 25)]);
      expect(grid[0][0].date).assertEqual('2026-11-30');
      expect(grid[0][0].inMonth).assertFalse();
      expect(grid[1][5].minutes).assertEqual(35);
      expect(grid[1][5].level).assertEqual(3);
      expect(grid[4][6].date).assertEqual('2027-01-03');
      expect(readingMonthGrid(2026, 3, []).length).assertEqual(6);
    });

    it('summarizesOneYearAndSortsFinishedBooks', 0, (): void => {
      const logs = [log('2026-01-02', 30), log('2026-01-02', 10), log('2026-03-05', 20), log('2025-12-31', 99)];
      const books = [book('a', 'finished', '2026-01-01'), book('b', 'finished', '2025-10-01'), book('c', 'finished')];
      const stats = readingYearStats(logs, books, 2026);
      expect(stats.minutes).assertEqual(60);
      expect(stats.days).assertEqual(2);
      expect(stats.months.length).assertEqual(12);
      expect(stats.months[0].minutes).assertEqual(40);
      expect(stats.months[0].days).assertEqual(1);
      expect(stats.finished.map<string>((item: ReadingBook): string => item.id).join(',')).assertEqual('c,a');
    });

    it('comparesOnlyElapsedDaysAndCreditsToday', 0, (): void => {
      const p = plan();
      p.dailyMinutes = 20;
      const logs: ReadingLog[] = [];
      for (let i = 0; i < 10; i++) {
        logs.push(log(readingAddDays(p.startDate, i), 20));
      }
      const today = '2026-12-12';
      const progress = readingPlanProgress(p, logs, [], today);
      expect(progress.phase).assertEqual('active');
      expect(progress.pastDays).assertEqual(11);
      expect(progress.remainingDays).assertEqual(20);
      expect(progress.targetMinutes).assertEqual(620);
      expect(progress.targetDays).assertEqual(31);
      expect(readingPaceText(progress)).assertEqual('落后 1 天');
      expect(readingPaceTone(progress)).assertEqual('warning');
      logs.push(log(today, 20));
      const onTrack = readingPlanProgress(p, logs, [], today);
      expect(isPositiveZero(onTrack.aheadDays)).assertTrue();
      expect(readingPaceText(onTrack)).assertEqual('按计划进行');
      logs.push(log(today, 40));
      expect(readingPaceText(readingPlanProgress(p, logs, [], today))).assertEqual('超前 2 天');
    });

    it('proratesWeeklyTargetsAndAccountsForOverdueBooks', 0, (): void => {
      const p = plan('2026-12-07', '2026-12-13');
      p.weeklyDays = 5;
      p.period = 'week';
      p.books = [{ bookId: 'a' }, { bookId: 'b', due: '2026-12-10' }, { bookId: 'gone' }];
      const books = [book('a', 'finished'), book('b')];
      const logs = [log('2026-12-07', 120)];
      const progress = readingPlanProgress(p, logs, books, '2026-12-12');
      expect(progress.targetDays).assertEqual(5);
      expect(progress.booksDone).assertEqual(1);
      expect(progress.booksTotal).assertEqual(2);
      expect(readingPaceText(progress)).assertEqual('落后 2 天 · 落后 1 本');
      p.dailyMinutes = 10;
      expect(readingPlanProgress(p, logs, books, '2026-12-12').aheadDays).assertEqual(0);
      p.books = [{ bookId: 'a' }, { bookId: 'b' }];
      expect(readingPlanProgress(p, [], [book('a'), book('b')], '2026-12-11').behindBooks).assertEqual(1);
    });

    it('requiresAllTargetsAndANonemptyEndedPlan', 0, (): void => {
      const p = plan('2026-12-01', '2026-12-01');
      const upcoming = readingPlanProgress(p, [], [], '2026-11-28');
      expect(readingPaceText(upcoming)).assertEqual('3 天后开始');
      expect(readingPaceTone(upcoming)).assertEqual('muted');
      expect(readingPlanProgress(p, [], [], '2026-12-02').achieved).assertFalse();
      p.dailyMinutes = 10;
      p.books = [{ bookId: 'a' }];
      const logs = [log('2026-12-01', 10)];
      expect(readingPlanProgress(p, logs, [book('a')], '2026-12-02').achieved).assertFalse();
      const done = readingPlanProgress(p, logs, [book('a', 'finished')], '2026-12-02');
      expect(done.achieved).assertTrue();
      expect(readingPaceText(done)).assertEqual('已达成');
      expect(readingPaceTone(done)).assertEqual('success');
      expect(readingPercent(1, 3)).assertEqual(33);
      expect(readingPercent(300, 100)).assertEqual(100);
      expect(readingPercent(-3, 100)).assertEqual(0);
      expect(readingPercent(5, null)).assertEqual(0);
    });

    it('choosesLatestPageByDayThenTimeAndHashesUnicode', 0, (): void => {
      const logs = [log('2026-12-11', 10, 50, '11:00'), log('2026-12-11', 20, 90), log('2026-12-12', 5)];
      expect(readingLastPage('a', logs)).assertEqual(50);
      expect(readingLastPage('b', logs)).assertNull();
      expect(readingCoverTone('小王子')).assertEqual('rose');
      expect(readingCoverTone('📚书')).assertEqual('rose');
      expect(readingCoverGlyph(' 📚书')).assertEqual('📚');
      expect(readingCoverGlyph(' ')).assertEqual('书');
    });

    it('roundsClampsAndFormatsTime', 0, (): void => {
      expect(readingTimerMinutes(0)).assertEqual(1);
      expect(readingTimerMinutes(60000)).assertEqual(1);
      expect(readingTimerMinutes(60001)).assertEqual(2);
      expect(readingTimerMinutes(99999999)).assertEqual(600);
      expect(readingFormatMinutes(45)).assertEqual('45 分钟');
      expect(readingFormatMinutes(120)).assertEqual('2 小时');
      expect(readingFormatMinutes(125)).assertEqual('2 小时 5 分钟');
      expect(readingFormatClock(65999)).assertEqual('01:05');
      expect(readingFormatClock(3725000)).assertEqual('1:02:05');
    });

    it('validatesInclusivePlanAndBackfillBoundaries', 0, (): void => {
      expect(validateReadingPlanRange('2024-01-01', '2024-12-31')).assertNull();
      expect(validateReadingPlanRange('2024-01-01', '2025-01-01')).assertEqual('计划最长 366 天');
      expect(validateReadingPlanRange('2026-12-02', '2026-12-01')).assertEqual('结束日期不能早于开始日期');
      expect(validateReadingPlanRange('2026-02-29', '2026-12-01')).assertEqual('日期格式无效');
      const today = '2026-12-12';
      expect(validateReadingLogDate('2026-12-13', today)).assertNull();
      expect(validateReadingLogDate('2026-12-14', today)).assertEqual('不能记录未来的阅读');
      expect(validateReadingLogDate('2026-11-12', today)).assertNull();
      expect(validateReadingLogDate('2026-11-11', today)).assertEqual('最多补记 30 天内的阅读');
      expect(validateReadingLogDate('2026-13-01', today)).assertEqual('日期格式无效');
    });

    it('mapsDailyAndWorkdayRemindersIntoSyncedRows', 0, (): void => {
      const base = new Date(2026, 11, 7, 8);
      for (const workday of [true, false]) {
        const draft = readingReminderDraft({
          description: ' 阅读时间 ', time: '20:30', workdayOnly: workday, endsOn: workday ? '2026-12-31' : null
        });
        const row = prepareCreateRecurring(draft, base, 'reading-reminder').row;
        expect(row?.description).assertEqual('阅读时间');
        expect(row?.repeatMode).assertEqual(workday ? 'WORKDAY' : 'DAILY');
        expect(row?.intervalMinutes).assertEqual(1440);
        expect(row?.scheduleTime).assertEqual('20:30');
        expect(row?.tags).assertEqual('阅读');
        expect(row?.endsOn).assertEqual(workday ? '2026-12-31' : null);
        expect(row?.remainingCount).assertNull();
      }
    });

    it('rejectsEmptyReminderAndInvalidTimes', 0, (): void => {
      for (const time of ['24:00', '9:00', '19:60', '20:00:00', '08:00']) {
        let failed = false;
        try {
          readingReminderDraft({ description: time === '08:00' ? ' ' : '阅读', time: time, workdayOnly: false, endsOn: null });
        } catch (error) {
          failed = true;
        }
        expect(failed).assertTrue();
      }
    });

    it('ordersCopiesByPhaseOrStatusThenDescendingDate', 0, (): void => {
      const books = [book('a', 'abandoned'), book('b', 'finished'), book('c', 'want'), book('d'),
        book('e', 'reading', '2026-12-13')];
      expect(sortReadingBooks(books).map<string>((b: ReadingBook): string => b.id).join(',')).assertEqual('e,d,c,b,a');
      expect(books[0].id).assertEqual('a');
      const plans = [plan('2026-11-01', '2026-11-30'), plan('2026-12-13'), plan(), plan('2026-12-10')];
      expect(sortReadingPlans(plans, [], [], '2026-12-12').map<string>((p: ReadingPlan): string => p.id).join(','))
        .assertEqual('2026-12-10,2026-12-01,2026-12-13,2026-11-01');
      expect(plans[0].id).assertEqual('2026-11-01');
    });
  });
}
