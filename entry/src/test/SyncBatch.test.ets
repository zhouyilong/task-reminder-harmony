import { describe, expect, it } from '@ohos/hypium';
import { isJsonField } from '../main/ets/common/jsonFields';
import { MAX_REMINDER_OFFSETS_BYTES, MAX_REPEAT_OPTIONS_BYTES, SYNC_BATCH_MAX_BYTES, SYNC_BATCH_MAX_ROWS } from '../main/ets/common/constants';
import {
  createDefaultRecordRow, createDefaultRecurringRow, createDefaultTaskRow, createEmptyChangeSet
} from '../main/ets/models/syncModels';
import {
  estimateRecordJsonBytes, estimateRecurringJsonBytes, estimateTaskJsonBytes, splitChangeSetIntoBatches
} from '../main/ets/services/sync/batch';

import { createDefaultTimeSessionRow, SyncChangeSet } from '../main/ets/models/syncModels';
import { estimateTimeSessionJsonBytes } from '../main/ets/services/sync/batch';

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

    it('includesTheNewStringColumnsInTheUtf8BatchBudget', 0, () => {
      const task = createDefaultTaskRow('t');
      const recurring = createDefaultRecurringRow('r');
      const budget = estimateTaskJsonBytes(task) + estimateRecurringJsonBytes(recurring);
      const taskBase = estimateTaskJsonBytes(task);
      const recurringBase = estimateRecurringJsonBytes(recurring);
      task.reminderOffsets = '[60,0]';
      recurring.repeatOptions = '{"标记":"😀"}';
      expect(estimateTaskJsonBytes(task) - taskBase).assertEqual(6);
      expect(estimateRecurringJsonBytes(recurring) - recurringBase).assertEqual(17);
      const changes = createEmptyChangeSet();
      changes.tasks.push(task);
      changes.recurringTasks.push(recurring);
      expect(splitChangeSetIntoBatches(changes, 2, budget + 23).length).assertEqual(1);
      expect(splitChangeSetIntoBatches(changes, 2, budget + 22).length).assertEqual(2);
    });

    it('validatesExtensionJsonShapeAndUtf8Limits', 0, () => {
      expect(isJsonField(undefined, MAX_REMINDER_OFFSETS_BYTES, true)).assertTrue();
      expect(isJsonField(null, MAX_REPEAT_OPTIONS_BYTES, false)).assertTrue();
      expect(isJsonField('[0,60]', MAX_REMINDER_OFFSETS_BYTES, true)).assertTrue();
      expect(isJsonField('[0,60' , MAX_REMINDER_OFFSETS_BYTES, true)).assertFalse();
      expect(isJsonField('{}', MAX_REMINDER_OFFSETS_BYTES, true)).assertFalse();
      expect(isJsonField('[]', MAX_REPEAT_OPTIONS_BYTES, false)).assertFalse();
      expect(isJsonField('null', MAX_REPEAT_OPTIONS_BYTES, false)).assertFalse();
      expect(isJsonField('[0]' + ' '.repeat(253), MAX_REMINDER_OFFSETS_BYTES, true)).assertTrue();
      expect(isJsonField('[0]' + ' '.repeat(254), MAX_REMINDER_OFFSETS_BYTES, true)).assertFalse();
      expect(isJsonField('{"x":"' + '😀'.repeat(254) + '"}', MAX_REPEAT_OPTIONS_BYTES, false)).assertTrue();
      expect(isJsonField('{"x":"' + '😀'.repeat(255) + '"}', MAX_REPEAT_OPTIONS_BYTES, false)).assertFalse();
    });

    it('omitsEmptyTimeSessionsFromLegacyPayloads', 0, (): void => {
      const legacy = JSON.parse('{"tasks":[],"recurringTasks":[],"reminderRecords":[]}') as SyncChangeSet;
      expect(legacy.timeSessions === undefined).assertTrue();
      expect(splitChangeSetIntoBatches(legacy).length).assertEqual(0);
      legacy.tasks.push(createDefaultTaskRow('task'));
      legacy.timeSessions = [];
      const batches = splitChangeSetIntoBatches(legacy);
      expect(batches.length).assertEqual(1);
      expect(JSON.stringify(batches[0]).includes('timeSessions')).assertFalse();
    });

    it('reservesRowsAndUtf8BytesForTimeSessions', 0, (): void => {
      const changes = createEmptyChangeSet();
      const record = createDefaultRecordRow('r', 'task');
      const session = createDefaultTimeSessionRow('s');
      session.taskId = 'task';
      session.description = '专注😀';
      expect(estimateTimeSessionJsonBytes(session)).assertEqual(335);
      changes.reminderRecords.push(record);
      changes.timeSessions = [session];
      const size = estimateRecordJsonBytes(record) + estimateTimeSessionJsonBytes(session);
      expect(splitChangeSetIntoBatches(changes, 2, size).length).assertEqual(1);
      const split = splitChangeSetIntoBatches(changes, 2, size - 1);
      expect(split.length).assertEqual(2);
      expect(split[0].timeSessions === undefined).assertTrue();
      expect(split[1].timeSessions?.[0]?.id).assertEqual('s');
      expect(splitChangeSetIntoBatches(changes, 1, size).length).assertEqual(2);
    });
  });
}
