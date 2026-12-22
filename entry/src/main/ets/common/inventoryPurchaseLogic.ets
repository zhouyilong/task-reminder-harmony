import {
  daysBetweenYmd, formatInventoryQuantity, INVENTORY_INACTIVE_STATUSES, isInventoryLowStock,
  parseInventoryNameQuantity, todayYmd
} from './inventoryLogic';
import {
  InventoryItem, InventoryPurchase, InventoryShoppingList, PurchaseDraft, PurchaseGroup, PurchaseGroupBy,
  PurchaseMonthGroup, PurchaseNeedByHint, PurchaseReceiveTarget, PurchaseStats
} from '../models/inventoryModels';

function sameName(a: string, b: string): boolean {
  return a.trim().toLowerCase() === b.trim().toLowerCase();
}

function round2(value: number): number {
  return Math.round(value * 100) / 100;
}

export function matchPurchaseItem(items: InventoryItem[], name: string): InventoryItem | null {
  const candidates = items.filter((item: InventoryItem): boolean =>
    item.status !== 'disposed' && sameName(item.name, name));
  if (candidates.length === 0) {
    return null;
  }
  const sorted = candidates.slice().sort((a: InventoryItem, b: InventoryItem): number =>
    b.updatedAt.localeCompare(a.updatedAt));
  return sorted[0];
}

export function restockPurchaseDraft(item: InventoryItem, quantity?: number | null): PurchaseDraft {
  const qty = quantity !== undefined && quantity !== null ? quantity : Math.max(1, Math.ceil(item.minQuantity ?? 1));
  return {
    itemId: item.id,
    name: item.name,
    quantity: qty,
    unit: item.unit,
    categoryId: item.categoryId,
    locationId: item.locationId,
    estPrice: item.price
  };
}

export function quickPurchaseDraft(text: string, items: InventoryItem[]): PurchaseDraft | null {
  const parsed = parseInventoryNameQuantity(text);
  if (!parsed.name) {
    return null;
  }
  const matched = matchPurchaseItem(items, parsed.name);
  if (matched !== null) {
    const draft = restockPurchaseDraft(matched, parsed.quantity ?? 1);
    draft.name = matched.name;
    return draft;
  }
  return {
    name: parsed.name,
    quantity: parsed.quantity ?? 1,
    unit: ''
  };
}

export function pendingPurchasesOf(purchases: InventoryPurchase[]): InventoryPurchase[] {
  return purchases.filter((p: InventoryPurchase): boolean => p.status === 'pending');
}

export function receivedPurchasesOf(purchases: InventoryPurchase[]): InventoryPurchase[] {
  return purchases
    .filter((p: InventoryPurchase): boolean => p.status === 'received')
    .sort((a: InventoryPurchase, b: InventoryPurchase): number =>
      (b.purchaseDate ?? '').localeCompare(a.purchaseDate ?? '') ||
      (b.receivedAt ?? '').localeCompare(a.receivedAt ?? ''));
}

export function pendingPurchaseItemIds(purchases: InventoryPurchase[]): Set<string> {
  const set = new Set<string>();
  for (const p of purchases) {
    if (p.status === 'pending' && p.itemId) {
      set.add(p.itemId);
    }
  }
  return set;
}

export function estimatedPurchaseTotal(p: InventoryPurchase): number | null {
  if (p.estPrice === null || p.estPrice === undefined) {
    return null;
  }
  return round2(p.estPrice * p.quantity);
}

export function formatPurchaseMoney(value: number): string {
  return `¥${formatInventoryQuantity(round2(value))}`;
}

export function computePurchaseStats(purchases: InventoryPurchase[], today: string = todayYmd()): PurchaseStats {
  const month = today.slice(0, 7);
  let pending = 0;
  let estimated = 0;
  let monthSpent = 0;
  for (const p of purchases) {
    if (p.status === 'pending') {
      pending += 1;
      estimated += estimatedPurchaseTotal(p) ?? 0;
    } else if (p.purchaseDate !== null && p.purchaseDate.startsWith(month)) {
      monthSpent += p.paidAmount ?? 0;
    }
  }
  return {
    pending: pending,
    estimated: round2(estimated),
    monthSpent: round2(monthSpent)
  };
}

export function groupPendingPurchases(
  pending: InventoryPurchase[],
  by: PurchaseGroupBy,
  categoryName: (id: string | null) => string,
  categoryOrder: (id: string | null) => number
): PurchaseGroup[] {
  const map = new Map<string, PurchaseGroup>();
  for (const p of pending) {
    const key = by === 'category' ? (p.categoryId ?? '') : p.channel.trim();
    const label = by === 'category' ? (p.categoryId ? categoryName(p.categoryId) : '未分类') : (key || '未填渠道');
    let group = map.get(key);
    if (group === undefined) {
      group = { key: key, label: label, purchases: [] };
      map.set(key, group);
    }
    group.purchases.push(p);
  }
  const list = Array.from(map.values());
  for (const group of list) {
    group.purchases.sort((a: InventoryPurchase, b: InventoryPurchase): number =>
      (a.needBy ?? '9999').localeCompare(b.needBy ?? '9999') || a.createdAt.localeCompare(b.createdAt));
  }
  return list.sort((a: PurchaseGroup, b: PurchaseGroup): number => {
    const aEmpty = a.key.length === 0;
    const bEmpty = b.key.length === 0;
    if (aEmpty !== bEmpty) {
      return aEmpty ? 1 : -1;
    }
    if (by === 'category') {
      return categoryOrder(a.key.length > 0 ? a.key : null) - categoryOrder(b.key.length > 0 ? b.key : null);
    }
    return a.label.localeCompare(b.label, 'zh-CN');
  });
}

