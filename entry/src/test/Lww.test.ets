import { describe, expect, it } from '@ohos/hypium';
import { EXPIRED_TOMBSTONE_TIME } from '../main/ets/common/constants';
import {
  cloneRecurringRow, cloneTaskRow, createDefaultRecordRow, createDefaultRecurringRow, createDefaultTaskRow
} from '../main/ets/models/syncModels';
import {
  effectiveCompareTime, isIncomingNewer, recordContentEqual, recurringContentEqual, shouldOverwriteRecord,
  shouldOverwriteRecurring, shouldOverwriteTask, taskContentEqual
} from '../main/ets/services/sync/lww';

const EARLY: string = '2026-11-27T10:00:00';
const LATE: string = '2026-11-27T12:00:00';

export default function lwwTest(): void {
  describe('Lww', () => {
    it('takesTheLaterTimestampOrFallsBackForInvalidMetadata', 0, () => {
      expect(effectiveCompareTime(EARLY, LATE, null)).assertEqual(LATE);
      expect(effectiveCompareTime(LATE, EARLY, null)).assertEqual(LATE);
      expect(effectiveCompareTime('invalid', '', EARLY)).assertEqual(EARLY);
      expect(effectiveCompareTime(null, '2026-02-30T07:00', 'invalid')).assertNull();
      expect(isIncomingNewer(EARLY, LATE)).assertTrue();
      expect(isIncomingNewer(LATE, EARLY)).assertFalse();
      expect(isIncomingNewer(EARLY, '2026-11-27T10:00')).assertFalse();
      expect(isIncomingNewer('2026-11-27T10:00:00.000000001', '2026-11-27T10:00:00.000000002')).assertTrue();
      expect(isIncomingNewer(null, EARLY)).assertTrue();
      expect(isIncomingNewer(EARLY, null)).assertFalse();
    });

    it('keepsExistingContentAtEqualTimesAndAcceptsNewerTombstones', 0, () => {
      const existing = createDefaultTaskRow('task', EARLY);
      const incoming = cloneTaskRow(existing);
      incoming.description = '更新内容';
      expect(taskContentEqual(existing, incoming)).assertFalse();
      expect(shouldOverwriteTask(existing, incoming)).assertFalse();
      expect(shouldOverwriteTask(null, incoming)).assertTrue();
      incoming.deletedAt = EXPIRED_TOMBSTONE_TIME;
      incoming.updatedAt = LATE;
      expect(shouldOverwriteTask(existing, incoming)).assertTrue();
      expect(shouldOverwriteTask(incoming, existing)).assertFalse();
    });

    it('fallsBackToCreatedAtOrTriggerTimeDependingOnTheTable', 0, () => {
      const recurring = createDefaultRecurringRow('recurring', EARLY);
      recurring.updatedAt = null;
      const laterRecurring = cloneRecurringRow(recurring);
      laterRecurring.createdAt = LATE;
      expect(shouldOverwriteRecurring(recurring, laterRecurring)).assertTrue();
      expect(recurringContentEqual(recurring, laterRecurring)).assertFalse();

      const earlyRecord = createDefaultRecordRow('record', 'task', EARLY);
      const lateRecord = createDefaultRecordRow('record', 'task', LATE);
      earlyRecord.updatedAt = null;
      lateRecord.updatedAt = 'invalid';
      expect(shouldOverwriteRecord(earlyRecord, lateRecord)).assertTrue();
      expect(recordContentEqual(earlyRecord, earlyRecord)).assertTrue();
      expect(recordContentEqual(earlyRecord, lateRecord)).assertFalse();
    });

    it('comparesTheDesktopFieldsWithTheDesktopFloatTolerance', 0, () => {
      const existing = createDefaultTaskRow('task', EARLY);
      const incoming = cloneTaskRow(existing);
      incoming.stickyPosX += 0.0000001;
      expect(taskContentEqual(existing, incoming)).assertTrue();
      incoming.sortOrder = 0;
      expect(taskContentEqual(existing, incoming)).assertFalse();
    });
  });
}
