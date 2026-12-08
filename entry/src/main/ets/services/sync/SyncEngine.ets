import { relationalStore } from '@kit.ArkData';
import { PUSH_DEBOUNCE_MS, SCHEMA_VERSION, SYNC_BATCH_MAX_ROWS, SYNC_PULL_LIMIT } from '../../common/constants';
import { nowString } from '../../common/time';
import { RdbManager } from '../../data/rdb/RdbManager';
import { RecordDao } from '../../data/rdb/RecordDao';
import { RecurringDao } from '../../data/rdb/RecurringDao';
import { PendingItem, SyncMetaDao, SyncTable } from '../../data/rdb/SyncMetaDao';
import { TaskDao } from '../../data/rdb/TaskDao';
import { TimeSessionDao } from '../../data/rdb/TimeSessionDao';
import {
  createEmptyChangeSet, SyncChangeSet, SyncPullResponse, SyncPushRequest, SyncPushResponse
} from '../../models/syncModels';
import { ApiClient, ApiError } from '../http/ApiClient';
import { splitChangeSetIntoBatches } from './batch';

export interface SyncResult {
  changed: boolean;
  serverSeq: number;
  pushedCount: number;
  pulledCount: number;
}

export interface SyncHooks {
  onStart?: () => void;
  onApplied?: () => void;
  onFinish?: (result: SyncResult) => void;
  onError?: (error: Error) => void;
}

interface PendingBatch {
  changes: SyncChangeSet;
  items: Map<string, PendingItem>;
}

export class SyncEngine {
  private queue: Promise<void> = Promise.resolve();
  private timer: number = -1;
  private stopped = false;

  private readonly api: ApiClient;
  private readonly db: RdbManager;
  private readonly tasks: TaskDao;
  private readonly recurring: RecurringDao;
  private readonly records: RecordDao;
  private readonly timeSessions: TimeSessionDao;
  private readonly supportsTimeSessions: () => boolean;
  private readonly meta: SyncMetaDao;
  private readonly deviceId: string;
  private readonly hooks: SyncHooks;

  constructor(api: ApiClient, db: RdbManager,
    tasks: TaskDao, recurring: RecurringDao, records: RecordDao,
    timeSessions: TimeSessionDao, meta: SyncMetaDao, deviceId: string,
    supportsTimeSessions: () => boolean, hooks: SyncHooks = {}) {
    this.api = api;
    this.db = db;
    this.tasks = tasks;
    this.recurring = recurring;
    this.records = records;
    this.timeSessions = timeSessions;
    this.supportsTimeSessions = supportsTimeSessions;
    this.meta = meta;
    this.deviceId = deviceId;
    this.hooks = hooks;
  }

  schedulePush(): void {
    this.cancelScheduledPush();
    if (!this.stopped) {
      this.timer = setTimeout(() => {
        this.timer = -1;
        this.syncNow().catch(() => {});
      }, PUSH_DEBOUNCE_MS);
    }
  }

  cancelScheduledPush(): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  stop(): void {
    this.stopped = true;
    this.cancelScheduledPush();
  }

  syncNow(): Promise<SyncResult> {
    this.cancelScheduledPush();
    const result = this.queue.then(() => this.run());
    this.queue = result.then(() => {}, () => {});
    return result;
  }

  private async run(): Promise<SyncResult> {
    this.ensureActive();
    this.hooks.onStart?.();
    try {
      const result: SyncResult = {
        changed: false, pushedCount: 0, pulledCount: 0, serverSeq: await this.meta.getServerSeq()
      };
      await this.push(result);
      await this.pull(result);
      this.ensureActive();
      this.hooks.onFinish?.(result);
      return result;
    } catch (error) {
      if (!this.stopped) {
        this.hooks.onError?.(error as Error);
      }
      throw error as Error;
    }
  }

