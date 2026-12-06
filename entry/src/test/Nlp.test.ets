import { afterEach, describe, expect, it } from '@ohos/hypium';
import { parseQuickTaskInput } from '../main/ets/common/nlp';
import { fixNow } from '../main/ets/common/time';
import { RepeatMode } from '../main/ets/models/kinds';

export default function nlpTest(): void {
  describe('Nlp', () => {
    afterEach(() => {
      fixNow(null);
    });

    it('extractsChineseMetadataAndAnAdjacentClock', 0, () => {
      const ref = new Date(2026, 11, 31, 17, 10);
      const result = parseQuickTaskInput('明天15:30 交周报  ＃工作 #工作 ＠季度 ！高 加急', ref);
      expect(result.title).assertEqual('交周报');
      expect(result.tags.join(',')).assertEqual('工作');
      expect(result.project).assertEqual('季度');
      expect(result.priority).assertEqual(3);
      expect(result.urgent).assertTrue();
      expect(result.reminderTime).assertEqual('2027-01-01T15:30:00');
    });

    it('usesRelativeMinutesHoursAndTheInjectedClock', 0, () => {
      fixNow(new Date(2026, 7, 4, 23, 50, 29));
      const minutes = parseQuickTaskInput('30分钟后 休息 !低');
      expect(minutes.title).assertEqual('休息');
      expect(minutes.reminderTime).assertEqual('2026-08-05T00:20:00');
      expect(minutes.priority).assertEqual(1);
      const hours = parseQuickTaskInput('2 小时后 查看报告 !中');
      expect(hours.reminderTime).assertEqual('2026-08-05T01:50:00');
      expect(hours.priority).assertEqual(2);
    });

    it('rollsAStandalonePastClockForwardAndDefaultsNamedDaysToNine', 0, () => {
      const ref = new Date(2026, 7, 4, 18);
      expect(parseQuickTaskInput('08:30晨会', ref).reminderTime).assertEqual('2026-08-05T08:30:00');
      expect(parseQuickTaskInput('今天08:30晨会', ref).reminderTime).assertEqual('2026-08-04T08:30:00');
      expect(parseQuickTaskInput('后天整理记录', ref).reminderTime).assertEqual('2026-08-06T09:00:00');
    });

    it('preservesUnrecognizedTitleText', 0, () => {
      const result = parseQuickTaskInput('给 a@example.com 发送 25:70 原文 !紧  不加急');
      expect(result.title).assertEqual('给 a@example.com 发送 25:70 原文 !紧 不加急');
      expect(result.project).assertEqual('');
      expect(result.reminderTime).assertNull();
      expect(result.urgent).assertFalse();
    });

    it('extractsExplicitAndUnambiguousLunarAnniversaries', 0, () => {
      const ref = new Date(2026, 11, 7, 12);
      const birthday = parseQuickTaskInput('农历八月十五 妈妈生日 提前3天', ref);
      expect(birthday.title).assertEqual('妈妈生日');
      expect(birthday.recurringDraft?.repeatMode).assertEqual(RepeatMode.LUNAR_YEARLY);
      expect(birthday.recurringDraft?.scheduleMonth).assertEqual(8);
      expect(birthday.recurringDraft?.scheduleDay).assertEqual(15);
      expect(birthday.recurringDraft?.advanceDays).assertEqual(3);
      expect(birthday.recurringRuleSummary).assertEqual('每年农历八月十五 09:00（提前 3 天）');
      expect(parseQuickTaskInput('腊月廿三小年', ref).recurringDraft?.scheduleDay).assertEqual(23);
      expect(parseQuickTaskInput('闰六月初一', ref).recurringDraft?.lunarLeap).assertTrue();
      expect(parseQuickTaskInput('每年农历正月初一', ref).recurringDraft?.scheduleMonth).assertEqual(1);
      expect(parseQuickTaskInput('八月十五 聚餐', ref).recurringDraft).assertNull();
    });

    it('extractsSolarAnniversariesAndAnAdjacentSpokenClock', 0, () => {
      const result = parseQuickTaskInput('每年3月15日 9点交车险');
      expect(result.title).assertEqual('交车险');
      expect(result.recurringDraft?.repeatMode).assertEqual(RepeatMode.YEARLY);
      expect(result.recurringDraft?.scheduleMonth).assertEqual(3);
      expect(result.recurringDraft?.scheduleDay).assertEqual(15);
      expect(result.recurringDraft?.scheduleTime).assertEqual('09:00');
      expect(parseQuickTaskInput('每年 3-15').recurringDraft?.scheduleDay).assertEqual(15);
    });

    it('infersWeekAndMonthIntervalsAndAnchorsFromTheReference', 0, () => {
      const ref = new Date(2026, 11, 9, 12);
      const weeks = parseQuickTaskInput('隔周三 交周报', ref);
      expect(weeks.title).assertEqual('交周报');
      expect(weeks.recurringDraft?.repeatMode).assertEqual(RepeatMode.EVERY_N_WEEKS);
      expect(weeks.recurringDraft?.repeatInterval).assertEqual(2);
      expect(weeks.recurringDraft?.scheduleWeekdays).assertEqual(4);
      expect(weeks.recurringDraft?.anchorDate).assertEqual('2026-12-07');
      expect(parseQuickTaskInput('每隔一周周三', ref).recurringDraft?.repeatInterval).assertEqual(2);
      expect(parseQuickTaskInput('每两周周一 交周报', ref).recurringDraft?.scheduleWeekdays).assertEqual(1);
      expect(parseQuickTaskInput('每2周的周一和周四 复盘', ref).recurringDraft?.scheduleWeekdays).assertEqual(9);
      const quarter = parseQuickTaskInput('每季度15号 报税', ref);
      expect(quarter.recurringDraft?.repeatMode).assertEqual(RepeatMode.EVERY_N_MONTHS);
      expect(quarter.recurringDraft?.repeatInterval).assertEqual(3);
      expect(quarter.recurringDraft?.anchorMonth).assertEqual('2026-12');
      expect(quarter.recurringDraft?.scheduleDay).assertEqual(15);
      expect(quarter.recurringRuleSummary).assertEqual('每季度 15 日 09:00');
      expect(parseQuickTaskInput('每半年1号 体检', ref).recurringDraft?.repeatInterval).assertEqual(6);
      expect(parseQuickTaskInput('每3个月15号 换滤芯', ref).recurringDraft?.scheduleDay).assertEqual(15);
    });

    it('leavesAnUnsupportedOrOutOfRangeAdvanceInTheTitle', 0, () => {
      const weekly = parseQuickTaskInput('隔周三 交周报 提前14天');
      expect(weekly.title).assertEqual('交周报 提前14天');
      expect(weekly.recurringDraft?.advanceDays).assertEqual(0);
      const daily = parseQuickTaskInput('每天开会 提前1天');
      expect(daily.title).assertEqual('开会 提前1天');
      expect(daily.recurringDraft?.advanceDays).assertEqual(0);
      const monthly = parseQuickTaskInput('每月15号 缴款 提前3天');
      expect(monthly.title).assertEqual('缴款');
      expect(monthly.recurringDraft?.advanceDays).assertEqual(3);
    });

    it('resolvesTheNextUnelapsedReminderForAMultiPointDeadline', 0, () => {
      const result = parseQuickTaskInput('明天15点开会 提前1小时和10分钟提醒', new Date(2026, 11, 6, 12));
      expect(result.title).assertEqual('开会');
      expect(result.dueAt).assertEqual('2026-12-07T15:00:00');
      expect(result.reminderTime).assertEqual('2026-12-07T14:00:00');
      expect(result.reminderOffsets?.join(',')).assertEqual('60,10');
      const input = '今天15点开会 提前1小时和10分钟提醒';
      const later = parseQuickTaskInput(input, new Date(2026, 11, 7, 14, 1));
      expect(later.reminderTime).assertEqual('2026-12-07T14:50:00');
      const tooLate = parseQuickTaskInput(input, new Date(2026, 11, 7, 14, 55));
      expect(tooLate.dueAt).assertEqual('2026-12-07T15:00:00');
      expect(tooLate.reminderTime).assertNull();
      expect(tooLate.reminderOffsets).assertNull();
    });
  });
}
