import { relationalStore } from '@kit.ArkData';
import { MAX_REMINDER_OFFSETS_BYTES } from '../../common/constants';
import { nextReminderCursor, reminderOffsetsFromDb } from '../../common/due';
import { isJsonField } from '../../common/jsonFields';
import { normalizePriority, normalizeProject, normalizeStickyColor, tagsToDb } from '../../common/normalize';
import { isKnownTaskStatus, TaskStatus, TaskStatusValue, TaskTypeValue } from '../../models/kinds';
import { nowString } from '../../common/time';
import { createDefaultTaskRow, SyncTaskRow } from '../../models/syncModels';
import { inheritAbsentTask, taskContentEqual } from '../../services/sync/lww';
import { RdbManager } from './RdbManager';
import { SyncMetaDao, SyncTable } from './SyncMetaDao';
import { SyncRowDao } from './SyncRowDao';

export interface TaskUpdatePatch {
  reminderOffsets?: string | null;
  isNote?: boolean;
  description?: string;
  type?: TaskTypeValue;
  status?: TaskStatusValue;
  reminderTime?: string | null;
  stickyContent?: string;
  tags?: string;
  priority?: number;
  dueAt?: string | null;
  stickyColor?: string;
  sortOrder?: number | null;
  project?: string;
  urgent?: boolean;
}

export class TaskDao extends SyncRowDao<SyncTaskRow> {
  constructor(db: RdbManager, meta: SyncMetaDao = new SyncMetaDao(db), onLocalChange: () => void = () => {}) {
    super(db, SyncTable.TASKS, meta, onLocalChange);
  }

  createRecurringTodo(id: string, description: string, tags: string, dueAt: string,
    timestamp: string = nowString()): Promise<SyncTaskRow | null> {
    return this.createGeneratedTodo(id, description, '', tags.split(','), dueAt, timestamp);
  }

  async createGeneratedTodo(id: string, description: string, stickyContent: string, tags: string[], dueAt: string,
    timestamp: string = nowString()): Promise<SyncTaskRow | null> {
    if (id.trim() === '') {
      throw new Error('同步行标识无效');
    }
    const created = await this.db.transaction(async (tx: relationalStore.Transaction): Promise<SyncTaskRow | null> => {
      // 已完成的行和墓碑也占用当天的确定性 ID。
      if (await this.getById(id, tx) !== null) {
        return null;
      }
      const row = createDefaultTaskRow(id, timestamp);
      row.description = description;
      row.stickyContent = stickyContent;
      row.tags = tagsToDb(tags);
      row.dueAt = dueAt;
      const values = this.columns(row);
      values['id'] = id;
      await tx.insert(SyncTable.TASKS, values);
      await this.queueChange(id, timestamp, tx);
      return row;
    });
    if (created !== null) {
      this.notifyLocalChange();
    }
    return created;
  }

  async setQuadrant(id: string, priority: number, urgent: boolean): Promise<SyncTaskRow | null> {
    const normalized = normalizePriority(priority);
    let changed = false;
    const row = await this.db.transaction(async (tx: relationalStore.Transaction): Promise<SyncTaskRow | null> => {
      const current = await this.getById(id, tx);
      if (current === null || current.deletedAt !== null || current.status === TaskStatus.COMPLETED) {
        return null;
      }
      if (current.priority !== normalized || current.urgent !== urgent) {
        const timestamp = this.nextTimestamp(current);
        const patch: relationalStore.ValuesBucket = { priority: normalized, urgent: urgent, updated_at: timestamp };
        await tx.update(patch, this.byId(id));
        await this.queueChange(id, timestamp, tx);
        current.priority = normalized;
        current.urgent = urgent;
        current.updatedAt = timestamp;
        changed = true;
      }
      return current;
    });
    if (changed) {
      this.notifyLocalChange();
    }
    return row;
  }

  setPriority(id: string, priority: number): Promise<SyncTaskRow | null> {
    return this.updateTaskImportance(id, normalizePriority(priority), undefined);
  }

  setUrgent(id: string, urgent: boolean): Promise<SyncTaskRow | null> {
    return this.updateTaskImportance(id, undefined, urgent);
  }

