import { utf8Length } from '../../common/jsonFields';
import { SYNC_BATCH_MAX_BYTES, SYNC_BATCH_MAX_ROWS } from '../../common/constants';
import {
  createEmptyChangeSet, SyncChangeSet, SyncRecurringTaskRow, SyncReminderRecordRow, SyncTaskRow, SyncTimeSessionRow
} from '../../models/syncModels';

export function estimateTaskJsonBytes(row: SyncTaskRow): number {
  const stickyBytes = utf8Length(row.stickyContent);
  return 512 + utf8Length(row.id) + utf8Length(row.description) + stickyBytes + Math.floor(stickyBytes / 4) +
    utf8Length(row.tags) + utf8Length(row.stickyColor) + utf8Length(row.project) + utf8Length(row.reminderOffsets ?? '');
}

export function estimateRecurringJsonBytes(row: SyncRecurringTaskRow): number {
  return 512 + utf8Length(row.id) + utf8Length(row.description) + utf8Length(row.tags) +
    utf8Length(row.cronExpression ?? '') + utf8Length(row.repeatOptions ?? '');
}

export function estimateRecordJsonBytes(row: SyncReminderRecordRow): number {
  return 320 + utf8Length(row.id) + utf8Length(row.reminderId) + utf8Length(row.description);
}

export function estimateTimeSessionJsonBytes(row: SyncTimeSessionRow): number {
  return 320 + utf8Length(row.id) + utf8Length(row.taskId ?? '') + utf8Length(row.description);
}

class BatchAccumulator {
  private batches: SyncChangeSet[] = [];
  private current: SyncChangeSet = createEmptyChangeSet();
  private rowCount: number = 0;
  private byteCount: number = 0;
  private maxRows: number;
  private maxBytes: number;

  constructor(maxRows: number, maxBytes: number) {
    this.maxRows = maxRows;
    this.maxBytes = maxBytes;
  }

  reserve(rowBytes: number): SyncChangeSet {
    if (this.rowCount > 0 && (this.rowCount >= this.maxRows || this.byteCount + rowBytes > this.maxBytes)) {
      this.batches.push(this.current);
      this.current = createEmptyChangeSet();
      this.rowCount = 0;
      this.byteCount = 0;
    }
    this.rowCount++;
    this.byteCount += rowBytes;
    return this.current;
  }

  finish(): SyncChangeSet[] {
    if (this.rowCount > 0) {
      this.batches.push(this.current);
    }
    return this.batches;
  }
}

export function splitChangeSetIntoBatches(changes: SyncChangeSet, maxRows: number = SYNC_BATCH_MAX_ROWS,
  maxBytes: number = SYNC_BATCH_MAX_BYTES): SyncChangeSet[] {
  const batches = new BatchAccumulator(Math.max(1, Math.floor(maxRows)), Math.max(1, Math.floor(maxBytes)));
  for (const row of changes.tasks) {
    batches.reserve(estimateTaskJsonBytes(row)).tasks.push(row);
  }
  for (const row of changes.recurringTasks) {
    batches.reserve(estimateRecurringJsonBytes(row)).recurringTasks.push(row);
  }
  for (const row of changes.reminderRecords) {
    batches.reserve(estimateRecordJsonBytes(row)).reminderRecords.push(row);
  }
  for (const row of changes.timeSessions ?? []) {
    const batch = batches.reserve(estimateTimeSessionJsonBytes(row));
    const sessions = batch.timeSessions ?? [];
    sessions.push(row);
    batch.timeSessions = sessions;
  }
  return batches.finish();
}
