import { describe, expect, it } from '@ohos/hypium';
import {
  applyFamilyMutationToBoard,
  buildDoneMap,
  computeDueFamilyAlerts,
  currentFamilyTodo,
  expandFamilyEntryOccurrences,
  familyRecordId,
  familyReminderLabel,
  familyReminderTargetUserIds,
  familyRuleText,
  mergeFamilyBoardChanges,
  normalizeFamilyReminders
} from '../main/ets/common/familyRules';
import { parseFamilyQuickInput } from '../main/ets/common/familyQuick';
import {
  FamilyBoardData,
  FamilyCompletion,
  FamilyEntry,
  FamilyPerson
} from '../main/ets/models/familyModels';

function makePerson(id: string, name: string, userId: string | null = null, color: string = 'blue'): FamilyPerson {
  return {
    id: id,
    userId: userId,
    name: name,
    color: color,
    leftAt: null,
    seq: 1,
    deletedAt: null
  };
}

function makeEntry(id: string, kind: 'event' | 'todo', title: string): FamilyEntry {
  return {
    id: id,
    kind: kind,
    title: title,
    location: '',
    note: '',
    noteRev: 0,
    startDate: '2026-12-25',
    startTime: '15:00',
    endDate: null,
    endTime: null,
    rule: null,
    skippedDates: [],
    people: [],
    peopleChangedAt: null,
    peopleChangedBy: null,
    reminders: [30],
    scheduleChangedAt: '2026-12-20T00:00:00Z',
    seq: 1,
    createdBy: 'p1',
    updatedBy: 'p1',
    createdAt: '2026-12-20T00:00:00Z',
    updatedAt: '2026-12-20T00:00:00Z',
    deletedAt: null
  };
}

