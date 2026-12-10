import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { Logger } from '../../common/logger';

const DATABASE_VERSION: number = 5;

const SCHEMA: string[] = [
  `CREATE TABLE IF NOT EXISTS tasks (
    id TEXT PRIMARY KEY NOT NULL, description TEXT NOT NULL, type TEXT NOT NULL, status TEXT NOT NULL,
    created_at TEXT NOT NULL, completed_at TEXT, reminder_time TEXT, updated_at TEXT, deleted_at TEXT,
    sticky_content TEXT NOT NULL DEFAULT '', sticky_pos_x REAL NOT NULL DEFAULT 48,
    sticky_pos_y REAL NOT NULL DEFAULT 76, sticky_is_open INTEGER NOT NULL DEFAULT 0,
    sticky_width REAL NOT NULL DEFAULT 420, sticky_height REAL NOT NULL DEFAULT 300,
    tags TEXT NOT NULL DEFAULT '', priority INTEGER NOT NULL DEFAULT 0, due_at TEXT,
    sticky_color TEXT NOT NULL DEFAULT '', sort_order REAL, project TEXT NOT NULL DEFAULT '',
    urgent INTEGER NOT NULL DEFAULT 0, reminder_offsets TEXT, is_note INTEGER)`,
  `CREATE TABLE IF NOT EXISTS recurring_tasks (
    id TEXT PRIMARY KEY NOT NULL, description TEXT NOT NULL, type TEXT NOT NULL, status TEXT NOT NULL,
    created_at TEXT NOT NULL, completed_at TEXT, interval_minutes INTEGER NOT NULL, last_triggered TEXT,
    next_trigger TEXT NOT NULL, is_paused INTEGER NOT NULL DEFAULT 0, start_time TEXT, end_time TEXT,
    updated_at TEXT, deleted_at TEXT, repeat_mode TEXT NOT NULL DEFAULT 'INTERVAL_RANGE',
    schedule_time TEXT, schedule_weekday INTEGER, schedule_day INTEGER, cron_expression TEXT,
    schedule_weekdays INTEGER, tags TEXT NOT NULL DEFAULT '', ends_on TEXT, remaining_count INTEGER,
    temp_trigger TEXT, temp_replaces TEXT, repeat_options TEXT)`,
  `CREATE TABLE IF NOT EXISTS reminder_records (
    id TEXT PRIMARY KEY NOT NULL, reminder_id TEXT NOT NULL, description TEXT NOT NULL, type TEXT NOT NULL,
    trigger_time TEXT NOT NULL, close_time TEXT, action TEXT NOT NULL, updated_at TEXT, deleted_at TEXT)`,
  `CREATE TABLE IF NOT EXISTS time_sessions (
    id TEXT PRIMARY KEY NOT NULL, task_id TEXT, description TEXT NOT NULL DEFAULT '', kind TEXT NOT NULL,
    started_at TEXT NOT NULL, ended_at TEXT NOT NULL, duration_seconds INTEGER NOT NULL DEFAULT 0,
    planned_seconds INTEGER, completed INTEGER NOT NULL DEFAULT 1, updated_at TEXT, deleted_at TEXT)`,
  'CREATE INDEX IF NOT EXISTS idx_time_sessions_task ON time_sessions (task_id)',
  'CREATE INDEX IF NOT EXISTS idx_time_sessions_started ON time_sessions (started_at)',
  'CREATE TABLE IF NOT EXISTS sync_meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)',
  `CREATE TABLE IF NOT EXISTS sync_pending (
    table_name TEXT NOT NULL, row_id TEXT NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY (table_name, row_id))`,
  `CREATE TABLE IF NOT EXISTS reminder_agent_map (
    item_key TEXT PRIMARY KEY NOT NULL, system_reminder_id INTEGER NOT NULL, trigger_at TEXT NOT NULL)`,
  'CREATE INDEX IF NOT EXISTS idx_tasks_reminder ON tasks (status, deleted_at, reminder_time)',
  'CREATE INDEX IF NOT EXISTS idx_recurring_reminder ON recurring_tasks (status, deleted_at, is_paused, next_trigger)'
];

export class RdbManager {
  private store: relationalStore.RdbStore | null = null;
  private queue: Promise<void> = Promise.resolve();

  private readonly context: common.Context;
  private readonly userId: string;

  constructor(context: common.Context, userId: string) {
    this.context = context;
    this.userId = userId;
  }

  open(): Promise<void> {
    return this.enqueue(async () => {
      if (this.store !== null) {
        return;
      }
      const id = this.userId.replace(/[^a-zA-Z0-9-]/g, (char: string): string => `_${char.charCodeAt(0).toString(16)}_`);
      if (id.length === 0) {
        throw new Error('账号标识不能为空');
      }
      const config: relationalStore.StoreConfig = {
        name: `account_${id}.db`,
        securityLevel: relationalStore.SecurityLevel.S2
      };
      const store = await relationalStore.getRdbStore(this.context, config);
      try {
        const previousVersion = store.version;
        await this.transact(store, async (transaction: relationalStore.Transaction) => {
          for (const sql of SCHEMA) {
            await transaction.execute(sql);
          }
          if (previousVersion < 2) {
            await this.ensureColumn(transaction, 'tasks', 'reminder_offsets', 'TEXT');
            await this.ensureColumn(transaction, 'recurring_tasks', 'repeat_options', 'TEXT');
          }
          if (previousVersion < 4) {
            await this.ensureColumn(transaction, 'tasks', 'is_note', 'INTEGER');
          }
          if (previousVersion > 0 && previousVersion < DATABASE_VERSION) {
            await transaction.execute("UPDATE sync_meta SET value = '0' WHERE key = 'server_seq'");
          }
        });
        if (previousVersion < DATABASE_VERSION) {
          store.version = DATABASE_VERSION;
        }
        this.store = store;
      } catch (error) {
        await store.close();
        throw error as Error;
      }
    });
  }

  close(): Promise<void> {
    return this.enqueue(async () => {
      const store = this.store;
      this.store = null;
      await store?.close();
    });
  }

  read<T>(operation: (store: relationalStore.RdbStore) => Promise<T>): Promise<T> {
    return this.enqueue(() => operation(this.requireStore()));
  }

  transaction<T>(operation: (transaction: relationalStore.Transaction) => Promise<T>): Promise<T> {
    return this.enqueue(() => this.transact(this.requireStore(), operation));
  }

  private async ensureColumn(transaction: relationalStore.Transaction, table: string, column: string,
    columnType: string): Promise<void> {
    const rows = await transaction.querySql(`SELECT * FROM ${table} LIMIT 0`);
    try {
      if (rows.columnNames.includes(column)) {
        return;
      }
    } finally {
      rows.close();
    }
    await transaction.execute(`ALTER TABLE ${table} ADD COLUMN ${column} ${columnType}`);
  }

  private requireStore(): relationalStore.RdbStore {
    if (this.store === null) {
      throw new Error('账号数据库未打开');
    }
    return this.store;
  }

  private async transact<T>(store: relationalStore.RdbStore,
    operation: (transaction: relationalStore.Transaction) => Promise<T>): Promise<T> {
    const transaction = await store.createTransaction();
    try {
      const result = await operation(transaction);
      await transaction.commit();
      return result;
    } catch (error) {
      try {
        await transaction.rollback();
      } catch (rollbackError) {
        Logger.error('RdbManager', '数据库事务回滚失败');
      }
      throw error as Error;
    }
  }

  private enqueue<T>(operation: () => Promise<T>): Promise<T> {
    const result = this.queue.then(operation);
    this.queue = result.then(() => {}, () => {});
    return result;
  }
}
