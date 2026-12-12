import { relationalStore } from '@kit.ArkData';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { describe, expect, it } from '@ohos/hypium';
import { generateUuidV4, parseBusinessDateTime } from '../../../main/ets/common/time';
import { recurringTodoDueString, recurringTodoId } from '../../../main/ets/common/recurringTodo';
import { RecurringDao } from '../../../main/ets/data/rdb/RecurringDao';
import { projectedRecurringPlans, currentRecurringOccurrence } from '../../../main/ets/services/reminder/ReminderPlanUtils';
import { RdbManager } from '../../../main/ets/data/rdb/RdbManager';
import { TaskDao } from '../../../main/ets/data/rdb/TaskDao';
import { RepeatMode, TaskStatus } from '../../../main/ets/models/kinds';
import { createDefaultRecurringRow, createDefaultTaskRow } from '../../../main/ets/models/syncModels';

async function withTestDatabase(run: (db: RdbManager) => Promise<void>): Promise<void> {
  const context = abilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
  const account = 'reminder-test-' + generateUuidV4();
  const db = new RdbManager(context, account);
  await db.open();
  try {
    await run(db);
  } finally {
    await db.close();
    await relationalStore.deleteRdbStore(context, 'account_' + account + '.db');
  }
}

export default function reminderDataTest(): void {
  describe('ReminderDataDevice', (): void => {
    it('preservesCompletionUntilAnActualTransition', 0, async (): Promise<void> => {
      await withTestDatabase(async (db: RdbManager): Promise<void> => {
        const dao = new TaskDao(db);
        const row = createDefaultTaskRow('completed', '2025-03-01T09:00:00');
        row.status = TaskStatus.COMPLETED;
        row.completedAt = '2025-03-02T10:00:00';
        await dao.insert(row);
        await dao.update(row.id, { description: '仅改标题' });
        await dao.update(row.id, { priority: 2, status: TaskStatus.COMPLETED });
        expect((await dao.getById(row.id))?.completedAt).assertEqual(row.completedAt);
        await dao.update(row.id, { status: TaskStatus.PENDING });
        expect((await dao.getById(row.id))?.completedAt).assertNull();
        await dao.update(row.id, { status: TaskStatus.COMPLETED });
        const completed = await dao.getById(row.id);
        expect(completed?.status).assertEqual(TaskStatus.COMPLETED);
        expect(parseBusinessDateTime(completed?.completedAt) !== null).assertTrue();
        expect(completed?.completedAt !== row.completedAt).assertTrue();

        const legacy = createDefaultTaskRow('legacy');
        legacy.status = TaskStatus.COMPLETED;
        await dao.insert(legacy);
        await dao.update(legacy.id, { description: '保留历史空值', status: TaskStatus.COMPLETED });
        expect((await dao.getById(legacy.id))?.completedAt).assertNull();
        const future = createDefaultTaskRow('future');
        future.status = 'FUTURE';
        await dao.insert(future);
        await dao.update(future.id, { status: TaskStatus.PENDING, description: '保留新状态' });
        expect((await dao.getById(future.id))?.status).assertEqual('FUTURE');
      });
    });

    it('resumesFromStorageWithoutDuplicatingDailyTodos', 0, async (): Promise<void> => {
      await withTestDatabase(async (db: RdbManager): Promise<void> => {
        const dao = new RecurringDao(db);
        const tasks = new TaskDao(db);
        const row = createDefaultRecurringRow('daily', '2026-12-01T09:00:00');
        row.description = '测试循环';
        row.repeatMode = RepeatMode.DAILY;
        row.scheduleTime = '09:00';
        row.remainingCount = 3;
        row.repeatOptions = '{"todoOnTrigger":true}';
        await dao.insert(row);
        await db.close();
        await db.open();
        const candidate = (await dao.listReminderCandidates())[0];
        const plans = projectedRecurringPlans(candidate, new Date(2026, 11, 1, 10));
        expect(plans.length).assertEqual(2);
        expect(plans[0].triggerAt).assertEqual('2026-12-02T09:00:00');
        const id = recurringTodoId(row.id, plans[0].triggerAt.slice(0, 10));
        const due = recurringTodoDueString(plans[0].date);
        expect((await tasks.createRecurringTodo(id, row.description, '', due))?.id).assertEqual(id);
        expect(await tasks.createRecurringTodo(id, row.description, '', due)).assertNull();
        await tasks.softDelete(id);
        expect(await tasks.createRecurringTodo(id, row.description, '', due)).assertNull();
        expect((await dao.getById(row.id))?.remainingCount).assertEqual(3);
        await dao.update(row.id, { isPaused: true });
        expect((await dao.listReminderCandidates()).length).assertEqual(0);
        const paused = await dao.getById(row.id);
        expect(paused !== null && currentRecurringOccurrence(paused, plans[0]) === null).assertTrue();
      });
    });
  });
}
