import { describe, expect, it } from '@ohos/hypium';
import { EXPIRED_TOMBSTONE_TIME } from '../main/ets/common/constants';
import {
  cloneRecurringRow, cloneTaskRow, cloneTimeSessionRow, createDefaultRecordRow, createDefaultRecurringRow,
  createDefaultTaskRow, createDefaultTimeSessionRow, isNoteTask, isTodoTask
} from '../main/ets/models/syncModels';
import {
  effectiveCompareTime, isIncomingNewer, recordContentEqual, recurringContentEqual, shouldOverwriteRecord,
  shouldOverwriteRecurring, shouldOverwriteTask, shouldOverwriteTimeSession, taskContentEqual, timeSessionContentEqual
} from '../main/ets/services/sync/lww';

const EARLY: string = '2026-11-27T10:00:00';
const LATE: string = '2026-11-27T12:00:00';

export default function lwwTest(): void {
  describe('Lww', () => {
    it('classifiesNotesWithoutCollapsingTheOptionalSyncField', 0, (): void => {
      const task = createDefaultTaskRow('note', EARLY);
      expect(task.isNote).assertNull();
      expect(isTodoTask(task)).assertTrue();
      expect(isNoteTask(task)).assertFalse();
      const incoming = cloneTaskRow(task);
      incoming.isNote = undefined;
      expect(isTodoTask(incoming)).assertTrue();
      expect(cloneTaskRow(incoming).isNote === undefined).assertTrue();
      incoming.isNote = false;
      expect(isTodoTask(incoming)).assertTrue();
      expect(taskContentEqual(task, incoming)).assertTrue();
      incoming.isNote = true;
      expect(isNoteTask(cloneTaskRow(incoming))).assertTrue();
      expect(isTodoTask(incoming)).assertFalse();
      expect(taskContentEqual(task, incoming)).assertFalse();
    });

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

    it('usesStartedAtAndRejectsTimeSessionEchoes', 0, (): void => {
      const existing = createDefaultTimeSessionRow('session', EARLY);
      existing.updatedAt = null;
      const incoming = cloneTimeSessionRow(existing);
      expect(timeSessionContentEqual(existing, incoming)).assertTrue();
      expect(shouldOverwriteTimeSession(existing, incoming)).assertFalse();
      incoming.completed = false;
      expect(timeSessionContentEqual(existing, incoming)).assertFalse();
      expect(shouldOverwriteTimeSession(existing, incoming)).assertFalse();
      incoming.endedAt = LATE;
      expect(shouldOverwriteTimeSession(existing, incoming)).assertFalse();
      incoming.startedAt = LATE;
      incoming.updatedAt = 'invalid';
      expect(shouldOverwriteTimeSession(existing, incoming)).assertTrue();
      existing.deletedAt = LATE;
      expect(shouldOverwriteTimeSession(existing, incoming)).assertFalse();
      incoming.deletedAt = '2026-11-28T09:00:00';
      expect(shouldOverwriteTimeSession(existing, incoming)).assertTrue();
    });
  });
}
