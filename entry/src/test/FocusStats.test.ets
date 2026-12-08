import { describe, expect, it } from '@ohos/hypium';
import {
  focusSecondsByTask, formatFocusDuration, rankFocusByTask, sessionsBetween, summarizeFocus
} from '../main/ets/common/focusStats';
import { TimeSessionKind } from '../main/ets/models/kinds';
import { createDefaultTimeSessionRow, SyncTimeSessionRow } from '../main/ets/models/syncModels';

function focusRow(id: string, taskId: string | null, start: string, seconds: number): SyncTimeSessionRow {
  const row = createDefaultTimeSessionRow(id, start);
  row.taskId = taskId;
  row.durationSeconds = seconds;
  row.description = '记录 ' + id;
  return row;
}

export default function focusStatsTest(): void {
  describe('FocusStats', (): void => {
    it('formatsWholeMinutesAndHours', 0, (): void => {
      expect(formatFocusDuration(0)).assertEqual('不到 1 分钟');
      expect(formatFocusDuration(59)).assertEqual('不到 1 分钟');
      expect(formatFocusDuration(60)).assertEqual('1 分钟');
      expect(formatFocusDuration(1500)).assertEqual('25 分钟');
      expect(formatFocusDuration(3600)).assertEqual('1 小时');
      expect(formatFocusDuration(4800)).assertEqual('1 小时 20 分');
      expect(formatFocusDuration(7200)).assertEqual('2 小时');
    });

    it('excludesDeletedSessionsAndAggregatesByLinkedTask', 0, (): void => {
      const rows = [
        focusRow('a', 'task', '2026-12-07T09:00', 60),
        focusRow('b', 'task', '2026-12-07T10:00', -5),
        focusRow('c', null, '2026-12-07T11:00', 120),
        focusRow('d', 'deleted', '2026-12-07T12:00', 240)
      ];
      rows[3].deletedAt = '2026-12-07T13:00:00';
      expect(focusSecondsByTask(rows).size).assertEqual(1);
      expect(focusSecondsByTask(rows).get('task')).assertEqual(60);
      expect(sessionsBetween(rows, '2026-12-07T09:00:00', '2026-12-07T11:00:00').length).assertEqual(3);
      const ranks = rankFocusByTask(rows);
      expect(ranks.length).assertEqual(2);
      expect(ranks[0].description).assertEqual('未关联任务');
      expect(ranks[1].count).assertEqual(2);
    });

    it('sumsMondayToSundayAndCountsOnlyCompletePomodoros', 0, (): void => {
      const rows = [
        focusRow('past', 'task', '2026-12-06T23:59:59', 3000),
        focusRow('monday', 'task', '2026-12-07T00:00:00', 300),
        focusRow('finished', 'task', '2026-12-08T10:00:00', 1500),
        focusRow('stopped', 'task', '2026-12-08T11:00:00', 60),
        focusRow('sunday', null, '2026-12-13T23:59:59.123', 120),
        focusRow('next', 'task', '2026-12-14T00:00:00', 3000)
      ];
      rows[2].kind = TimeSessionKind.POMODORO;
      rows[3].kind = TimeSessionKind.POMODORO;
      rows[3].completed = false;
      const titles = new Map<string, string>();
      titles.set('task', '当前标题');
      const summary = summarizeFocus(rows, titles, new Date(2026, 11, 8));
      expect(summary.todaySeconds).assertEqual(1560);
      expect(summary.todayPomodoros).assertEqual(1);
      expect(summary.weekSeconds).assertEqual(1980);
      expect(summary.weekDays.length).assertEqual(7);
      expect(summary.weekDays[0].date).assertEqual('2026-12-07');
      expect(summary.weekDays[0].seconds).assertEqual(300);
      expect(summary.weekDays[5].seconds).assertEqual(0);
      expect(summary.weekDays[6].seconds).assertEqual(120);
      expect(summary.weekRanks[0].description).assertEqual('当前标题');
      expect(summary.weekRanks[0].count).assertEqual(3);
    });
  });
}
