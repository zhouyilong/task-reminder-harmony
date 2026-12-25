import { describe, expect, it } from '@ohos/hypium';
import {
  AttentionItem,
  AttentionReaderData,
  AttentionSpaceData,
  AttentionTodoState,
  attentionTodoStateKey,
  buildFamilyAttention,
  buildInventoryAttention,
  buildReadingAttention,
  computeAppBadgeCounts,
  ignoreAttentionItem,
  parseIgnoredAttention,
  pruneIgnoredAttention,
  visibleAttentionItems
} from '../main/ets/common/attentionLogic';
import { FamilyBoardData, FamilyTodoRow } from '../main/ets/models/familyModels';
import { InventoryItem, InventoryPurchase, InventorySpace } from '../main/ets/models/inventoryModels';
import { ReadingPlan, ReadingReader } from '../main/ets/models/readingModels';

function makeSpace(id: string, kind: string, name: string): InventorySpace {
  return {
    id: id, kind: kind, name: name, ownerId: 'u1', myRole: 'owner', memberCount: 1,
    itemCount: 0, seq: 1, createdAt: '2026-01-01T00:00:00Z'
  };
}

function makeItem(id: string, name: string, expireDate: string | null, ownerUserId: string | null = null): InventoryItem {
  return {
    id: id, locationId: null, categoryId: null, name: name, quantity: 1, unit: '件',
    minQuantity: null, ownerUserId: ownerUserId, status: 'stored', tags: [], purchaseDate: null, price: null,
    expireDate: expireDate, warrantyUntil: null, lentTo: null, lentDue: null, note: '',
    photos: [], seq: 1, createdBy: 'u1', updatedBy: 'u1',
    createdAt: '2026-01-01T00:00:00Z', updatedAt: '2026-01-01T00:00:00Z', deletedAt: null
  };
}

export default function attentionLogicTest(): void {
  describe('AttentionLogic', (): void => {
    it('buildsInventoryAttentionWithin7DaysAndFiltersOtherOwners', 0, (): void => {
      const today = '2026-12-24';
      const in7 = makeItem('i1', '牛奶', '2026-12-31', null);
      const day8 = makeItem('i2', '麦片', '2027-01-01', null);
      const other = makeItem('i3', '他人药品', '2026-12-25', 'u2');
      const lowStock = makeItem('i4', '纸巾', null, null);
      lowStock.minQuantity = 2;
      lowStock.quantity = 1;
      const purchase: InventoryPurchase = {
        id: 'pur1', itemId: 'i4', name: '鸡蛋', categoryId: null, quantity: 1, unit: '盒',
        estPrice: null, channel: '', link: '', locationId: null, assigneeUserId: null,
        needBy: '2026-12-24', note: '', source: 'manual', status: 'pending',
        receivedQuantity: null, paidAmount: null, purchaseDate: null, receivedAt: null,
        receivedBy: null, receivedItemId: null, seq: 1, createdBy: 'u1', updatedBy: 'u1',
        createdAt: '2026-12-20T00:00:00Z', updatedAt: '2026-12-20T00:00:00Z', deletedAt: null
      };
      const spaceData: AttentionSpaceData = {
        space: makeSpace('sp1', 'personal', '个人'),
        seq: 1,
        items: [in7, day8, other, lowStock],
        purchases: [purchase],
        locations: []
      };
      const items = buildInventoryAttention([spaceData], [], 'u1', today);
      expect(items.length).assertEqual(2);
      expect(items.some((it: AttentionItem): boolean => it.key === 'inventory:expire:i1')).assertTrue();
      expect(items.some((it: AttentionItem): boolean => it.key === 'inventory:purchase:sp1')).assertTrue();
    });

    it('buildsReadingAndFamilyAttentionAndHandlesIgnoreAndTodoStates', 0, (): void => {
      const today = '2026-12-24';
      const reader: ReadingReader = {
        id: 'r1', kind: 'managed', name: '小明', color: 'green', birthYear: 2018, selfUserId: null,
        ownerId: 'u1', myRole: 'owner', version: 1, lastReadOn: null, createdAt: '2026-01-01T00:00:00Z'
      };
      const plan: ReadingPlan = {
        id: 'pl1', title: '寒假阅读', period: 'month', startDate: '2026-12-20', endDate: '2026-12-31',
        dailyMinutes: 30, weeklyDays: null, books: [], note: '', createdBy: 'u1', createdByName: '我',
        createdAt: '2026-12-20T00:00:00Z', updatedAt: '2026-12-20T00:00:00Z'
      };
      const readerData: AttentionReaderData = { reader: reader, plans: [plan], books: [], logs: [] };
      const readingItems = buildReadingAttention([readerData], [], 'u1', today);
      expect(readingItems.length).assertEqual(1);
      expect(readingItems[0].status.includes('0 / 30')).assertTrue();

      const board: FamilyBoardData = {
        spaceId: 'f1', spaceName: '我们家', me: 'p1', seq: 1,
        people: [
          { id: 'p1', userId: 'u1', name: '我', color: 'blue', leftAt: null, seq: 1, deletedAt: null },
          { id: 'p2', userId: 'u2', name: '爸爸', color: 'rose', leftAt: null, seq: 1, deletedAt: null }
        ],
        entries: [{
          id: 'fe1', kind: 'todo', title: '缴电费', location: '', note: '', noteRev: 0,
          startDate: '2026-12-22', startTime: null, endDate: null, endTime: null, rule: null,
          skippedDates: [], people: ['p1'], peopleChangedAt: '2026-12-23T08:00:00Z', peopleChangedBy: 'p2',
          reminders: [], scheduleChangedAt: '2026-12-22T00:00:00Z', seq: 1, createdBy: 'p2', updatedBy: 'p2',
          createdAt: '2026-12-22T00:00:00Z', updatedAt: '2026-12-22T00:00:00Z', deletedAt: null
        }],
        completions: []
      };
      const todos: FamilyTodoRow[] = [{
        spaceId: 'f1', spaceName: '我们家', entryId: 'fe1', occurrence: 'once',
        date: '2026-12-22', overdue: true, mine: true
      }];
      const famItems = buildFamilyAttention([board], todos, today);
      expect(famItems.length).assertEqual(1);
      expect(famItems[0].key).assertEqual('family:overdue:fe1');

      const combined = readingItems.concat(famItems);
      const todoStates: Record<string, AttentionTodoState> = {};
      const visible = visibleAttentionItems(combined, {}, todoStates, []);
      expect(visible[0].app).assertEqual('family');
      const badges = computeAppBadgeCounts(visible);
      expect(badges['family']).assertEqual(1);
      expect(badges['reading']).assertEqual(1);

      const ignored = ignoreAttentionItem({}, visible[0]);
      expect(visibleAttentionItems(combined, ignored, todoStates, []).length).assertEqual(1);
      const parsed = parseIgnoredAttention(JSON.stringify(ignored));
      expect(Object.keys(pruneIgnoredAttention(parsed, 'family', [])).includes('family:overdue:fe1')).assertFalse();
      expect(attentionTodoStateKey({ itemId: 'a', kind: 'expire', date: '2026-12-24', title: '', content: '' }))
        .assertEqual('a:expire:2026-12-24');
    });
  });
}