  private async updateTaskImportance(id: string, priority: number | undefined,
    urgent: boolean | undefined): Promise<SyncTaskRow | null> {
    let changed = false;
    const row = await this.db.transaction(async (tx: relationalStore.Transaction): Promise<SyncTaskRow | null> => {
      const current = await this.getById(id, tx);
      if (current === null || current.deletedAt !== null || current.isNote === true) {
        return null;
      }
      const nextPriority = priority ?? current.priority;
      const nextUrgent = urgent ?? current.urgent;
      if (nextPriority === current.priority && nextUrgent === current.urgent) {
        return current;
      }
      const timestamp = this.nextTimestamp(current);
      const patch: relationalStore.ValuesBucket = { updated_at: timestamp };
      if (nextPriority !== current.priority) {
        patch['priority'] = nextPriority;
      }
      if (nextUrgent !== current.urgent) {
        patch['urgent'] = nextUrgent;
      }
      await tx.update(patch, this.byId(id));
      await this.queueChange(id, timestamp, tx);
      current.priority = nextPriority;
      current.urgent = nextUrgent;
      current.updatedAt = timestamp;
      changed = true;
      return current;
    });
    if (changed) {
      this.notifyLocalChange();
    }
    return row;
  }

  async setNote(id: string, isNote: boolean): Promise<boolean> {
    return this.update(id, { isNote: isNote });
  }

  update(id: string, patch: TaskUpdatePatch, expectedCursor?: SyncTaskRow): Promise<boolean> {
    return this.updateLocal(id, (row: SyncTaskRow): relationalStore.ValuesBucket | null => {
      if (row.deletedAt !== null || (expectedCursor !== undefined &&
        (row.status !== TaskStatus.PENDING || row.dueAt !== expectedCursor.dueAt ||
          row.reminderOffsets !== expectedCursor.reminderOffsets || row.reminderTime !== expectedCursor.reminderTime ||
          patch.reminderTime === row.reminderTime))) {
        return null;
      }
      const values: relationalStore.ValuesBucket = {};
      if (patch.description !== undefined) {
        values['description'] = patch.description;
      }
      if (patch.type !== undefined) {
        values['type'] = patch.type;
      }
      if (patch.status !== undefined && patch.status !== row.status &&
        isKnownTaskStatus(row.status) && isKnownTaskStatus(patch.status)) {
        values['status'] = patch.status;
        values['completed_at'] = patch.status === TaskStatus.COMPLETED ? nowString() : null;
      }
      if (patch.reminderTime !== undefined) {
        values['reminder_time'] = patch.reminderTime;
      }
      if (patch.stickyContent !== undefined) {
        values['sticky_content'] = patch.stickyContent;
      }
      if (patch.tags !== undefined) {
        values['tags'] = tagsToDb(patch.tags.split(','));
      }
      if (patch.priority !== undefined) {
        values['priority'] = normalizePriority(patch.priority);
      }
      const dueChanged = patch.dueAt !== undefined && patch.dueAt !== row.dueAt;
      if (patch.dueAt !== undefined && dueChanged) {
        values['due_at'] = patch.dueAt;
      }
      if (patch.stickyColor !== undefined) {
        values['sticky_color'] = normalizeStickyColor(patch.stickyColor);
      }
      if (patch.sortOrder !== undefined) {
        values['sort_order'] = patch.sortOrder;
      }
      if (patch.project !== undefined) {
        values['project'] = normalizeProject(patch.project);
      }
      if (patch.urgent !== undefined) {
        values['urgent'] = patch.urgent;
      }
      if (patch.isNote !== undefined && (row.isNote === true) !== patch.isNote) {
        values['is_note'] = patch.isNote ? 1 : null;
      }
      if (patch.dueAt === null) {
        if (row.reminderOffsets !== null && row.reminderOffsets !== undefined) {
          values['reminder_offsets'] = null;
        }
      } else if (patch.reminderOffsets !== undefined) {
        values['reminder_offsets'] = this.checkedOptions(patch.reminderOffsets);
      }
      if (patch.dueAt !== null && (patch.reminderOffsets !== undefined || dueChanged)) {
        const dueAt = patch.dueAt === undefined ? row.dueAt : patch.dueAt;
        const rawOffsets = patch.reminderOffsets === undefined ? row.reminderOffsets : patch.reminderOffsets;
        const next = nextReminderCursor(dueAt, reminderOffsetsFromDb(rawOffsets));
        if (next !== null) {
          values['reminder_time'] = next;
        }
      }
      return Object.keys(values).length > 0 ? values : null;
    });
  }

  listReminderCandidates(): Promise<SyncTaskRow[]> {
    return this.queryRows('WHERE deleted_at IS NULL AND status = ? AND (reminder_time IS NOT NULL OR (due_at IS NOT NULL AND reminder_offsets IS NOT NULL))',
      [TaskStatus.PENDING]);
  }

  protected localColumns(row: SyncTaskRow): relationalStore.ValuesBucket {
    const values = this.columns(row);
    const next = nextReminderCursor(row.dueAt, reminderOffsetsFromDb(row.reminderOffsets));
    if (next !== null) {
      values['reminder_time'] = next;
    }
    values['tags'] = tagsToDb(row.tags.split(','));
    values['priority'] = normalizePriority(row.priority);
    values['sticky_color'] = normalizeStickyColor(row.stickyColor);
    values['project'] = normalizeProject(row.project);
    return values;
  }

