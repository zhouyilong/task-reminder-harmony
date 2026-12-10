import { relationalStore } from '@kit.ArkData';
import { MAX_REPEAT_OPTIONS_BYTES } from '../../common/constants';
import { isJsonField } from '../../common/jsonFields';
import { tagsToDb } from '../../common/normalize';
import { earliestWeekdayFromMask, WEEKDAY_MASK_ALL, weekdaysToMask } from '../../common/recurrence';
import {
  isKnownRepeatMode, parseRepeatMode, RepeatMode, RepeatModeValue, TaskStatus, TaskStatusValue, TaskTypeValue
} from '../../models/kinds';
import { SyncRecurringTaskRow } from '../../models/syncModels';
import { inheritAbsentRecurring, recurringContentEqual } from '../../services/sync/lww';
import { RdbManager } from './RdbManager';
import { SyncMetaDao, SyncTable } from './SyncMetaDao';
import { SyncRowDao } from './SyncRowDao';

export interface RecurringUpdatePatch {
  repeatOptions?: string | null;
  description?: string;
  type?: TaskTypeValue;
  status?: TaskStatusValue;
  completedAt?: string | null;
  intervalMinutes?: number;
  lastTriggered?: string | null;
  nextTrigger?: string;
  isPaused?: boolean;
  startTime?: string | null;
  endTime?: string | null;
  repeatMode?: RepeatModeValue;
  scheduleTime?: string | null;
  scheduleWeekday?: number | null;
  scheduleDay?: number | null;
  cronExpression?: string | null;
  scheduleWeekdays?: number | null;
  tags?: string;
  endsOn?: string | null;
  remainingCount?: number | null;
  tempTrigger?: string | null;
  tempReplaces?: string | null;
}

export class RecurringDao extends SyncRowDao<SyncRecurringTaskRow> {
  constructor(db: RdbManager, meta: SyncMetaDao = new SyncMetaDao(db), onLocalChange: () => void = () => {}) {
    super(db, SyncTable.RECURRING, meta, onLocalChange);
  }

  update(id: string, patch: RecurringUpdatePatch): Promise<boolean> {
    return this.updateLocal(id, (row: SyncRecurringTaskRow): relationalStore.ValuesBucket | null => {
      if (row.deletedAt !== null || !isKnownRepeatMode(parseRepeatMode(row.repeatMode))) {
        return null;
      }
      const values: relationalStore.ValuesBucket = {};
      if (patch.description !== undefined) {
        values['description'] = patch.description;
      }
      if (patch.type !== undefined) {
        values['type'] = patch.type;
      }
      if (patch.status !== undefined) {
        values['status'] = patch.status;
      }
      if (patch.completedAt !== undefined) {
        values['completed_at'] = patch.completedAt;
      }
      if (patch.intervalMinutes !== undefined) {
        values['interval_minutes'] = patch.intervalMinutes;
      }
      if (patch.lastTriggered !== undefined) {
        values['last_triggered'] = patch.lastTriggered;
      }
      if (patch.nextTrigger !== undefined) {
        values['next_trigger'] = patch.nextTrigger;
      }
      if (patch.isPaused !== undefined) {
        values['is_paused'] = patch.isPaused;
      }
      if (patch.startTime !== undefined) {
        values['start_time'] = patch.startTime;
      }
      if (patch.endTime !== undefined) {
        values['end_time'] = patch.endTime;
      }
      if (patch.repeatMode !== undefined) {
        values['repeat_mode'] = patch.repeatMode;
      }
      if (patch.scheduleTime !== undefined) {
        values['schedule_time'] = patch.scheduleTime;
      }
      if (patch.scheduleWeekday !== undefined) {
        values['schedule_weekday'] = patch.scheduleWeekday;
      }
      if (patch.scheduleDay !== undefined) {
        values['schedule_day'] = patch.scheduleDay;
      }
      if (patch.cronExpression !== undefined) {
        values['cron_expression'] = patch.cronExpression;
      }
      if (patch.scheduleWeekdays !== undefined) {
        values['schedule_weekdays'] = patch.scheduleWeekdays === null ? null : patch.scheduleWeekdays & WEEKDAY_MASK_ALL;
      }
      const mode = parseRepeatMode(patch.repeatMode ?? row.repeatMode);
      if ((mode === RepeatMode.WEEKLY || mode === RepeatMode.EVERY_N_WEEKS) &&
        (patch.repeatMode !== undefined || patch.scheduleWeekdays !== undefined || patch.scheduleWeekday !== undefined)) {
        const mask = patch.scheduleWeekdays === undefined ? row.scheduleWeekdays : patch.scheduleWeekdays;
        const day = patch.scheduleWeekday === undefined ? row.scheduleWeekday : patch.scheduleWeekday;
        this.writeWeekdays(values, mask, day);
      }
      if (patch.tags !== undefined) {
        values['tags'] = tagsToDb(patch.tags.split(','));
      }
      if (patch.endsOn !== undefined) {
        values['ends_on'] = patch.endsOn;
      }
      if (patch.remainingCount !== undefined) {
        values['remaining_count'] = patch.remainingCount;
      }
      if (patch.tempTrigger !== undefined) {
        values['temp_trigger'] = patch.tempTrigger;
      }
      if (patch.tempReplaces !== undefined) {
        values['temp_replaces'] = patch.tempReplaces;
      }
      if (patch.repeatOptions !== undefined) {
        values['repeat_options'] = this.checkedOptions(patch.repeatOptions);
      }
      return Object.keys(values).length > 0 ? values : null;
    });
  }

