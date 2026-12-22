import { describe, expect, it } from '@ohos/hypium';
import {
  buildPurchaseNote, computePurchaseStats, defaultPurchaseReceiveLocation, estimatedPurchaseTotal, formatPurchaseMoney,
  groupPendingPurchases, groupReceivedByMonth, itemPurchaseAverageUnitPrice, itemPurchaseHistory, matchPurchaseItem,
  purchaseNeedByHint, purchaseUnitPrice, quickPurchaseDraft, restockPurchaseCandidates, restockPurchaseDraft
} from '../main/ets/common/inventoryPurchaseLogic';
import { InventoryItem, InventoryPurchase } from '../main/ets/models/inventoryModels';

function makeItem(id: string, name: string, qty: number, minQty: number | null, locId: string | null = 'loc-1'): InventoryItem {
  return {
    id: id,
    locationId: locId,
    categoryId: 'cat-1',
    name: name,
    quantity: qty,
    unit: '箱',
    minQuantity: minQty,
    ownerUserId: null,
    status: 'stored',
    tags: [],
    purchaseDate: null,
    price: 45,
    expireDate: null,
    warrantyUntil: null,
    lentTo: null,
    lentDue: null,
    note: '',
    photos: [],
    seq: 1,
    createdBy: null,
    updatedBy: null,
    createdAt: '2026-12-01T00:00:00Z',
    updatedAt: '2026-12-10T00:00:00Z',
    deletedAt: null
  };
}

function makePurchase(
  id: string,
  name: string,
  status: string,
  qty: number = 2,
  estPrice: number | null = 10,
  paidAmount: number | null = null,
  purchaseDate: string | null = null,
  itemId: string | null = null,
  needBy: string | null = null,
  channel: string = ''
): InventoryPurchase {
  return {
    id: id,
    itemId: itemId,
    name: name,
    categoryId: 'cat-1',
    quantity: qty,
    unit: '箱',
    estPrice: estPrice,
    channel: channel,
    link: '',
    locationId: 'loc-2',
    assigneeUserId: null,
    needBy: needBy,
    note: '',
    source: 'manual',
    status: status,
    receivedQuantity: status === 'received' ? qty : null,
    paidAmount: paidAmount,
    purchaseDate: purchaseDate,
    receivedAt: status === 'received' ? '2026-12-20T10:00:00Z' : null,
    receivedBy: null,
    receivedItemId: status === 'received' ? itemId : null,
    seq: 1,
    createdBy: null,
    updatedBy: null,
    createdAt: '2026-12-18T00:00:00Z',
    updatedAt: '2026-12-18T00:00:00Z',
    deletedAt: null
  };
}

export default function inventoryPurchaseLogicTest(): void {
  describe('InventoryPurchaseLogic', (): void => {
    it('matchesItemsAndBuildsQuickAndRestockDrafts', 0, (): void => {
      const milk = makeItem('i1', '纯牛奶', 1, 2, 'loc-kitchen');
      const matched = matchPurchaseItem([milk], '  纯牛奶 ');
      expect(matched !== null).assertTrue();
      expect(matched!.id).assertEqual('i1');

      const quick = quickPurchaseDraft('纯牛奶 ×3', [milk]);
      expect(quick !== null).assertTrue();
      expect(quick!.itemId).assertEqual('i1');
      expect(quick!.quantity).assertEqual(3);
      expect(quick!.unit).assertEqual('箱');

      const fresh = quickPurchaseDraft('草莓 ×2', [milk]);
      expect(fresh !== null).assertTrue();
      expect(fresh!.itemId === undefined).assertTrue();
      expect(fresh!.name).assertEqual('草莓');
      expect(fresh!.quantity).assertEqual(2);

      const restock = restockPurchaseDraft(milk);
      expect(restock.quantity).assertEqual(2);
      expect(restock.locationId).assertEqual('loc-kitchen');
    });

    it('computesStatsGroupingAndNeedByHints', 0, (): void => {
      const p1 = makePurchase('p1', '牛奶', 'pending', 2, 30, null, null, 'i1', '2026-12-20', '山姆');
      const p2 = makePurchase('p2', '纸巾', 'pending', 1, 25, null, null, null, '2026-12-21', '京东');
      const r1 = makePurchase('r1', '牛奶', 'received', 2, 30, 56, '2026-12-15', 'i1');
      const r2 = makePurchase('r2', '牛奶', 'received', 1, 30, 32, '2026-11-28', 'i1');

      expect(estimatedPurchaseTotal(p1)).assertEqual(60);
      expect(formatPurchaseMoney(56)).assertEqual('¥56');

      const stats = computePurchaseStats([p1, p2, r1, r2], '2026-12-21');
      expect(stats.pending).assertEqual(2);
      expect(stats.estimated).assertEqual(85);
      expect(stats.monthSpent).assertEqual(56);

      const byChannel = groupPendingPurchases([p1, p2], 'channel', () => '食品', () => 0);
      expect(byChannel.length).assertEqual(2);

      const byMonth = groupReceivedByMonth([r1, r2]);
      expect(byMonth.length).assertEqual(2);
      expect(byMonth[0].month).assertEqual('2026-12');
      expect(byMonth[0].total).assertEqual(56);

      const late = purchaseNeedByHint('2026-12-20', '2026-12-21');
      expect(late !== null && late.late).assertTrue();
      expect(late!.text).assertEqual('已过 1 天');
      const todayHint = purchaseNeedByHint('2026-12-21', '2026-12-21');
      expect(todayHint !== null && !todayHint.late && todayHint.text === '今天要买').assertTrue();
    });

    it('calculatesUnitPriceHistoryCandidatesAndNote', 0, (): void => {
      const milk = makeItem('i1', '牛奶', 1, 2, 'loc-1');
      const tissue = makeItem('i2', '纸巾', 0, 1, 'loc-2');
      const pendingMilk = makePurchase('p1', '牛奶', 'pending', 2, 30, null, null, 'i1', null, '山姆');
      const r1 = makePurchase('r1', '牛奶', 'received', 2, 30, 50, '2026-12-15', 'i1');
      const r2 = makePurchase('r2', '牛奶', 'received', 2, 30, 70, '2026-12-10', 'i1');

      expect(purchaseUnitPrice(50, 2)).assertEqual(25);
      expect(itemPurchaseHistory([pendingMilk, r1, r2], 'i1').length).assertEqual(2);
      expect(itemPurchaseAverageUnitPrice([pendingMilk, r1, r2], 'i1')).assertEqual(30);

      const itemsMap = new Map<string, InventoryItem>();
      itemsMap.set('i1', milk);
      expect(defaultPurchaseReceiveLocation(pendingMilk, itemsMap)).assertEqual('loc-1');

      const candidates = restockPurchaseCandidates([milk, tissue], [pendingMilk]);
      expect(candidates.length).assertEqual(1);
      expect(candidates[0].id).assertEqual('i2');

      const note = buildPurchaseNote([pendingMilk], '2026-12-21', () => '食品', () => 1);
      expect(note.title).assertEqual('[物品] 采购清单（12/21）');
      expect(note.content).assertEqual('- [ ] 牛奶 ×2箱（山姆）');
    });
  });
}
