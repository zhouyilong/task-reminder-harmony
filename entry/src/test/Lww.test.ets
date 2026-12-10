import { describe, expect, it } from '@ohos/hypium';
import { EXPIRED_TOMBSTONE_TIME } from '../main/ets/common/constants';
import { compareBusinessDateTime } from '../main/ets/common/time';
import {
  cloneRecurringRow, cloneTaskRow, cloneTimeSessionRow, createDefaultRecordRow, createDefaultRecurringRow,
  createDefaultTaskRow, createDefaultTimeSessionRow, isNoteTask, isTodoTask, SyncTaskRow
} from '../main/ets/models/syncModels';
import {
  effectiveCompareTime, hasApplicableRemoteChanges, inheritAbsentRecurring, inheritAbsentTask, isIncomingNewer,
  recordContentEqual, recurringContentEqual, shouldApplyRemoteDecision, shouldOverwriteRecord, shouldOverwriteRecurring,
  shouldOverwriteTask, shouldOverwriteTimeSession, taskContentEqual, timeSessionContentEqual
} from '../main/ets/services/sync/lww';

const EARLY: string = '2026-11-27T10:00:00';
const LATE: string = '2026-11-27T12:00:00';

function shouldApplyRemoteTask(existing: SyncTaskRow, incoming: SyncTaskRow, pending: string | null,
  rejectedRevision?: string): boolean {
  const effective = inheritAbsentTask(existing, incoming);
  const comparison = compareBusinessDateTime(
    effectiveCompareTime(effective.updatedAt, effective.deletedAt, effective.createdAt),
    effectiveCompareTime(existing.updatedAt, existing.deletedAt, existing.createdAt));
  return hasApplicableRemoteChanges(comparison, taskContentEqual(existing, effective)) &&
    shouldApplyRemoteDecision(comparison, existing.updatedAt, pending, rejectedRevision);
}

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

    it('comparesTaskReminderOffsets', 0, (): void => {
      const existing = createDefaultTaskRow('task', EARLY);
      const incoming = cloneTaskRow(existing);
      incoming.reminderOffsets = undefined;
      expect(taskContentEqual(existing, incoming)).assertTrue();
      incoming.reminderOffsets = '[10]';
      expect(taskContentEqual(existing, incoming)).assertFalse();
      existing.reminderOffsets = '[10]';
      expect(taskContentEqual(existing, incoming)).assertTrue();
      incoming.reminderOffsets = '[60]';
      expect(taskContentEqual(existing, incoming)).assertFalse();
    });

    it('comparesRecurringRepeatOptions', 0, (): void => {
      const existing = createDefaultRecurringRow('recurring', EARLY);
      const incoming = cloneRecurringRow(existing);
      incoming.repeatOptions = undefined;
      expect(recurringContentEqual(existing, incoming)).assertTrue();
      incoming.repeatOptions = '{"advanceDays":2}';
      expect(recurringContentEqual(existing, incoming)).assertFalse();
      existing.repeatOptions = '{"advanceDays":2}';
      expect(recurringContentEqual(existing, incoming)).assertTrue();
      incoming.repeatOptions = '{"advanceDays":3}';
      expect(recurringContentEqual(existing, incoming)).assertFalse();
    });

    it('inheritsOnlyAbsentTaskFieldsWithoutChangingEitherRow', 0, (): void => {
      const existing = createDefaultTaskRow('task', EARLY);
      existing.reminderOffsets = '[10]';
      existing.isNote = true;
      const incoming = cloneTaskRow(existing);
      incoming.reminderOffsets = undefined;
      incoming.isNote = undefined;
      const effective = inheritAbsentTask(existing, incoming);
      expect(effective.reminderOffsets).assertEqual('[10]');
      expect(effective.isNote === true).assertTrue();
      expect(incoming.reminderOffsets === undefined && incoming.isNote === undefined).assertTrue();

      incoming.reminderOffsets = null;
      expect(inheritAbsentTask(existing, incoming).reminderOffsets).assertNull();
      incoming.reminderOffsets = undefined;
      incoming.isNote = null;
      expect(inheritAbsentTask(existing, incoming).isNote).assertNull();
      incoming.isNote = false;
      expect(inheritAbsentTask(existing, incoming).isNote === false).assertTrue();
      expect(existing.reminderOffsets).assertEqual('[10]');
      expect(existing.isNote === true).assertTrue();

      existing.isNote = null;
      incoming.reminderOffsets = '[60]';
      incoming.isNote = true;
      const explicit = inheritAbsentTask(existing, incoming);
      expect(explicit.reminderOffsets).assertEqual('[60]');
      expect(explicit.isNote === true).assertTrue();
    });

    it('inheritsAbsentRepeatOptionsWithoutChangingEitherRow', 0, (): void => {
      const existing = createDefaultRecurringRow('recurring', EARLY);
      existing.repeatOptions = '{"advanceDays":2}';
      const incoming = cloneRecurringRow(existing);
      incoming.repeatOptions = undefined;
      const effective = inheritAbsentRecurring(existing, incoming);
      expect(effective.repeatOptions).assertEqual('{"advanceDays":2}');
      expect(incoming.repeatOptions === undefined).assertTrue();
      expect(recurringContentEqual(existing, effective)).assertTrue();
      incoming.repeatOptions = null;
      expect(inheritAbsentRecurring(existing, incoming).repeatOptions).assertNull();
      incoming.repeatOptions = '{"advanceDays":3}';
      expect(inheritAbsentRecurring(existing, incoming).repeatOptions).assertEqual('{"advanceDays":3}');
      expect(existing.repeatOptions).assertEqual('{"advanceDays":2}');
    });

    it('appliesEqualTimePullsWhenTheServerChangesTheNoteType', 0, (): void => {
      const todo = createDefaultTaskRow('task', EARLY);
      const note = cloneTaskRow(todo);
      note.isNote = true;
      expect(shouldApplyRemoteTask(todo, note, null)).assertTrue();
      expect(shouldApplyRemoteTask(note, todo, null)).assertTrue();
      expect(shouldApplyRemoteTask(todo, note, EARLY)).assertFalse();
      expect(shouldApplyRemoteTask(note, todo, EARLY)).assertFalse();
    });

    it('skipsEqualTimePullEchoesAndInheritsOmissionsFromOlderServers', 0, (): void => {
      const existing = createDefaultTaskRow('task', EARLY);
      existing.reminderOffsets = '[10]';
      existing.isNote = true;
      const incoming = cloneTaskRow(existing);
      expect(shouldApplyRemoteTask(existing, incoming, null)).assertFalse();
      incoming.reminderOffsets = undefined;
      incoming.isNote = undefined;
      expect(shouldApplyRemoteTask(existing, incoming, null)).assertFalse();
      incoming.reminderOffsets = null;
      expect(shouldApplyRemoteTask(existing, incoming, null)).assertTrue();
      incoming.reminderOffsets = undefined;
      incoming.description = '同步更新';
      expect(shouldApplyRemoteTask(existing, incoming, null)).assertTrue();
    });

    it('requiresEqualTimeServerWinsToMatchBothLocalAndPendingRevisions', 0, (): void => {
      const existing = createDefaultTaskRow('task', EARLY);
      const incoming = cloneTaskRow(existing);
      expect(shouldApplyRemoteTask(existing, incoming, EARLY, EARLY)).assertFalse();
      incoming.isNote = true;
      expect(shouldApplyRemoteTask(existing, incoming, EARLY, EARLY)).assertTrue();
      expect(shouldApplyRemoteTask(existing, incoming, LATE, EARLY)).assertFalse();
      expect(shouldApplyRemoteTask(existing, incoming, LATE, LATE)).assertFalse();
      expect(shouldApplyRemoteTask(existing, incoming, null, EARLY)).assertFalse();
    });

    it('rejectsOlderRemoteRowsAndAcceptsNewerOnesEvenWithPendingChanges', 0, (): void => {
      const existing = createDefaultTaskRow('task', EARLY);
      const incoming = cloneTaskRow(existing);
      incoming.updatedAt = LATE;
      expect(shouldApplyRemoteTask(incoming, existing, null)).assertFalse();
      expect(shouldApplyRemoteTask(incoming, existing, LATE, LATE)).assertFalse();
      expect(shouldApplyRemoteTask(existing, incoming, null)).assertTrue();
      expect(shouldApplyRemoteTask(existing, incoming, EARLY)).assertTrue();
      expect(shouldApplyRemoteTask(existing, incoming, EARLY, LATE)).assertTrue();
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