  listReminderCandidates(): Promise<SyncRecurringTaskRow[]> {
    return this.queryRows('WHERE deleted_at IS NULL AND status = ? AND is_paused = 0', [TaskStatus.PENDING]);
  }

  protected localColumns(row: SyncRecurringTaskRow): relationalStore.ValuesBucket {
    const values = this.columns(row);
    values['tags'] = tagsToDb(row.tags.split(','));
    const mode = parseRepeatMode(row.repeatMode);
    if (mode === RepeatMode.WEEKLY || mode === RepeatMode.EVERY_N_WEEKS) {
      this.writeWeekdays(values, row.scheduleWeekdays, row.scheduleWeekday);
    }
    return values;
  }

  private writeWeekdays(values: relationalStore.ValuesBucket, days: number | null, day: number | null): void {
    const fallback = day === null ? 0 : weekdaysToMask([day]);
    const mask = days === null ? fallback : days & WEEKDAY_MASK_ALL;
    values['schedule_weekdays'] = days === null && mask === 0 ? null : mask;
    values['schedule_weekday'] = earliestWeekdayFromMask(mask);
  }

  protected fallbackTime(row: SyncRecurringTaskRow): string {
    return row.createdAt;
  }

  protected contentEqual(a: SyncRecurringTaskRow, b: SyncRecurringTaskRow): boolean {
    return recurringContentEqual(a, b);
  }

  protected inheritAbsent(existing: SyncRecurringTaskRow, incoming: SyncRecurringTaskRow): SyncRecurringTaskRow {
    return inheritAbsentRecurring(existing, incoming);
  }

