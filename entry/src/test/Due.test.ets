import { describe, expect, it } from '@ohos/hypium';
import {
  computeReminderPoints, computeSingleReminderTime, formatLead, formatReminderOffsets, inferSingleLeadMinutes,
  nextReminderCursor, NO_REMINDER, normalizeReminderOffsets, reminderOffsetsFromDb, reminderOffsetsToDb,
  reminderPointIndexLabel
} from '../main/ets/common/due';

const DUE: string = '2026-12-07T15:00:00';

export default function dueTest(): void {
  describe('Due', (): void => {
    it('normalizesOffsetsAndOnlyStoresMultipleValidPoints', 0, (): void => {
      expect(normalizeReminderOffsets([0, 30, 1440, 60, 43200, 10, 60, -1, 43201, 3.5, Number.NaN]).join(','))
        .assertEqual('43200,1440,60,30,10');
      expect(reminderOffsetsToDb([0, 60, 60, 10])).assertEqual('[60,10,0]');
      expect(reminderOffsetsToDb([5, 5])).assertNull();
      expect(reminderOffsetsToDb(undefined)).assertNull();
      expect(reminderOffsetsFromDb('[0,5,5,43201]').join(',')).assertEqual('5,0');
      expect(reminderOffsetsFromDb('["60",60,1.5,null]').length).assertEqual(0);
      expect(reminderOffsetsFromDb('{}').length).assertEqual(0);
      expect(reminderOffsetsFromDb('[0,5').length).assertEqual(0);
      expect(reminderOffsetsFromDb('[0,5]' + ' '.repeat(252)).length).assertEqual(0);
    });

    it('producesAscendingPointsAndAdvancesStrictlyPastTheReference', 0, (): void => {
      const offsets: number[] = [10, 0, 60];
      expect(computeReminderPoints(DUE, offsets).join(','))
        .assertEqual('2026-12-07T14:00:00,2026-12-07T14:50:00,2026-12-07T15:00:00');
      expect(nextReminderCursor(DUE, offsets, new Date(2026, 11, 7, 14))).assertEqual('2026-12-07T14:50:00');
      expect(nextReminderCursor(DUE, offsets, new Date(2026, 11, 7, 16))).assertEqual(DUE);
      expect(nextReminderCursor(DUE, [0], new Date(2026, 11, 7, 16))).assertNull();
      expect(computeReminderPoints('2026-02-30T15:00:00', offsets).length).assertEqual(0);
      expect(computeReminderPoints('2026-11-01T02:10:00', [60, 30, 0]).join(','))
        .assertEqual('2026-11-01T01:10:00,2026-11-01T01:40:00,2026-11-01T02:10:00');
    });

    it('describesLeadTimesAndFindsTheOrdinalOfAMatchingPoint', 0, (): void => {
      expect(formatLead(0)).assertEqual('准时');
      expect(formatLead(2880)).assertEqual('提前 2 天');
      expect(formatReminderOffsets(DUE, '[0,60,10]')).assertEqual('提前 1 小时、提前 10 分钟、准时');
      expect(formatReminderOffsets(null, '[0,60]')).assertEqual('');
      expect(reminderPointIndexLabel(DUE, '[0,60,10]', '2026-12-07T14:50')).assertEqual('第 2/3 次');
      expect(reminderPointIndexLabel(DUE, '[0,60,10]', '2026-12-07T14:51:00')).assertEqual('');
      expect(computeSingleReminderTime(DUE, 15)).assertEqual('2026-12-07T14:45:00');
      expect(computeSingleReminderTime(DUE, NO_REMINDER)).assertNull();
      expect(inferSingleLeadMinutes(DUE, '2026-12-07T14:45:00')).assertEqual(15);
      expect(inferSingleLeadMinutes(DUE, '2026-12-07T14:46:00')).assertNull();
      expect(inferSingleLeadMinutes(DUE, null)).assertEqual(NO_REMINDER);
    });
  });
}
