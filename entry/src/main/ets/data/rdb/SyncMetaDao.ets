import { relationalStore } from '@kit.ArkData';
import { RdbManager } from './RdbManager';

export enum SyncTable {
  TASKS = 'tasks',
  RECURRING = 'recurring_tasks',
  RECORDS = 'reminder_records',
  TIME_SESSIONS = 'time_sessions'
}

export interface PendingItem {
  tableName: SyncTable;
  rowId: string;
  updatedAt: string;
}

export interface AgentReminderRecord {
  itemKey: string;
  systemReminderId: number;
  triggerAt: string;
}

export class SyncMetaDao {
  private readonly db: RdbManager;

  constructor(db: RdbManager) {
    this.db = db;
  }

  async getServerSeq(): Promise<number> {
    const seq = Number(await this.getMeta('server_seq') ?? '0');
    if (!Number.isSafeInteger(seq) || seq < 0) {
      throw new Error('本地同步游标无效');
    }
    return seq;
  }

  async getMeta(key: string, transaction?: relationalStore.Transaction): Promise<string | null> {
    if (transaction === undefined) {
      return this.db.read(async (store: relationalStore.RdbStore): Promise<string | null> =>
        this.readMetaValue(await store.querySql('SELECT value FROM sync_meta WHERE key = ?', [key])));
    }
    return this.readMetaValue(await transaction.querySql('SELECT value FROM sync_meta WHERE key = ?', [key]));
  }

  private readMetaValue(rows: relationalStore.ResultSet): string | null {
    try {
      return rows.goToFirstRow() ? rows.getString(0) : null;
    } finally {
      rows.close();
    }
  }

  async setMeta(key: string, value: string, transaction?: relationalStore.Transaction): Promise<void> {
    if (transaction === undefined) {
      await this.db.transaction((tx: relationalStore.Transaction) => this.setMeta(key, value, tx));
      return;
    }
    await transaction.execute('INSERT INTO sync_meta (key, value) VALUES (?, ?) ' +
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value', [key, value]);
  }

  async listPending(limit: number, transaction: relationalStore.Transaction,
    excludeTable?: SyncTable): Promise<PendingItem[]> {
    const select = 'SELECT table_name, row_id, updated_at FROM sync_pending';
    const order = 'ORDER BY updated_at, table_name, row_id LIMIT ?';
    const rows = excludeTable === undefined ? await transaction.querySql(`${select} ${order}`, [limit]) :
      await transaction.querySql(`${select} WHERE table_name <> ? ${order}`, [excludeTable, limit]);
    const pending: PendingItem[] = [];
    try {
      while (rows.goToNextRow()) {
        const table = rows.getString(0);
        if (table !== SyncTable.TASKS && table !== SyncTable.RECURRING && table !== SyncTable.RECORDS &&
          table !== SyncTable.TIME_SESSIONS) {
          throw new Error('本地待推送表名无效');
        }
        const item: PendingItem = { tableName: table, rowId: rows.getString(1), updatedAt: rows.getString(2) };
        pending.push(item);
      }
    } finally {
      rows.close();
    }
    return pending;
  }

  async getPending(table: SyncTable, id: string, transaction: relationalStore.Transaction): Promise<string | null> {
    const rows = await transaction.querySql('SELECT updated_at FROM sync_pending WHERE table_name = ? AND row_id = ?',
      [table, id]);
    try {
      return rows.goToFirstRow() ? rows.getString(0) : null;
    } finally {
      rows.close();
    }
  }

  async enqueue(item: PendingItem, transaction: relationalStore.Transaction): Promise<void> {
    await transaction.execute('INSERT INTO sync_pending (table_name, row_id, updated_at) VALUES (?, ?, ?) ' +
      'ON CONFLICT(table_name, row_id) DO UPDATE SET updated_at = excluded.updated_at',
      [item.tableName, item.rowId, item.updatedAt]);
  }

  async acknowledge(item: PendingItem, transaction: relationalStore.Transaction): Promise<void> {
    await transaction.execute('DELETE FROM sync_pending WHERE table_name = ? AND row_id = ? AND updated_at = ?',
      [item.tableName, item.rowId, item.updatedAt]);
  }

  listAgentReminders(): Promise<AgentReminderRecord[]> {
    return this.db.read(async (store: relationalStore.RdbStore): Promise<AgentReminderRecord[]> => {
      const rows = await store.querySql('SELECT item_key, system_reminder_id, trigger_at FROM reminder_agent_map');
      const reminders: AgentReminderRecord[] = [];
      try {
        while (rows.goToNextRow()) {
          const reminder: AgentReminderRecord = {
            itemKey: rows.getString(0), systemReminderId: rows.getLong(1), triggerAt: rows.getString(2)
          };
          reminders.push(reminder);
        }
      } finally {
        rows.close();
      }
      return reminders;
    });
  }

  saveAgentReminder(record: AgentReminderRecord): Promise<void> {
    return this.db.transaction(async (transaction: relationalStore.Transaction) => {
      await transaction.execute(
        'INSERT INTO reminder_agent_map (item_key, system_reminder_id, trigger_at) VALUES (?, ?, ?) ' +
        'ON CONFLICT(item_key) DO UPDATE SET system_reminder_id = excluded.system_reminder_id, trigger_at = excluded.trigger_at',
        [record.itemKey, record.systemReminderId, record.triggerAt]);
    });
  }

  removeAgentReminder(itemKey: string): Promise<void> {
    return this.db.transaction(async (transaction: relationalStore.Transaction) => {
      await transaction.execute('DELETE FROM reminder_agent_map WHERE item_key = ?', [itemKey]);
    });
  }

  clearAgentReminders(): Promise<void> {
    return this.db.transaction(async (transaction: relationalStore.Transaction) => {
      await transaction.execute('DELETE FROM reminder_agent_map');
    });
  }
}