export function groupReceivedByMonth(received: InventoryPurchase[]): PurchaseMonthGroup[] {
  const map = new Map<string, PurchaseMonthGroup>();
  for (const p of receivedPurchasesOf(received)) {
    const month = (p.purchaseDate ?? p.receivedAt ?? '').slice(0, 7);
    let group = map.get(month);
    if (group === undefined) {
      const label = month.length === 7 ?
        `${Number(month.slice(0, 4))} 年 ${Number(month.slice(5, 7))} 月` :
        '日期未知';
      group = { month: month, label: label, total: 0, purchases: [] };
      map.set(month, group);
    }
    group.purchases.push(p);
    group.total = round2(group.total + (p.paidAmount ?? 0));
  }
  return Array.from(map.values());
}

export function purchaseNeedByHint(needBy: string | null, today: string = todayYmd()): PurchaseNeedByHint | null {
  if (!needBy) {
    return null;
  }
  const days = daysBetweenYmd(today, needBy);
  if (days < 0) {
    return { text: `已过 ${-days} 天`, late: true };
  }
  if (days === 0) {
    return { text: '今天要买', late: false };
  }
  if (days === 1) {
    return { text: '明天前', late: false };
  }
  return { text: `${needBy.slice(5).replace('-', '/')} 前`, late: false };
}

export function defaultPurchaseReceiveLocation(p: InventoryPurchase, items: Map<string, InventoryItem>): string | null {
  const item = p.itemId ? items.get(p.itemId) : undefined;
  return item !== undefined ? item.locationId : p.locationId;
}

export function purchaseReceiveTarget(p: InventoryPurchase, items: Map<string, InventoryItem>): PurchaseReceiveTarget {
  const item = p.itemId ? items.get(p.itemId) : undefined;
  return item !== undefined ? { merge: true, item: item } : { merge: false, item: null };
}

export function purchaseUnitPrice(paid: number | null, quantity: number): number | null {
  if (paid === null || !(quantity > 0)) {
    return null;
  }
  return round2(paid / quantity);
}

export function itemPurchaseHistory(purchases: InventoryPurchase[], itemId: string): InventoryPurchase[] {
  return receivedPurchasesOf(purchases.filter((p: InventoryPurchase): boolean =>
    p.receivedItemId === itemId || p.itemId === itemId));
}

export function itemPurchaseAverageUnitPrice(purchases: InventoryPurchase[], itemId: string): number | null {
  const history = itemPurchaseHistory(purchases, itemId);
  let totalPaid = 0;
  let totalQty = 0;
  for (const p of history) {
    const qty = p.receivedQuantity ?? p.quantity;
    if (p.paidAmount !== null && qty > 0) {
      totalPaid += p.paidAmount;
      totalQty += qty;
    }
  }
  if (!(totalQty > 0)) {
    return null;
  }
  return round2(totalPaid / totalQty);
}

export function restockPurchaseCandidates(items: InventoryItem[], purchases: InventoryPurchase[]): InventoryItem[] {
  const pending = pendingPurchaseItemIds(purchases);
  return items.filter((item: InventoryItem): boolean =>
    !INVENTORY_INACTIVE_STATUSES.includes(item.status) && isInventoryLowStock(item) && !pending.has(item.id));
}

export function buildPurchaseNote(
  pending: InventoryPurchase[],
  today: string,
  categoryName: (id: string | null) => string,
  categoryOrder: (id: string | null) => number
): InventoryShoppingList {
  const groups = groupPendingPurchases(pending, 'category', categoryName, categoryOrder);
  const formatLine = (p: InventoryPurchase): string => {
    const parts: string[] = [];
    if (p.channel.trim().length > 0) {
      parts.push(p.channel.trim());
    }
    if (p.note.trim().length > 0) {
      parts.push(p.note.trim());
    }
    const extra = parts.length > 0 ? `（${parts.join('，')}）` : '';
    return `- [ ] ${p.name} ×${formatInventoryQuantity(p.quantity)}${p.unit}${extra}`;
  };
  const content = groups.length === 1
    ? groups[0].purchases.map<string>(formatLine).join('\n')
    : groups.map<string>((group: PurchaseGroup): string =>
      `**${group.label}**\n${group.purchases.map<string>(formatLine).join('\n')}`).join('\n\n');
  return {
    title: `[物品] 采购清单（${today.slice(5).replace('-', '/')}）`,
    content: content
  };
}
