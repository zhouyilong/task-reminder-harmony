import { relationalStore } from '@kit.ArkData';
import { ReminderActionValue } from '../../models/kinds';
import { SyncReminderRecordRow } from '../../models/syncModels';
import { recordContentEqual } from '../../services/sync/lww';
import { RdbManager } from './RdbManager';
import { SyncMetaDao, SyncTable } from './SyncMetaDao';
import { SyncRowDao } from './SyncRowDao';

export interface RecordUpdatePatch {
  description?: string;
  closeTime?: string | null;
  action?: ReminderActionValue;
}

export class RecordDao extends SyncRowDao<SyncReminderRecordRow> {
  constructor(db: RdbManager, meta: SyncMetaDao = new SyncMetaDao(db), onLocalChange: () => void = () => {}) {
    super(db, SyncTable.RECORDS, meta, onLocalChange);
  }

  update(id: string, patch: RecordUpdatePatch): Promise<boolean> {
    return this.updateLocal(id, (row: SyncReminderRecordRow): relationalStore.ValuesBucket | null => {
      if (row.deletedAt !== null) {
        return null;
      }
      const values: relationalStore.ValuesBucket = {};
      if (patch.description !== undefined) {
        values['description'] = patch.description;
      }
      if (patch.closeTime !== undefined) {
        values['close_time'] = patch.closeTime;
      }
      if (patch.action !== undefined) {
        values['action'] = patch.action;
      }
      return Object.keys(values).length > 0 ? values : null;
    });
  }

  protected fallbackTime(row: SyncReminderRecordRow): string {
    return row.triggerTime;
  }

  protected contentEqual(a: SyncReminderRecordRow, b: SyncReminderRecordRow): boolean {
    return recordContentEqual(a, b);
  }

  protected readRow(rows: relationalStore.ResultSet): SyncReminderRecordRow {
    return {
      id: this.text(rows, 'id'),
      reminderId: this.text(rows, 'reminder_id'),
      description: this.text(rows, 'description'),
      type: this.text(rows, 'type'),
      triggerTime: this.text(rows, 'trigger_time'),
      closeTime: this.nullableText(rows, 'close_time'),
      action: this.text(rows, 'action'),
      updatedAt: this.nullableText(rows, 'updated_at'),
      deletedAt: this.nullableText(rows, 'deleted_at')
    };
  }

  protected columns(row: SyncReminderRecordRow): relationalStore.ValuesBucket {
    if (!this.validField(row.reminderId, 'string') ||
      !this.validField(row.description, 'string') ||
      !this.validField(row.type, 'string') ||
      !this.validField(row.triggerTime, 'string') ||
      !this.validField(row.closeTime, 'string', true) ||
      !this.validField(row.action, 'string') ||
      !this.validField(row.updatedAt, 'string', true) ||
      !this.validField(row.deletedAt, 'string', true)) {
      throw new Error('同步行字段不符合 records 协议');
    }
    return {
      reminder_id: row.reminderId,
      description: row.description,
      type: row.type,
      trigger_time: row.triggerTime,
      close_time: row.closeTime,
      action: row.action,
      updated_at: row.updatedAt,
      deleted_at: row.deletedAt
    };
  }
}
