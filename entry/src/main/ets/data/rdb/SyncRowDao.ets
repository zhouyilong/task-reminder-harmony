import { relationalStore } from '@kit.ArkData';
import { EXPIRED_TOMBSTONE_TIME } from '../../common/constants';
import { compareBusinessDateTime, nowString } from '../../common/time';
import { SyncRecurringTaskRow, SyncReminderRecordRow, SyncTaskRow, SyncTimeSessionRow } from '../../models/syncModels';
import { effectiveCompareTime, hasApplicableRemoteChanges, shouldApplyRemoteDecision } from '../../services/sync/lww';
import { RdbManager } from './RdbManager';
import { PendingItem, SyncMetaDao, SyncTable } from './SyncMetaDao';

type SyncRow = SyncTaskRow | SyncRecurringTaskRow | SyncReminderRecordRow | SyncTimeSessionRow;

export abstract class SyncRowDao<Row extends SyncRow> {
  protected readonly db: RdbManager;
  private readonly table: SyncTable;
  private readonly meta: SyncMetaDao;
  private readonly onLocalChange: () => void;

  constructor(db: RdbManager, table: SyncTable,
    meta: SyncMetaDao, onLocalChange: () => void) {
    this.db = db;
    this.table = table;
    this.meta = meta;
    this.onLocalChange = onLocalChange;
  }

  protected abstract readRow(rows: relationalStore.ResultSet): Row;
  protected abstract columns(row: Row): relationalStore.ValuesBucket;
  protected abstract fallbackTime(row: Row): string;

  protected contentEqual(_a: Row, _b: Row): boolean {
    return false;
  }

  protected inheritAbsent(_existing: Row, incoming: Row): Row {
    return incoming;
  }

  protected localColumns(row: Row): relationalStore.ValuesBucket {
    return this.columns(row);
  }

  list(includeDeleted: boolean = false): Promise<Row[]> {
    return this.queryRows(includeDeleted ? '' : 'WHERE deleted_at IS NULL', []);
  }

  listTrash(): Promise<Row[]> {
    return this.queryRows('WHERE deleted_at IS NOT NULL AND deleted_at <> ?', [EXPIRED_TOMBSTONE_TIME]);
  }

  getById(id: string, transaction?: relationalStore.Transaction): Promise<Row | null> {
    if (transaction === undefined) {
      return this.db.read(async (store: relationalStore.RdbStore): Promise<Row | null> =>
        this.readFirst(await store.query(this.byId(id))));
    }
    return transaction.query(this.byId(id)).then((rows: relationalStore.ResultSet) => this.readFirst(rows));
  }

  async insert(row: Row): Promise<void> {
    await this.db.transaction(async (transaction: relationalStore.Transaction) => {
      this.validateId(row.id);
      const values = this.localColumns(row);
      const updatedAt = this.nextTimestamp(row);
      values['id'] = row.id;
      values['updated_at'] = updatedAt;
      await transaction.insert(this.table, values);
      await this.queueChange(row.id, updatedAt, transaction);
    });
    this.notifyLocalChange();
  }

  softDelete(id: string): Promise<boolean> {
    return this.updateLocal(id, (row: Row, timestamp: string): relationalStore.ValuesBucket | null => {
      const values: relationalStore.ValuesBucket = { deleted_at: timestamp };
      return row.deletedAt === null ? values : null;
    });
  }

  restore(id: string): Promise<boolean> {
    return this.updateLocal(id, (row: Row): relationalStore.ValuesBucket | null => {
      const values: relationalStore.ValuesBucket = { deleted_at: null };
      return row.deletedAt !== null && row.deletedAt !== EXPIRED_TOMBSTONE_TIME ? values : null;
    });
  }

  permanentlyDelete(id: string): Promise<boolean> {
    return this.updateLocal(id, (row: Row): relationalStore.ValuesBucket | null => {
      const values: relationalStore.ValuesBucket = { deleted_at: EXPIRED_TOMBSTONE_TIME };
      return row.deletedAt !== null && row.deletedAt !== EXPIRED_TOMBSTONE_TIME ? values : null;
    });
  }

