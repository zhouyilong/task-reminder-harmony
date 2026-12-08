import { relationalStore } from '@kit.ArkData';
import { compareBusinessDateTime } from '../../common/time';
import { parseTimeSessionKind } from '../../models/kinds';
import { SyncTimeSessionRow } from '../../models/syncModels';
import { timeSessionContentEqual } from '../../services/sync/lww';
import { RdbManager } from './RdbManager';
import { SyncMetaDao, SyncTable } from './SyncMetaDao';
import { SyncRowDao } from './SyncRowDao';

export class TimeSessionDao extends SyncRowDao<SyncTimeSessionRow> {
  constructor(db: RdbManager, meta: SyncMetaDao = new SyncMetaDao(db), onLocalChange: () => void = () => {}) {
    super(db, SyncTable.TIME_SESSIONS, meta, onLocalChange);
  }

  listActive(): Promise<SyncTimeSessionRow[]> {
    return this.queryRows('WHERE deleted_at IS NULL', [], 'started_at DESC, id');
  }

  create(row: SyncTimeSessionRow): Promise<void> {
    return this.insert(row);
  }

  async purgeExpiredTombstones(before: string): Promise<void> {
    if (compareBusinessDateTime(before, null) <= 0) {
      throw new Error('清理截止时间无效');
    }
    await this.db.transaction(async (tx: relationalStore.Transaction): Promise<void> => {
      // Pending tombstones must reach the server before local removal.
      await tx.execute(`DELETE FROM time_sessions WHERE deleted_at < ? AND NOT EXISTS (
        SELECT 1 FROM sync_pending WHERE table_name = ? AND row_id = time_sessions.id)`,
        [before, SyncTable.TIME_SESSIONS]);
    });
  }

  protected contentEqual(a: SyncTimeSessionRow, b: SyncTimeSessionRow): boolean {
    return timeSessionContentEqual(a, b);
  }

  protected fallbackTime(row: SyncTimeSessionRow): string {
    return row.startedAt;
  }

  protected readRow(rows: relationalStore.ResultSet): SyncTimeSessionRow {
    return {
      id: this.text(rows, 'id'),
      taskId: this.nullableText(rows, 'task_id'),
      description: this.text(rows, 'description'),
      kind: parseTimeSessionKind(this.text(rows, 'kind')),
      startedAt: this.text(rows, 'started_at'),
      endedAt: this.text(rows, 'ended_at'),
      durationSeconds: this.number(rows, 'duration_seconds'),
      plannedSeconds: this.nullableNumber(rows, 'planned_seconds'),
      completed: this.number(rows, 'completed') !== 0,
      updatedAt: this.nullableText(rows, 'updated_at'),
      deletedAt: this.nullableText(rows, 'deleted_at')
    };
  }

  protected columns(row: SyncTimeSessionRow): relationalStore.ValuesBucket {
    if (!this.validField(row.taskId, 'string', true) || !this.validField(row.description, 'string') ||
      !this.validField(row.kind, 'string') || !this.validField(row.startedAt, 'string') ||
      !this.validField(row.endedAt, 'string') || !Number.isSafeInteger(row.durationSeconds) ||
      (row.plannedSeconds !== null && !Number.isSafeInteger(row.plannedSeconds)) ||
      !this.validField(row.completed, 'boolean') || !this.validField(row.updatedAt, 'string', true) ||
      !this.validField(row.deletedAt, 'string', true)) {
      throw new Error('同步行字段不符合 time_sessions 协议');
    }
    return {
      task_id: row.taskId, description: row.description, kind: row.kind,
      started_at: row.startedAt, ended_at: row.endedAt, duration_seconds: row.durationSeconds,
      planned_seconds: row.plannedSeconds, completed: row.completed, updated_at: row.updatedAt, deleted_at: row.deletedAt
    };
  }
}