  protected fallbackTime(row: SyncTaskRow): string {
    return row.createdAt;
  }

  protected contentEqual(a: SyncTaskRow, b: SyncTaskRow): boolean {
    return taskContentEqual(a, b);
  }

  protected inheritAbsent(existing: SyncTaskRow, incoming: SyncTaskRow): SyncTaskRow {
    return inheritAbsentTask(existing, incoming);
  }

  protected readRow(rows: relationalStore.ResultSet): SyncTaskRow {
    return {
      id: this.text(rows, 'id'),
      reminderOffsets: this.nullableText(rows, 'reminder_offsets'),
      isNote: (this.nullableNumber(rows, 'is_note') ?? 0) !== 0 ? true : null,
      description: this.text(rows, 'description'),
      type: this.text(rows, 'type'),
      status: this.text(rows, 'status'),
      createdAt: this.text(rows, 'created_at'),
      completedAt: this.nullableText(rows, 'completed_at'),
      reminderTime: this.nullableText(rows, 'reminder_time'),
      updatedAt: this.nullableText(rows, 'updated_at'),
      deletedAt: this.nullableText(rows, 'deleted_at'),
      stickyContent: this.text(rows, 'sticky_content'),
      stickyPosX: this.number(rows, 'sticky_pos_x'),
      stickyPosY: this.number(rows, 'sticky_pos_y'),
      stickyIsOpen: this.number(rows, 'sticky_is_open') !== 0,
      stickyWidth: this.number(rows, 'sticky_width'),
      stickyHeight: this.number(rows, 'sticky_height'),
      tags: this.text(rows, 'tags'),
      priority: this.number(rows, 'priority'),
      dueAt: this.nullableText(rows, 'due_at'),
      stickyColor: this.text(rows, 'sticky_color'),
      sortOrder: this.nullableNumber(rows, 'sort_order'),
      project: this.text(rows, 'project'),
      urgent: this.number(rows, 'urgent') !== 0
    };
  }

  protected columns(row: SyncTaskRow): relationalStore.ValuesBucket {
    if (!this.validField(row.description, 'string') ||
      !this.validField(row.type, 'string') ||
      !this.validField(row.status, 'string') ||
      !this.validField(row.createdAt, 'string') ||
      !this.validField(row.completedAt, 'string', true) ||
      !this.validField(row.reminderTime, 'string', true) ||
      !this.validField(row.updatedAt, 'string', true) ||
      !this.validField(row.deletedAt, 'string', true) ||
      !this.validField(row.stickyContent, 'string') ||
      !this.validField(row.stickyPosX, 'number') ||
      !this.validField(row.stickyPosY, 'number') ||
      !this.validField(row.stickyIsOpen, 'boolean') ||
      !this.validField(row.stickyWidth, 'number') ||
      !this.validField(row.stickyHeight, 'number') ||
      !this.validField(row.tags, 'string') ||
      !this.validField(row.priority, 'number') ||
      !this.validField(row.dueAt, 'string', true) ||
      !this.validField(row.stickyColor, 'string') ||
      !this.validField(row.sortOrder, 'number', true) ||
      !this.validField(row.project, 'string') ||
      !this.validField(row.urgent, 'boolean')) {
      throw new Error('同步行字段不符合 tasks 协议');
    }
    const values: relationalStore.ValuesBucket = {
      description: row.description,
      type: row.type,
      status: row.status,
      created_at: row.createdAt,
      completed_at: row.completedAt,
      reminder_time: row.reminderTime,
      updated_at: row.updatedAt,
      deleted_at: row.deletedAt,
      sticky_content: row.stickyContent,
      sticky_pos_x: row.stickyPosX,
      sticky_pos_y: row.stickyPosY,
      sticky_is_open: row.stickyIsOpen,
      sticky_width: row.stickyWidth,
      sticky_height: row.stickyHeight,
      tags: row.tags,
      priority: row.priority,
      due_at: row.dueAt,
      sticky_color: row.stickyColor,
      sort_order: row.sortOrder,
      project: row.project,
      urgent: row.urgent
    };
    if (row.reminderOffsets !== undefined) {
      values['reminder_offsets'] = this.checkedOptions(row.reminderOffsets);
    }
    if (row.isNote !== undefined) {
      if (!this.validField(row.isNote, 'boolean', true)) {
        throw new Error('isNote 字段格式无效');
      }
      values['is_note'] = row.isNote === true ? 1 : null;
    }
    return values;
  }

  private checkedOptions(value: string | null): string | null {
    if (!isJsonField(value, MAX_REMINDER_OFFSETS_BYTES, true)) {
      throw new Error('reminderOffsets 字段格式或长度无效');
    }
    return value;
  }
}