  async upsertFromRemote(row: Row, transaction?: relationalStore.Transaction,
    rejectedRevision?: string): Promise<boolean> {
    if (transaction === undefined) {
      return this.db.transaction((tx: relationalStore.Transaction) => this.upsertFromRemote(row, tx, rejectedRevision));
    }
    this.validateId(row.id);
    // 子类省略远端缺省的可选列，UPDATE 保留现值，INSERT 使用数据库默认的 NULL。
    const fields = this.columns(row);
    const existing = await this.getById(row.id, transaction);
    if (existing === null) {
      fields['id'] = row.id;
      await transaction.insert(this.table, fields);
      return true;
    }
    const effective = this.inheritAbsent(existing, row);
    const comparison = compareBusinessDateTime(this.compareTime(effective), this.compareTime(existing));
    if (!hasApplicableRemoteChanges(comparison, this.contentEqual(existing, effective))) {
      return false;
    }
    const pending = await this.meta.getPending(this.table, row.id, transaction);
    if (!shouldApplyRemoteDecision(comparison, existing.updatedAt, pending, rejectedRevision)) {
      return false;
    }
    await transaction.update(fields, this.byId(row.id));
    if (pending !== null) {
      const item: PendingItem = { tableName: this.table, rowId: row.id, updatedAt: pending };
      await this.meta.acknowledge(item, transaction);
    }
    return true;
  }

  protected queryRows(where: string, args: relationalStore.ValueType[], order: string = 'id'): Promise<Row[]> {
    return this.db.read(async (store: relationalStore.RdbStore): Promise<Row[]> => {
      const result = await store.querySql(`SELECT * FROM ${this.table} ${where} ORDER BY ${order}`, args);
      const rows: Row[] = [];
      try {
        while (result.goToNextRow()) {
          rows.push(this.readRow(result));
        }
        return rows;
      } finally {
        result.close();
      }
    });
  }

  protected async updateLocal(id: string,
    patch: (row: Row, timestamp: string) => relationalStore.ValuesBucket | null): Promise<boolean> {
    const changed = await this.db.transaction(async (transaction: relationalStore.Transaction): Promise<boolean> => {
      const row = await this.getById(id, transaction);
      if (row === null) {
        return false;
      }
      const updatedAt = this.nextTimestamp(row);
      const values = patch(row, updatedAt);
      if (values === null) {
        return false;
      }
      values['updated_at'] = updatedAt;
      await transaction.update(values, this.byId(id));
      await this.queueChange(id, updatedAt, transaction);
      return true;
    });
    if (changed) {
      this.notifyLocalChange();
    }
    return changed;
  }

  protected notifyLocalChange(): void {
    this.onLocalChange();
  }

  protected text(rows: relationalStore.ResultSet, column: string): string {
    return rows.getString(rows.getColumnIndex(column));
  }

  protected nullableText(rows: relationalStore.ResultSet, column: string): string | null {
    const index = rows.getColumnIndex(column);
    return rows.isColumnNull(index) ? null : rows.getString(index);
  }

  protected number(rows: relationalStore.ResultSet, column: string): number {
    return rows.getDouble(rows.getColumnIndex(column));
  }

  protected nullableNumber(rows: relationalStore.ResultSet, column: string): number | null {
    const index = rows.getColumnIndex(column);
    return rows.isColumnNull(index) ? null : rows.getDouble(index);
  }

  protected validField(value: relationalStore.ValueType, type: string, nullable: boolean = false): boolean {
    return (nullable && value === null) || (typeof value === type &&
      (typeof value !== 'number' || Number.isFinite(value)));
  }

  protected byId(id: string): relationalStore.RdbPredicates {
    return new relationalStore.RdbPredicates(this.table).equalTo('id', id);
  }

  private readFirst(rows: relationalStore.ResultSet): Row | null {
    try {
      return rows.goToFirstRow() ? this.readRow(rows) : null;
    } finally {
      rows.close();
    }
  }

  private validateId(id: string): void {
    if (typeof id !== 'string' || id.trim().length === 0) {
      throw new Error('同步行标识无效');
    }
  }

  private compareTime(row: Row): string | null {
    return effectiveCompareTime(row.updatedAt, row.deletedAt, this.fallbackTime(row));
  }

  protected nextTimestamp(row: Row): string {
    const timestamp = nowString();
    const previous = this.compareTime(row);
    if (previous === null || compareBusinessDateTime(timestamp, previous) > 0) {
      return timestamp;
    }
    // Treat the stored wall-clock fields as UTC for arithmetic across daylight saving transitions.
    const wallClock = previous.trim();
    const seconds = wallClock.length === 16 ? wallClock + ':00' : wallClock;
    const next = new Date(Date.parse(seconds + 'Z') + 1).toISOString();
    return next.endsWith('.000Z') ? next.slice(0, -5) : next.slice(0, -1);
  }

  protected async queueChange(id: string, updatedAt: string, transaction: relationalStore.Transaction): Promise<void> {
    const item: PendingItem = { tableName: this.table, rowId: id, updatedAt: updatedAt };
    await this.meta.enqueue(item, transaction);
  }
}