  private async push(result: SyncResult): Promise<void> {
    while (!this.stopped) {
      const pending = await this.db.transaction((tx: relationalStore.Transaction) => this.readPending(tx));
      if (pending.items.size === 0) {
        return;
      }
      for (const changes of splitChangeSetIntoBatches(pending.changes)) {
        this.ensureActive();
        const request: SyncPushRequest = { deviceId: this.deviceId, changes: changes };
        const sent = this.batchItems(changes, pending.items);
        const response = await this.api.postJson<SyncPushResponse>('/sync/push', request);
        this.validatePush(response, sent);
        this.ensureActive();
        const changed = await this.db.transaction(async (tx: relationalStore.Transaction): Promise<number> => {
          this.ensureActive();
          const applied = await this.apply(response.serverWins, tx, sent);
          for (const item of sent.values()) {
            await this.meta.acknowledge(item, tx);
          }
          return applied;
        });
        result.pushedCount += sent.size;
        this.recordApplied(result, changed);
      }
    }
  }

  private async pull(result: SyncResult): Promise<void> {
    let cursor = result.serverSeq;
    while (true) {
      this.ensureActive();
      const page = await this.api.getJson<SyncPullResponse>(`/sync/pull?since=${cursor}&limit=${SYNC_PULL_LIMIT}`);
      if (!page || !Number.isSafeInteger(page.serverSeq) || page.serverSeq < cursor ||
        typeof page.hasMore !== 'boolean' || (page.hasMore && page.serverSeq === cursor)) {
        throw this.invalidResponse();
      }
      this.validateChanges(page.changes);
      this.ensureActive();
      const changed = await this.db.transaction(async (tx: relationalStore.Transaction): Promise<number> => {
        this.ensureActive();
        const applied = await this.apply(page.changes, tx);
        if (!page.hasMore) {
          const timestamp = nowString();
          await this.meta.setMeta('server_seq', page.serverSeq.toString(), tx);
          await this.meta.setMeta('schema_version', SCHEMA_VERSION, tx);
          await this.meta.setMeta('last_sync_at', timestamp, tx);
          await this.meta.setMeta('last_pull_at', timestamp, tx);
        }
        return applied;
      });
      result.pulledCount += this.count(page.changes);
      this.recordApplied(result, changed);
      cursor = page.serverSeq;
      if (!page.hasMore) {
        result.serverSeq = cursor;
        return;
      }
    }
  }

  private async readPending(tx: relationalStore.Transaction): Promise<PendingBatch> {
    this.ensureActive();
    const changes = createEmptyChangeSet();
    const items = new Map<string, PendingItem>();
    const excluded = this.supportsTimeSessions() ? undefined : SyncTable.TIME_SESSIONS;
    for (const item of await this.meta.listPending(SYNC_BATCH_MAX_ROWS, tx, excluded)) {
      switch (item.tableName) {
        case SyncTable.TASKS: {
          const row = await this.tasks.getById(item.rowId, tx);
          if (row !== null) {
            changes.tasks.push(row);
          }
          break;
        }
        case SyncTable.RECURRING: {
          const row = await this.recurring.getById(item.rowId, tx);
          if (row !== null) {
            changes.recurringTasks.push(row);
          }
          break;
        }
        case SyncTable.RECORDS: {
          const row = await this.records.getById(item.rowId, tx);
          if (row !== null) {
            changes.reminderRecords.push(row);
          }
          break;
        }
        case SyncTable.TIME_SESSIONS: {
          const row = await this.timeSessions.getById(item.rowId, tx);
          if (row !== null) {
            const sessions = changes.timeSessions ?? [];
            sessions.push(row);
            changes.timeSessions = sessions;
          }
          break;
        }
      }
      items.set(this.key(item.tableName, item.rowId), item);
    }
    if (this.count(changes) !== items.size) {
      throw new Error('待推送队列与本地行不一致');
    }
    return { changes: changes, items: items };
  }