  protected readRow(rows: relationalStore.ResultSet): SyncRecurringTaskRow {
    return {
      id: this.text(rows, 'id'),
      repeatOptions: this.nullableText(rows, 'repeat_options'),
      description: this.text(rows, 'description'),
      type: this.text(rows, 'type'),
      status: this.text(rows, 'status'),
      createdAt: this.text(rows, 'created_at'),
      completedAt: this.nullableText(rows, 'completed_at'),
      intervalMinutes: this.number(rows, 'interval_minutes'),
      lastTriggered: this.nullableText(rows, 'last_triggered'),
      nextTrigger: this.text(rows, 'next_trigger'),
      isPaused: this.number(rows, 'is_paused') !== 0,
      startTime: this.nullableText(rows, 'start_time'),
      endTime: this.nullableText(rows, 'end_time'),
      updatedAt: this.nullableText(rows, 'updated_at'),
      deletedAt: this.nullableText(rows, 'deleted_at'),
      repeatMode: this.text(rows, 'repeat_mode'),
      scheduleTime: this.nullableText(rows, 'schedule_time'),
      scheduleWeekday: this.nullableNumber(rows, 'schedule_weekday'),
      scheduleDay: this.nullableNumber(rows, 'schedule_day'),
      cronExpression: this.nullableText(rows, 'cron_expression'),
      scheduleWeekdays: this.nullableNumber(rows, 'schedule_weekdays'),
      tags: this.text(rows, 'tags'),
      endsOn: this.nullableText(rows, 'ends_on'),
      remainingCount: this.nullableNumber(rows, 'remaining_count'),
      tempTrigger: this.nullableText(rows, 'temp_trigger'),
      tempReplaces: this.nullableText(rows, 'temp_replaces')
    };
  }

  protected columns(row: SyncRecurringTaskRow): relationalStore.ValuesBucket {
    if (!this.validField(row.description, 'string') ||
      !this.validField(row.type, 'string') ||
      !this.validField(row.status, 'string') ||
      !this.validField(row.createdAt, 'string') ||
      !this.validField(row.completedAt, 'string', true) ||
      !this.validField(row.intervalMinutes, 'number') ||
      !this.validField(row.lastTriggered, 'string', true) ||
      !this.validField(row.nextTrigger, 'string') ||
      !this.validField(row.isPaused, 'boolean') ||
      !this.validField(row.startTime, 'string', true) ||
      !this.validField(row.endTime, 'string', true) ||
      !this.validField(row.updatedAt, 'string', true) ||
      !this.validField(row.deletedAt, 'string', true) ||
      !this.validField(row.repeatMode, 'string') ||
      !this.validField(row.scheduleTime, 'string', true) ||
      !this.validField(row.scheduleWeekday, 'number', true) ||
      !this.validField(row.scheduleDay, 'number', true) ||
      !this.validField(row.cronExpression, 'string', true) ||
      !this.validField(row.scheduleWeekdays, 'number', true) ||
      !this.validField(row.tags, 'string') ||
      !this.validField(row.endsOn, 'string', true) ||
      !this.validField(row.remainingCount, 'number', true) ||
      !this.validField(row.tempTrigger, 'string', true) ||
      !this.validField(row.tempReplaces, 'string', true)) {
      throw new Error('同步行字段不符合 recurring 协议');
    }
    const values: relationalStore.ValuesBucket = {
      description: row.description,
      type: row.type,
      status: row.status,
      created_at: row.createdAt,
      completed_at: row.completedAt,
      interval_minutes: row.intervalMinutes,
      last_triggered: row.lastTriggered,
      next_trigger: row.nextTrigger,
      is_paused: row.isPaused,
      start_time: row.startTime,
      end_time: row.endTime,
      updated_at: row.updatedAt,
      deleted_at: row.deletedAt,
      repeat_mode: row.repeatMode,
      schedule_time: row.scheduleTime,
      schedule_weekday: row.scheduleWeekday,
      schedule_day: row.scheduleDay,
      cron_expression: row.cronExpression,
      schedule_weekdays: row.scheduleWeekdays,
      tags: row.tags,
      ends_on: row.endsOn,
      remaining_count: row.remainingCount,
      temp_trigger: row.tempTrigger,
      temp_replaces: row.tempReplaces
    };
    if (row.repeatOptions !== undefined) {
      values['repeat_options'] = this.checkedOptions(row.repeatOptions);
    }
    return values;
  }

  private checkedOptions(value: string | null): string | null {
    if (!isJsonField(value, MAX_REPEAT_OPTIONS_BYTES, false)) {
      throw new Error('repeatOptions 字段格式或长度无效');
    }
    return value;
  }
}
