import { describe, expect, it } from '@ohos/hypium';
import { INVENTORY_UNPLACED } from '../main/ets/common/constants';
import {
  CATEGORY_ICON_KEYS, PRESET_INVENTORY_ROOMS, resolveInventoryCategoryIconPath, resolveInventoryCategoryTone,
  resolveInventoryLocationIconPath
} from '../main/ets/common/inventoryIcons';
import {
  buildInventoryCsv, buildInventoryLocationTree, buildInventoryReminderGroups, buildInventoryShoppingList,
  canMoveInventoryLocation, computeInventoryLocationCounts, countInventoryReminders, daysBetweenYmd, filterInventoryItems,
  fitInventoryPhotoWithin, flattenInventoryLocationTree, formatInventoryBytes, formatInventoryQuantity,
  highlightInventoryMatch, inventoryAncestry, inventoryAvatarColor, inventoryAvatarText, inventoryChildrenMap,
  inventoryDescendantIds, inventoryLocationDepth, inventoryLocationKindLabel, inventoryLocationPath, inventoryMemberName,
  inventoryPhotoEncodePlan, inventoryQuantityText, inventoryReminderState, inventorySearchTerms, inventoryStatusLabel,
  inventorySubtreeHeight, inventoryTodoDue, inventoryTodoId, inventoryTodoKey, inventoryTodoTitle, isValidYmdDate,
  mergeInventoryRows, normalizeInventoryPrice, normalizeInventoryQuantity, parseInventoryNameQuantity, relativeDaysText,
  searchInventoryItems, sortInventoryItems, todayYmd, validateInventoryCategoryName, validateInventoryItemName,
  validateInventoryLocationName, validateInventorySpaceName
} from '../main/ets/common/inventoryLogic';
import {
  InventoryBatchItemsRequest, InventoryCategory, InventoryItem, InventoryItemPatch, InventoryLocation,
  InventoryLocationPatch, InventoryLocationTreeNode, InventoryMember, InventoryPhotoEncodeStep,
  InventorySearchContext, InventorySeqRow
} from '../main/ets/models/inventoryModels';

const STAMP = '2026-12-10T08:30:00.000Z';

function location(id: string, name: string, parentId: string | null, sortOrder: number = 0): InventoryLocation {
  return {
    id: id, name: name, parentId: parentId, sortOrder: sortOrder, kind: 'area', note: '', seq: 1,
    createdBy: null, updatedBy: null, createdAt: STAMP, updatedAt: STAMP, deletedAt: null
  };
}

function item(id: string, name: string, locationId: string | null = null): InventoryItem {
  return {
    id: id, name: name, locationId: locationId, categoryId: null, quantity: 1, unit: '', minQuantity: null,
    ownerUserId: null, status: 'stored', tags: [], purchaseDate: null, price: null, expireDate: null, warrantyUntil: null,
    lentTo: null, lentDue: null, note: '', photos: [], seq: 1, createdBy: null, updatedBy: null,
    createdAt: STAMP, updatedAt: STAMP, deletedAt: null
  };
}

function category(id: string, name: string): InventoryCategory {
  return { id: id, name: name, icon: 'box', sortOrder: 0, seq: 1, deletedAt: null };
}

function searchContext(locations: InventoryLocation[]): InventorySearchContext {
  const byId = new Map<string, InventoryLocation>();
  for (const entry of locations) {
    byId.set(entry.id, entry);
  }
  return { byId: byId, children: inventoryChildrenMap(locations),
    categories: new Map<string, InventoryCategory>(), userId: 'me' };
}

function itemIds(items: InventoryItem[]): string {
  return items.map<string>((entry: InventoryItem): string => entry.id).join(',');
}

