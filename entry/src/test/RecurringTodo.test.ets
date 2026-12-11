import { describe, expect, it } from '@ohos/hypium';
import { recurringTodoDue, recurringTodoDueString, recurringTodoId } from '../main/ets/common/recurringTodo';

export default function recurringTodoTest(): void {
  describe('RecurringTodo', (): void => {
    it('matchesRustVectorsIncludingMultiblockUtf8', 0, (): void => {
      expect(recurringTodoId('rt-1', '2026-12-11')).assertEqual('6929f178-275b-8bf8-a117-d893a49a6cb9');
      expect(recurringTodoId('提醒🔔-' + 'a'.repeat(80), '2026-12-11'))
        .assertEqual('dd594925-8ae7-8141-b71b-219a8f8aeb7a');
    });

    it('isAnRfc9562Version8UuidAndStablePerDay', 0, (): void => {
      const id = recurringTodoId('rt-1', '2026-12-11');
      expect(/^[0-9a-f]{8}-[0-9a-f]{4}-8[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(id)).assertTrue();
      expect(recurringTodoId('rt-1', '2026-12-11')).assertEqual(id);
      expect(recurringTodoId('rt-1', '2026-12-12') === id).assertFalse();
      expect(recurringTodoId('rt-2', '2026-12-11') === id).assertFalse();
    });

    it('usesLocal1730WithExactCutoffAndYearBoundary', 0, (): void => {
      const before = new Date(2026, 11, 11, 17, 29, 59, 999);
      expect(recurringTodoDueString(before)).assertEqual('2026-12-11T17:30:00');
      expect(recurringTodoDue(before).getMilliseconds()).assertEqual(0);
      expect(before.getMinutes()).assertEqual(29);
      expect(recurringTodoDueString(new Date(2026, 11, 11, 17, 30))).assertEqual('2026-12-12T17:30:00');
      expect(recurringTodoDueString(new Date(2026, 11, 31, 23, 59))).assertEqual('2027-01-01T17:30:00');
    });
  });
}
