import { afterEach, describe, expect, it } from '@ohos/hypium';
import { parseQuickTaskInput } from '../main/ets/common/nlp';
import { fixNow } from '../main/ets/common/time';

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
  });
}