export default function inventoryLogicTest(): void {
  describe('InventoryLogic', (): void => {
    it('reads all five quantity suffixes and formats two decimal places', 0, (): void => {
      for (const separator of ['×', 'x', 'X', '*', '＊']) {
        const parsed = parseInventoryNameQuantity(' 毛巾 ' + separator + ' 2.555 ');
        expect(parsed.name).assertEqual('毛巾');
        expect(parsed.quantity).assertEqual(2.56);
      }
      for (const input of ['只有名字', '×4', '电池 x0', '电池 x1000001', '电池 x-2']) {
        expect(parseInventoryNameQuantity(input).name).assertEqual(input);
        expect(parseInventoryNameQuantity(input).quantity).assertNull();
      }
      expect(formatInventoryQuantity(2)).assertEqual('2');
      expect(formatInventoryQuantity(2.345)).assertEqual('2.35');
      expect(formatInventoryQuantity(0.101)).assertEqual('0.1');
      expect(formatInventoryQuantity(NaN)).assertEqual('0');
      const battery = item('battery', '电池');
      battery.quantity = 2.5;
      battery.unit = '节';
      expect(inventoryQuantityText(battery)).assertEqual('2.5节');
    });

    it('builds ordered location trees with safe ancestry and unplaced counts', 0, (): void => {
      const room = location('room', '客厅', null, 2);
      const cabinet = location('cabinet', '柜子', room.id);
      const drawer = location('drawer', '抽屉', cabinet.id);
      const orphan = location('orphan', '阳台', 'missing', 1);
      const locations = [drawer, room, cabinet, orphan];
      const ctx = searchContext(locations);
      const tree = buildInventoryLocationTree(locations);
      expect(tree[0].location.id).assertEqual('orphan');
      expect(tree[1].children[0].children[0].depth).assertEqual(3);
      const rows = flattenInventoryLocationTree(tree, new Set<string>(['room']));
      expect(rows.map<string>((node: InventoryLocationTreeNode): string => node.location.id).join(','))
        .assertEqual('orphan,room,cabinet');
      expect(inventoryAncestry(ctx.byId, drawer.id)[0].id).assertEqual('room');
      expect(inventoryLocationPath(ctx.byId, drawer.id)).assertEqual('客厅 › 柜子 › 抽屉');
      expect(inventoryLocationPath(ctx.byId, 'missing')).assertEqual('未放置');
      expect(inventoryLocationDepth(ctx.byId, drawer.id)).assertEqual(3);
      expect(inventoryDescendantIds(ctx.children, room.id).join(',')).assertEqual('cabinet,drawer');
      expect(inventorySubtreeHeight(ctx.children, room.id)).assertEqual(3);
      const items = [item('a', '电视', room.id), item('b', '电池', drawer.id), item('c', '书'), item('d', '纸', 'missing')];
      const counts = computeInventoryLocationCounts(locations, items);
      expect(counts.direct.get(room.id)).assertEqual(1);
      expect(counts.total.get(room.id)).assertEqual(2);
      expect(counts.total.get(cabinet.id)).assertEqual(1);
      expect(counts.unplaced).assertEqual(2);
    });

    it('rejects moves that form cycles or exceed six levels', 0, (): void => {
      const ctx = searchContext([
        location('a', '一', null), location('b', '二', 'a'), location('c', '三', 'b'),
        location('d', '四', 'c'), location('e', '五', 'd'), location('f', '六', 'e'),
        location('root', '柜子', null), location('child', '抽屉', 'root')
      ]);
      expect(canMoveInventoryLocation(ctx.byId, ctx.children, 'a', 'a')).assertFalse();
      expect(canMoveInventoryLocation(ctx.byId, ctx.children, 'a', 'f')).assertFalse();
      expect(canMoveInventoryLocation(ctx.byId, ctx.children, 'root', 'e')).assertFalse();
      expect(canMoveInventoryLocation(ctx.byId, ctx.children, 'root', 'd')).assertTrue();
      expect(canMoveInventoryLocation(ctx.byId, ctx.children, 'root', null)).assertTrue();
      expect(canMoveInventoryLocation(ctx.byId, ctx.children, 'root', 'missing')).assertFalse();
      const cyclic = searchContext([location('x', '一', 'y'), location('y', '二', 'x')]);
      expect(inventoryLocationDepth(cyclic.byId, 'x')).assertEqual(2);
      expect(canMoveInventoryLocation(cyclic.byId, cyclic.children, 'x', null)).assertFalse();
    });

    it('filters by location tree, active status, category and ownership', 0, (): void => {
      const ctx = searchContext([location('room', '书房', null), location('shelf', '书柜', 'room')]);
      const book = item('book', '书', 'shelf');
      book.ownerUserId = 'me';
      book.categoryId = 'books';
      const used = item('used', '纸', 'shelf');
      used.status = 'used_up';
      used.ownerUserId = 'other';
      const items = [book, used, item('unplaced', '剪刀'), item('missing', '胶带', 'gone')];
      expect(itemIds(filterInventoryItems(items, { locationId: 'room', includeChildren: true, owner: 'mine',
        categoryId: 'books' }, ctx))).assertEqual('book');
      expect(itemIds(filterInventoryItems(items, { locationId: 'room' }, ctx))).assertEqual('');
      expect(itemIds(filterInventoryItems(items, { owner: 'other', showInactive: true }, ctx))).assertEqual('used');
      expect(itemIds(filterInventoryItems(items, { locationId: INVENTORY_UNPLACED, owner: 'public' }, ctx)))
        .assertEqual('unplaced,missing');
    });

    it('searches across locations and multiple fields with tag prefixes', 0, (): void => {
      const ctx = searchContext([location('room', '客厅', null), location('drawer', '抽屉', 'room')]);
      ctx.categories.set('electronics', category('electronics', '电子'));
      const battery = item('battery', 'USB 电池', 'drawer');
      battery.tags = ['TravelKit', '备用'];
      battery.categoryId = 'electronics';
      battery.note = '标签 #杂项';
      battery.lentTo = '朋友';
      const items = [battery, item('cup', '杯子', 'room')];
      expect(itemIds(searchInventoryItems(items, '  客厅 抽屉 USB #travel 电子 朋友 ', ctx))).assertEqual('battery');
      expect(itemIds(searchInventoryItems(items, '客厅', ctx))).assertEqual('battery,cup');
      expect(searchInventoryItems(items, '#avel', ctx).length).assertEqual(0);
      expect(searchInventoryItems(items, '#杂项', ctx).length).assertEqual(0);
      expect(searchInventoryItems(items, '', ctx).length).assertEqual(0);
      expect(inventorySearchTerms('  USB  电池  ').join(',')).assertEqual('usb,电池');
      expect(highlightInventoryMatch('一组 USB 电池', '#travel usb').before).assertEqual('一组 ');
      expect(highlightInventoryMatch('一组 USB 电池', '#travel usb').match).assertEqual('USB');
      expect(highlightInventoryMatch('一组 USB 电池', '#travel usb').after).assertEqual(' 电池');
    });

    it('sorts all five ways without mutating the input', 0, (): void => {
      const a = item('a', 'Alpha');
      a.quantity = 3;
      a.updatedAt = '2026-12-12';
      const b = item('b', 'Bravo');
      b.quantity = 1;
      b.createdAt = '2026-12-12';
      b.expireDate = '2027-01-01';
      const c = item('c', 'Charlie');
      c.quantity = 2;
      c.createdAt = '2026-12-11';
      c.updatedAt = '2026-12-11';
      c.expireDate = '2026-12-31';
      const items = [c, a, b];
      expect(itemIds(sortInventoryItems(items, 'name'))).assertEqual('a,b,c');
      expect(itemIds(sortInventoryItems(items, 'updated'))).assertEqual('a,c,b');
      expect(itemIds(sortInventoryItems(items, 'created'))).assertEqual('b,c,a');
      expect(itemIds(sortInventoryItems(items, 'quantity'))).assertEqual('b,c,a');
      expect(itemIds(sortInventoryItems(items, 'expire'))).assertEqual('c,b,a');
      expect(itemIds(items)).assertEqual('c,a,b');
    });

    it('groups dated and low stock reminders and builds matching titles and shopping lists', 0, (): void => {
      const expired = item('a', '牛奶');
      expired.expireDate = '2026-12-30';
      const soon = item('b', '酸奶');
      soon.expireDate = '2027-01-30';
      const warranty = item('c', '风扇');
      warranty.warrantyUntil = '2026-12-31';
      const lent = item('d', '雨伞');
      lent.status = 'lent';
      lent.lentTo = '小周';
      lent.lentDue = '2026-12-29';
      const undated = item('e', '箱子');
      undated.status = 'lent';
      const low = item('f', '纸巾');
      low.unit = '包';
      low.minQuantity = 1;
      const inactive = item('g', '面包');
      inactive.status = 'disposed';
      inactive.expireDate = '2026-12-30';
      const far = item('h', '酱油');
      far.expireDate = '2027-01-31';
      const groups = buildInventoryReminderGroups([inactive, far, undated, low, lent, warranty, soon, expired], '2026-12-31');
      expect(countInventoryReminders(groups)).assertEqual(6);
      expect(groups.soon[0].days).assertEqual(30);
      expect(inventoryReminderState(groups.expired[0])).assertEqual('过期 1 天');
      expect(inventoryReminderState(groups.warranty[0])).assertEqual('保修今天到期');
      expect(inventoryReminderState(groups.lent[0])).assertEqual('超期 2 天');
      expect(inventoryReminderState(groups.lent[1])).assertEqual('未约定归还');
      expect(inventoryReminderState(groups.lowStock[0])).assertEqual('剩 1包');
      expect(inventoryTodoTitle(groups.expired[0])).assertEqual('[收纳] 牛奶 已过期');
      expect(inventoryTodoTitle(groups.soon[0])).assertEqual('[收纳] 酸奶 到期（2027-01-30）');
      expect(inventoryTodoTitle(groups.lent[0])).assertEqual('[收纳] 找 小周 要回 雨伞');
      expect(inventoryTodoTitle(groups.lowStock[0])).assertEqual('[收纳] 补货：纸巾');
      expect(inventoryTodoKey(groups.lowStock[0])).assertEqual('f:lowstock:');
      const shopping = buildInventoryShoppingList([low, soon], '2026-12-31');
      expect(shopping.title).assertEqual('[收纳] 购物清单（12/31）');
      expect(shopping.content).assertEqual('- [ ] 纸巾（包）\n- [ ] 酸奶');
    });

    it('matches the Rust namespace, UTF-8 separators and UUID v8 bit masks', 0, (): void => {
      const id = inventoryTodoId('item-1', 'expire', '2026-12-31');
      // 同一 Rust 算法的固定向量，第二个用例覆盖多字节 UTF-8。
      expect(id).assertEqual('472dbdbc-20a0-8f53-aadf-bb4cb1929607');
      expect(inventoryTodoId('物品-📦', 'warranty', '2027-01-01')).assertEqual('ae75de9c-06e6-86aa-97d7-fd634cf221e5');
      expect(inventoryTodoId('item-1', 'expire', '2026-12-31')).assertEqual(id);
      expect(inventoryTodoId('item-1', 'expire', '2027-01-01') === id).assertFalse();
      expect(inventoryTodoId('item-2', 'expire', '2026-12-31') === id).assertFalse();
      expect(inventoryTodoId('item-1', 'lent', '2026-12-31') === id).assertFalse();
      expect(/^[0-9a-f]{8}-[0-9a-f]{4}-8[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(id)).assertTrue();
    });

    it('uses a future 17:30 deadline and rolls exactly at the cutoff', 0, (): void => {
      const before = new Date(2026, 11, 31, 17, 29, 59);
      const cutoff = new Date(2026, 11, 31, 17, 30);
      expect(inventoryTodoDue('2027-01-03', cutoff)).assertEqual('2027-01-03T17:30:00');
      expect(inventoryTodoDue('2026-12-31', before)).assertEqual('2026-12-31T17:30:00');
      expect(inventoryTodoDue('2026-12-30', before)).assertEqual('2026-12-31T17:30:00');
      expect(inventoryTodoDue('2026-12-31', cutoff)).assertEqual('2027-01-01T17:30:00');
      expect(inventoryTodoDue(null, cutoff)).assertEqual('2027-01-01T17:30:00');
      expect(inventoryTodoDue('2026-02-30', before)).assertEqual('2026-12-31T17:30:00');
      expect(todayYmd(before)).assertEqual('2026-12-31');
      expect(daysBetweenYmd('2026-03-07', '2026-03-09')).assertEqual(2);
      expect(relativeDaysText(-1)).assertEqual('昨天');
    });

    it('merges by seq and applies tombstones in and across batches', 0, (): void => {
      const rows = new Map<string, InventoryCategory>();
      const tombstones = new Map<string, number>();
      const old = category('a', '旧值');
      const current = category('a', '新值');
      current.seq = 2;
      mergeInventoryRows<InventoryCategory>(rows, [current, old], tombstones);
      expect(rows.get('a')?.name).assertEqual('新值');
      const stale: InventoryCategory = category('a', '旧删除');
      stale.deletedAt = STAMP;
      mergeInventoryRows<InventoryCategory>(rows, [stale], tombstones);
      expect(rows.size).assertEqual(1);
      stale.seq = 3;
      mergeInventoryRows<InventoryCategory>(rows, [stale, old], tombstones);
      expect(rows.size).assertEqual(0);
      mergeInventoryRows<InventoryCategory>(rows, [current], tombstones);
      expect(rows.has('a')).assertFalse();
      current.seq = 4;
      mergeInventoryRows<InventoryCategory>(rows, [current], tombstones);
      expect(rows.has('a')).assertTrue();
      const basic = new Map<string, InventorySeqRow>();
      mergeInventoryRows<InventorySeqRow>(basic, [{ id: 'b', seq: 1, deletedAt: null }, { id: 'b', seq: 2, deletedAt: STAMP }]);
      expect(basic.size).assertEqual(0);
    });

    it('writes the exact CSV columns, BOM, CRLF and quoted cells', 0, (): void => {
      const ctx = searchContext([location('room', '书房', null)]);
      ctx.categories.set('category', category('category', '书籍'));
      const entry = item('a', '甲,"乙"', 'room');
      entry.categoryId = 'category';
      entry.quantity = 1.5;
      entry.unit = '本';
      entry.tags = ['漫画', '纪念'];
      entry.price = 2;
      entry.note = '第一行\n第二行';
      const csv = buildInventoryCsv([entry], ctx.byId, ctx.categories, (_id: string | null): string => '公共');
      expect(csv).assertEqual('\uFEFF名称,位置,数量,单位,分类,标签,归属,状态,购买日期,价格,到期日,保修截止,' +
        '借给,应还日期,低库存提醒,备注,照片数,更新时间\r\n' +
        '"甲,""乙""",书房,1.5,本,书籍,漫画、纪念,公共,收纳中,,2.00,,,,,,"第一行\n第二行",0,2026-12-10');
    });

    it('scales without enlargement and tries desktop photo settings in order', 0, (): void => {
      expect(fitInventoryPhotoWithin(3024, 4032, 1280).width).assertEqual(960);
      expect(fitInventoryPhotoWithin(3024, 4032, 1280).height).assertEqual(1280);
      expect(fitInventoryPhotoWithin(400, 200, 1024).width).assertEqual(400);
      expect(fitInventoryPhotoWithin(1, 400, 240).width).assertEqual(1);
      expect(inventoryPhotoEncodePlan().map<string>((step: InventoryPhotoEncodeStep): string =>
        step.edge + ':' + step.quality).join(',')).assertEqual('1280:0.72,1280:0.62,1280:0.52,1024:0.62,1024:0.52');
      expect(formatInventoryBytes(1536)).assertEqual('1.5 KB');
    });

    it('uses all twelve core category icons and safe fallbacks', 0, (): void => {
      expect(CATEGORY_ICON_KEYS.join(',')).assertEqual('shirt,cup,pill,file,device,tool,home,sparkle,book,toy,gift,box');
      for (const key of CATEGORY_ICON_KEYS) {
        expect(resolveInventoryCategoryIconPath(key).startsWith('M')).assertTrue();
      }
      expect(resolveInventoryCategoryIconPath('toString')).assertEqual(resolveInventoryCategoryIconPath('box'));
      expect(resolveInventoryCategoryTone()).assertEqual('slate');
      expect(resolveInventoryCategoryTone('book')).assertEqual('cyan');
      expect(resolveInventoryLocationIconPath('unknown')).assertEqual(resolveInventoryLocationIconPath('area'));
      expect(PRESET_INVENTORY_ROOMS.join(',')).assertEqual('客厅,主卧,次卧,厨房,卫生间,书房,阳台,储藏室');
      expect(inventoryStatusLabel('future')).assertEqual('未知');
      expect(inventoryLocationKindLabel('furniture')).assertEqual('家具');
      const member: InventoryMember = { userId: 'user', nickname: ' ', username: 'name', role: 'owner', joinedAt: STAMP };
      expect(inventoryMemberName(member)).assertEqual('name');
      expect(inventoryAvatarText(' 📦 收纳 ')).assertEqual('📦');
      expect(inventoryAvatarColor('a')).assertEqual('blue');
    });

    it('preserves PATCH omission and explicit null and validates input limits', 0, (): void => {
      const locationPatch: InventoryLocationPatch = { name: undefined, parentId: null };
      const itemPatch: InventoryItemPatch = { locationId: undefined, categoryId: null, quantity: 0, lentDue: null };
      const batch: InventoryBatchItemsRequest = { ids: ['a'], ownerUserId: null, categoryId: undefined };
      expect(JSON.stringify(locationPatch)).assertEqual('{"parentId":null}');
      expect(JSON.stringify(itemPatch)).assertEqual('{"categoryId":null,"quantity":0,"lentDue":null}');
      expect(JSON.stringify(batch)).assertEqual('{"ids":["a"],"ownerUserId":null}');
      expect(validateInventorySpaceName(' 家庭\u0001 ')).assertEqual('家庭');
      expect(validateInventoryLocationName(' 卧室 ')).assertEqual('卧室');
      expect(validateInventoryCategoryName('📦'.repeat(10))).assertEqual('📦'.repeat(10));
      expect(validateInventoryItemName(' 物品 ')).assertEqual('物品');
      expect(normalizeInventoryQuantity(0)).assertEqual(0);
      expect(normalizeInventoryQuantity(1.236)).assertEqual(1.24);
      expect(normalizeInventoryPrice(19.999)).assertEqual(20);
      expect(isValidYmdDate('2024-02-29')).assertTrue();
      expect(isValidYmdDate('2026-02-29')).assertFalse();
      expect(isValidYmdDate('2024-2-09')).assertFalse();
    });
  });
}