  private async apply(changes: SyncChangeSet, tx: relationalStore.Transaction,
    sent?: Map<string, PendingItem>): Promise<number> {
    let applied = 0;
    for (const row of changes.tasks) {
      const revision = sent?.get(this.key(SyncTable.TASKS, row.id))?.updatedAt;
      if (await this.tasks.upsertFromRemote(row, tx, revision)) {
        applied++;
      }
    }
    for (const row of changes.recurringTasks) {
      const revision = sent?.get(this.key(SyncTable.RECURRING, row.id))?.updatedAt;
      if (await this.recurring.upsertFromRemote(row, tx, revision)) {
        applied++;
      }
    }
    for (const row of changes.reminderRecords) {
      const revision = sent?.get(this.key(SyncTable.RECORDS, row.id))?.updatedAt;
      if (await this.records.upsertFromRemote(row, tx, revision)) {
        applied++;
      }
    }
    for (const row of changes.timeSessions ?? []) {
      const revision = sent?.get(this.key(SyncTable.TIME_SESSIONS, row.id))?.updatedAt;
      if (await this.timeSessions.upsertFromRemote(row, tx, revision)) {
        applied++;
      }
    }
    return applied;
  }

  private batchItems(changes: SyncChangeSet, pending: Map<string, PendingItem>): Map<string, PendingItem> {
    const sent = new Map<string, PendingItem>();
    for (const key of this.rowKeys(changes)) {
      const item = pending.get(key);
      if (item === undefined) {
        throw new Error('待推送批次缺少本地版本');
      }
      sent.set(key, item);
    }
    return sent;
  }

  private rowKeys(changes: SyncChangeSet): string[] {
    return changes.tasks.map((row) => this.key(SyncTable.TASKS, row.id))
      .concat(changes.recurringTasks.map((row) => this.key(SyncTable.RECURRING, row.id)))
      .concat(changes.reminderRecords.map((row) => this.key(SyncTable.RECORDS, row.id)))
      .concat((changes.timeSessions ?? []).map((row) => this.key(SyncTable.TIME_SESSIONS, row.id)));
  }

  private validatePush(response: SyncPushResponse, sent: Map<string, PendingItem>): void {
    if (!response || !Number.isSafeInteger(response.serverSeq) || response.serverSeq < 0 ||
      !Number.isSafeInteger(response.accepted) || response.accepted < 0 ||
      !Number.isSafeInteger(response.rejected) || response.rejected < 0 ||
      response.accepted + response.rejected !== sent.size) {
      throw this.invalidResponse();
    }
    this.validateChanges(response.serverWins);
    const wins = this.rowKeys(response.serverWins);
    const distinct = new Set<string>();
    for (const key of wins) {
      if (!sent.has(key) || distinct.has(key)) {
        throw this.invalidResponse();
      }
      distinct.add(key);
    }
    if (wins.length !== response.rejected) {
      throw this.invalidResponse();
    }
  }

  private validateChanges(changes: SyncChangeSet): void {
    if (!changes || !Array.isArray(changes.tasks) || !Array.isArray(changes.recurringTasks) ||
      !Array.isArray(changes.reminderRecords) ||
      changes.tasks.some((row) => !row || typeof row.id !== 'string') ||
      changes.recurringTasks.some((row) => !row || typeof row.id !== 'string') ||
      changes.reminderRecords.some((row) => !row || typeof row.id !== 'string') ||
      (changes.timeSessions !== undefined && (!Array.isArray(changes.timeSessions) ||
        changes.timeSessions.some((row) => !row || typeof row.id !== 'string' || row.id.trim() === '')))) {
      throw this.invalidResponse();
    }
  }

  private recordApplied(result: SyncResult, count: number): void {
    if (count > 0) {
      result.changed = true;
      this.hooks.onApplied?.();
    }
  }

  private count(changes: SyncChangeSet): number {
    return changes.tasks.length + changes.recurringTasks.length + changes.reminderRecords.length +
      (changes.timeSessions?.length ?? 0);
  }

  private key(table: SyncTable, id: string): string {
    return `${table}:${id}`;
  }

  private ensureActive(): void {
    if (this.stopped) {
      throw new ApiError(0, 'session_changed', '同步会话已结束');
    }
  }

  private invalidResponse(): ApiError {
    return new ApiError(0, 'invalid_response', '服务器返回了无效同步数据');
  }
}
