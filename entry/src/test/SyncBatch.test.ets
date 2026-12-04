import { describe, expect, it } from '@ohos/hypium';
import { SYNC_BATCH_MAX_BYTES, SYNC_BATCH_MAX_ROWS } from '../main/ets/common/constants';
import {
  createDefaultRecordRow, createDefaultRecurringRow, createDefaultTaskRow, createEmptyChangeSet
} from '../main/ets/models/syncModels';
import {
  estimateRecordJsonBytes, estimateRecurringJsonBytes, estimateTaskJsonBytes, splitChangeSetIntoBatches
} from '../main/ets/services/sync/batch';

export default function syncBatchTest(): void {
  describe('SyncBatch', () => {
    it('splitsMixedTablesAtTwoHundredRowsWithoutDroppingRows', 0, () => {
      const changes = createEmptyChangeSet();
      for (let index = 0; index < SYNC_BATCH_MAX_ROWS - 1; index++) {
        changes.tasks.push(createDefaultTaskRow('task-' + index));
      }
      changes.recurringTasks.push(createDefaultRecurringRow('recurring'));
      changes.reminderRecords.push(createDefaultRecordRow('record'));
      const batches = splitChangeSetIntoBatches(changes);
      expect(batches.length).assertEqual(2);
      expect(batches[0].tasks.length).assertEqual(199);
      expect(batches[0].recurringTasks[0].id).assertEqual('recurring');
      expect(batches[1].reminderRecords[0].id).assertEqual('record');
      expect(changes.tasks.length).assertEqual(199);
      expect(splitChangeSetIntoBatches(createEmptyChangeSet()).length).assertEqual(0);
    });

    it('countsUtf8BytesAndOnlySplitsWhenTheLimitIsExceeded', 0, () => {
      const changes = createEmptyChangeSet();
      const task = createDefaultTaskRow('t');
      task.description = '中文😀';
      task.stickyContent = '😀';
      const recurring = createDefaultRecurringRow('r');
      recurring.cronExpression = '0 9 * * *';
      const record = createDefaultRecordRow('z', 't');
      expect(estimateTaskJsonBytes(task)).assertEqual(528);
      expect(estimateRecurringJsonBytes(recurring)).assertEqual(522);
      expect(estimateRecordJsonBytes(record)).assertEqual(322);
      changes.tasks.push(task);
      changes.recurringTasks.push(recurring);
      changes.reminderRecords.push(record);
      expect(splitChangeSetIntoBatches(changes, 3, 1372).length).assertEqual(1);
      const split = splitChangeSetIntoBatches(changes, 3, 1371);
      expect(split.length).assertEqual(2);
      expect(split[0].reminderRecords.length).assertEqual(0);
      expect(split[1].reminderRecords[0].id).assertEqual('z');
    });

    it('keepsAnOversizedStickyNoteInItsOwnBatch', 0, () => {
      const changes = createEmptyChangeSet();
      const big = createDefaultTaskRow('large');
      big.stickyContent = '字'.repeat(350000);
      expect(estimateTaskJsonBytes(big) > SYNC_BATCH_MAX_BYTES).assertTrue();
      changes.tasks.push(createDefaultTaskRow('before'), big, createDefaultTaskRow('after'));
      const batches = splitChangeSetIntoBatches(changes);
      expect(batches.length).assertEqual(3);
      expect(batches[1].tasks.length).assertEqual(1);
      expect(batches[1].tasks[0].id).assertEqual('large');
      expect(batches[2].tasks[0].id).assertEqual('after');
    });

    it('splitsAtTheDefaultByteLimitBelowTheRowLimit', 0, () => {
      const changes = createEmptyChangeSet();
      for (let index = 0; index < 3; index++) {
        const task = createDefaultTaskRow('task-' + index);
        task.stickyContent = '中'.repeat(100000);
        changes.tasks.push(task);
      }
      const batches = splitChangeSetIntoBatches(changes);
      expect(batches.length).assertEqual(2);
      expect(batches[0].tasks.length).assertEqual(2);
      expect(batches[1].tasks[0].id).assertEqual('task-2');
    });
  });
}