export default function familyRulesTest(): void {
  describe('FamilyRules', (): void => {
    it('expandsMonthlyEndOfMonthAndSkipsDates', 0, (): void => {
      const entry = makeEntry('e1', 'event', '月底对账');
      entry.startDate = '2026-01-31';
      entry.rule = { freq: 'monthly', interval: 1, weekdays: [], until: '2026-04-30' };
      entry.skippedDates = ['2026-03-31'];
      const occs = expandFamilyEntryOccurrences(entry, '2026-01-01', '2026-05-31');
      expect(occs.map<string>((o): string => o.key).join(',')).assertEqual('2026-01-31,2026-02-28,2026-04-30');
    });

    it('expandsWeeklyWithIntervalAndWeekdays', 0, (): void => {
      const entry = makeEntry('e2', 'event', '隔周打球');
      entry.startDate = '2026-12-21'; // 周一
      entry.rule = { freq: 'weekly', interval: 2, weekdays: [1, 3], until: '2027-01-10' };
      const occs = expandFamilyEntryOccurrences(entry, '2026-12-21', '2027-01-10');
      expect(occs.map<string>((o): string => o.key).join(',')).assertEqual('2026-12-21,2026-12-23,2027-01-04,2027-01-06');
    });

    it('resolvesCurrentTodoForRepeatingEntries', 0, (): void => {
      const entry = makeEntry('t1', 'todo', '倒垃圾');
      entry.startDate = '2026-12-20';
      entry.rule = { freq: 'daily', interval: 1, weekdays: [], until: null };
      const comps: FamilyCompletion[] = [
        { entryId: 't1', occurrence: '2026-12-24', doneBy: 'p1', doneAt: '2026-12-24T08:00:00Z', seq: 2 }
      ];
      // 今天已完成，当前一次跳到明天
      const next = currentFamilyTodo(entry, buildDoneMap(comps), '2026-12-24');
      expect(next?.key).assertEqual('2026-12-25');
      // 未完成时返回最近到期的今天，更早未完成的算错过
      const todayPending = currentFamilyTodo(entry, buildDoneMap([]), '2026-12-24');
      expect(todayPending?.key).assertEqual('2026-12-24');
    });

    it('resolvesReminderTargetsWithGuestFallbackToAll', 0, (): void => {
      const mom = makePerson('p1', '妈妈', 'u1', 'rose');
      const dad = makePerson('p2', '爸爸', 'u2', 'blue');
      const kid = makePerson('p3', '小明', null, 'green');
      const people = [mom, dad, kid];

      const onlyKid = makeEntry('e1', 'event', '接小明');
      onlyKid.people = ['p3'];
      expect(familyReminderTargetUserIds(onlyKid, people).join(',')).assertEqual('u1,u2');

      const dadAndKid = makeEntry('e2', 'event', '带小明看牙');
      dadAndKid.people = ['p2', 'p3'];
      expect(familyReminderTargetUserIds(dadAndKid, people).join(',')).assertEqual('u2');
    });

    it('generatesDeterministicV8UuidRecordIdAndFiltersDueAlerts', 0, (): void => {
      const id1 = familyRecordId('user-1', 'entry-1', '2026-12-25', '2026-12-25T14:30:00');
      const id2 = familyRecordId('user-1', 'entry-1', '2026-12-25', '2026-12-25T14:30:00');
      expect(id1).assertEqual(id2);
      expect(/^[0-9a-f]{8}-[0-9a-f]{4}-8[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(id1)).assertTrue();

      const board: FamilyBoardData = {
        spaceId: 'sp1',
        spaceName: '小家',
        me: 'p1',
        seq: 1,
        people: [makePerson('p1', '妈妈', 'user-1')],
        entries: [makeEntry('entry-1', 'todo', '交物业费')],
        completions: []
      };
      const ref = new Date(2026, 11, 25, 14, 35, 0); // 2026-12-25 14:35
      const due = computeDueFamilyAlerts(board, 'user-1', null, ref, new Set<string>());
      expect(due.length).assertEqual(1);
      expect(due[0].atText).assertEqual('2026-12-25T14:30:00');
      // 另一端已记录同 ID 后不再弹出
      const suppressed = computeDueFamilyAlerts(board, 'user-1', null, ref, new Set<string>([due[0].recordId]));
      expect(suppressed.length).assertEqual(0);
    });

    it('mergesBoardMutationsAndHandlesDeletions', 0, (): void => {
      const e1 = makeEntry('e1', 'todo', '旧标题');
      const board: FamilyBoardData = {
        spaceId: 'sp1', spaceName: '家', me: 'p1', seq: 1,
        people: [makePerson('p1', '我', 'u1')],
        entries: [e1],
        completions: []
      };
      const updated = makeEntry('e1', 'todo', '新标题');
      updated.seq = 2;
      const b2 = applyFamilyMutationToBoard(board, { seq: 2, people: [], entries: [updated], completions: [] });
      expect(b2.entries[0].title).assertEqual('新标题');
      expect(b2.seq).assertEqual(2);

      const deleted = makeEntry('e1', 'todo', '新标题');
      deleted.seq = 3;
      deleted.deletedAt = '2026-12-25T10:00:00Z';
      const b3 = mergeFamilyBoardChanges(b2, {
        spaceId: 'sp1', spaceName: '新家名', me: 'p1', seq: 3, people: [], entries: [deleted], completions: []
      });
      expect(b3.entries.length).assertEqual(0);
      expect(b3.spaceName).assertEqual('新家名');
    });

    it('parsesQuickInputWithPeopleAndRanges', 0, (): void => {
      const people = [
        makePerson('p1', '小明', null, 'green'),
        makePerson('p2', '妈妈', 'u1', 'rose')
      ];
      const ref = new Date(2026, 11, 24, 10, 0, 0); // 2026-12-24 周四
      const q1 = parseFamilyQuickInput('周六下午3点 带小明看牙', { people: people, ref: ref });
      expect(q1.startDate).assertEqual('2026-12-26');
      expect(q1.startTime).assertEqual('15:00');
      expect(q1.people.includes('p1')).assertTrue();
      expect(q1.title).assertEqual('带小明看牙');

      const q2 = parseFamilyQuickInput('明天下午2点到4点 @妈妈 开家长会', { people: people, ref: ref });
      expect(q2.kind).assertEqual('event');
      expect(q2.startDate).assertEqual('2026-12-25');
      expect(q2.startTime).assertEqual('14:00');
      expect(q2.endTime).assertEqual('16:00');
      expect(q2.people.includes('p2')).assertTrue();

      expect(familyReminderLabel(-540, true)).assertEqual('当天 09:00');
      expect(familyReminderLabel(30, false)).assertEqual('提前 30 分钟');
      expect(normalizeFamilyReminders([10, 30, 10, 60, 120]).join(',')).assertEqual('120,60,30');
      expect(familyRuleText({ freq: 'daily', interval: 1, weekdays: [], until: null }, '2026-12-25')).assertEqual('每天');
    });
  });
}
