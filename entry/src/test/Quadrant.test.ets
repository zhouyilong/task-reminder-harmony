import { describe, expect, it } from '@ohos/hypium';
import {
  filterTasksForQuadrant, groupTasksByQuadrant, QUADRANTS, quadrantChange, quadrantDefaults, quadrantOf
} from '../main/ets/common/quadrant';
import { TaskStatus } from '../main/ets/models/kinds';
import { createDefaultTaskRow, SyncTaskRow } from '../main/ets/models/syncModels';

function quadrantTask(id: string, priority: number, urgent: boolean, createdAt: string = '2026-12-01T09:00:00'):
  SyncTaskRow {
  const row = createDefaultTaskRow(id, createdAt);
  row.priority = priority;
  row.urgent = urgent;
  return row;
}

export default function quadrantTest(): void {
  describe('Quadrant', (): void => {
    it('mapsAndSeedsAllFourQuadrants', 0, (): void => {
      expect(quadrantOf(quadrantTask('a', 2, true))).assertEqual('do');
      expect(quadrantOf(quadrantTask('b', 3, false))).assertEqual('plan');
      expect(quadrantOf(quadrantTask('c', 1, true))).assertEqual('delegate');
      expect(quadrantOf(quadrantTask('d', 0, false))).assertEqual('later');
      for (const def of QUADRANTS) {
        const defaults = quadrantDefaults(def.key);
        expect(defaults.priority).assertEqual(def.important ? 3 : 0);
        expect(defaults.urgent).assertEqual(def.urgent);
        expect(quadrantOf(quadrantTask('new', defaults.priority, defaults.urgent))).assertEqual(def.key);
      }
    });

    it('onlyChangesPriorityAcrossTheImportanceBoundary', 0, (): void => {
      const low = quadrantTask('low', 0, false);
      const medium = quadrantTask('medium', 2, false);
      expect(quadrantChange(low, 'later')).assertNull();
      expect(quadrantChange(low, 'delegate')?.priority).assertEqual(0);
      expect(quadrantChange(low, 'do')?.priority).assertEqual(3);
      expect(quadrantChange(medium, 'do')?.priority).assertEqual(2);
      expect(quadrantChange(medium, 'do')?.urgent).assertTrue();
      expect(quadrantChange(medium, 'later')?.priority).assertEqual(1);
      expect(quadrantChange(medium, 'later')?.urgent).assertFalse();
    });

    it('sortsOpenTasksByAnchorThenPriorityAndCreation', 0, (): void => {
      const completed = quadrantTask('done', 3, false);
      completed.status = TaskStatus.COMPLETED;
      const deleted = quadrantTask('deleted', 3, false);
      deleted.deletedAt = '2026-12-01T10:00:00';
      const soon = quadrantTask('soon', 2, false);
      soon.reminderTime = '2026-12-01T10:00:00';
      const due = quadrantTask('due', 3, false);
      due.reminderTime = '2026-12-01T09:00:00';
      due.dueAt = '2026-12-01T11:00:00';
      const high = quadrantTask('high', 3, false, '2026-12-02T09:00:00');
      const early = quadrantTask('early', 2, false);
      const late = quadrantTask('late', 2, false, '2026-12-02T09:00:00');
      const groups = groupTasksByQuadrant([late, high, due, deleted, soon, completed, early]);
      expect(groups.size).assertEqual(4);
      expect(groups.get('plan')?.map<string>((task: SyncTaskRow): string => task.id).join(','))
        .assertEqual('soon,due,high,early,late');
    });

    it('combinesNormalizedFiltersWithKeywordTerms', 0, (): void => {
      const row = quadrantTask('found', 2, false);
      row.description = '测试计划';
      row.stickyContent = '补齐回顾';
      row.tags = 'TEAM,其他';
      row.project = 'Roadmap';
      expect(filterTasksForQuadrant([row], '#te @road 回顾 测试', '＃team', '＠ROADMAP').length).assertEqual(1);
      expect(filterTasksForQuadrant([row], '#road', '', '').length).assertEqual(0);
      expect(filterTasksForQuadrant([row], '回顾', 'te', '').length).assertEqual(0);
      expect(filterTasksForQuadrant([row], '', '', 'road').length).assertEqual(0);
    });

    it('excludesOpenNotesFromFiltersAndGroups', 0, (): void => {
      const todo = quadrantTask('todo', 3, true);
      const note = quadrantTask('note', 3, true);
      note.isNote = true;
      expect(filterTasksForQuadrant([note, todo], '', '', '').length).assertEqual(1);
      const results = groupTasksByQuadrant([note, todo]).get('do') ?? [];
      expect(results.length).assertEqual(1);
      expect(results[0].id).assertEqual(todo.id);
    });
  });
}
