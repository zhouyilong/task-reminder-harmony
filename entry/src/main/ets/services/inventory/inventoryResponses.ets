import { isSha256Hex } from '../../common/chatFiles';
import {
  InventoryActivity, InventoryActivityPage, InventoryCategory, InventoryInvite, InventoryItem, InventoryLocation,
  InventoryMember, InventoryMutation, InventoryPhoto, InventoryPurchase, InventorySnapshot, InventorySpace,
  InventorySpaceList, InventoryTrash, InventoryUserHit
} from '../../models/inventoryModels';
import { ApiError } from '../http/ApiClient';

function invalidResponse(): ApiError {
  return new ApiError(0, 'invalid_inventory_response', '服务器返回的收纳数据无效');
}

function validSeq(value: number): boolean {
  return Number.isSafeInteger(value) && value >= 0;
}

function validId(value: string): boolean {
  return typeof value === 'string' && /^[a-zA-Z0-9-]+$/.test(value);
}

function nullableString(value: string | null): boolean {
  return value === null || typeof value === 'string';
}

function nullableNumber(value: number | null): boolean {
  return value === null || Number.isFinite(value);
}

function validRows<T>(rows: T[] | null, check: (row: T | null) => boolean): boolean {
  return Array.isArray(rows) && rows.every(check);
}

function validSpace(space: InventorySpace | null): boolean {
  return !!space && validId(space.id) && typeof space.name === 'string' && typeof space.kind === 'string' &&
    typeof space.myRole === 'string' && validId(space.ownerId) && validSeq(space.memberCount) &&
    validSeq(space.itemCount) && validSeq(space.seq) && typeof space.createdAt === 'string';
}

function validMember(member: InventoryMember | null): boolean {
  return !!member && validId(member.userId) && typeof member.username === 'string' &&
    typeof member.nickname === 'string' && typeof member.role === 'string' && typeof member.joinedAt === 'string';
}

function validInvite(invite: InventoryInvite | null): boolean {
  return !!invite && validId(invite.id) && validId(invite.spaceId) && typeof invite.spaceName === 'string' &&
    validSeq(invite.memberCount) && validId(invite.inviterId) && typeof invite.inviterName === 'string' &&
    validId(invite.inviteeId) && typeof invite.inviteeName === 'string' && typeof invite.inviteeUsername === 'string' &&
    typeof invite.status === 'string' && typeof invite.createdAt === 'string' && typeof invite.expiresAt === 'string';
}

function validUser(user: InventoryUserHit | null): boolean {
  return !!user && validId(user.id) && typeof user.username === 'string' && typeof user.nickname === 'string' &&
    typeof user.member === 'boolean' && typeof user.invited === 'boolean';
}

function validLocation(location: InventoryLocation | null): boolean {
  return !!location && validId(location.id) && nullableString(location.parentId) && typeof location.name === 'string' &&
    typeof location.kind === 'string' && typeof location.note === 'string' && Number.isSafeInteger(location.sortOrder) &&
    validSeq(location.seq) && nullableString(location.createdBy) && nullableString(location.updatedBy) &&
    typeof location.createdAt === 'string' && typeof location.updatedAt === 'string' && nullableString(location.deletedAt);
}

function validCategory(category: InventoryCategory | null): boolean {
  return !!category && validId(category.id) && typeof category.name === 'string' && typeof category.icon === 'string' &&
    Number.isSafeInteger(category.sortOrder) && validSeq(category.seq) && nullableString(category.deletedAt);
}

function validPhoto(photo: InventoryPhoto | null): boolean {
  return !!photo && typeof photo.sha256 === 'string' && isSha256Hex(photo.sha256) && typeof photo.thumb === 'string' &&
    isSha256Hex(photo.thumb) && validSeq(photo.width) && validSeq(photo.height);
}

function validItem(item: InventoryItem | null): boolean {
  return !!item && validId(item.id) && nullableString(item.locationId) && nullableString(item.categoryId) &&
    typeof item.name === 'string' && Number.isFinite(item.quantity) && typeof item.unit === 'string' &&
    nullableNumber(item.minQuantity) && nullableString(item.ownerUserId) && typeof item.status === 'string' &&
    Array.isArray(item.tags) && item.tags.every((tag: string): boolean => typeof tag === 'string') &&
    nullableString(item.purchaseDate) && nullableNumber(item.price) && nullableString(item.expireDate) &&
    nullableString(item.warrantyUntil) && nullableString(item.lentTo) && nullableString(item.lentDue) &&
    typeof item.note === 'string' && validRows<InventoryPhoto>(item.photos, validPhoto) && validSeq(item.seq) &&
    nullableString(item.createdBy) && nullableString(item.updatedBy) && typeof item.createdAt === 'string' &&
    typeof item.updatedAt === 'string' && nullableString(item.deletedAt);
}

function validActivity(activity: InventoryActivity | null): boolean {
  return !!activity && validSeq(activity.id) && nullableString(activity.actorId) &&
    typeof activity.actorName === 'string' && typeof activity.action === 'string' &&
    typeof activity.targetType === 'string' && nullableString(activity.targetId) &&
    typeof activity.targetName === 'string' && typeof activity.summary === 'string' && typeof activity.createdAt === 'string';
}

function validPurchase(purchase: InventoryPurchase | null): boolean {
  return !!purchase && validId(purchase.id) && nullableString(purchase.itemId) && typeof purchase.name === 'string' &&
    nullableString(purchase.categoryId) && Number.isFinite(purchase.quantity) && typeof purchase.unit === 'string' &&
    nullableNumber(purchase.estPrice) && typeof purchase.channel === 'string' && typeof purchase.link === 'string' &&
    nullableString(purchase.locationId) && nullableString(purchase.assigneeUserId) &&
    nullableString(purchase.needBy) && typeof purchase.note === 'string' && typeof purchase.source === 'string' &&
    typeof purchase.status === 'string' && nullableNumber(purchase.receivedQuantity) &&
    nullableNumber(purchase.paidAmount) && nullableString(purchase.purchaseDate) &&
    nullableString(purchase.receivedAt) && nullableString(purchase.receivedBy) &&
    nullableString(purchase.receivedItemId) && validSeq(purchase.seq) &&
    nullableString(purchase.createdBy) && nullableString(purchase.updatedBy) &&
    typeof purchase.createdAt === 'string' && typeof purchase.updatedAt === 'string' &&
    nullableString(purchase.deletedAt);
}

export function validateInventorySpace(space: InventorySpace): InventorySpace {
  if (!validSpace(space)) {
    throw invalidResponse();
  }
  return space;
}

export function validateInventorySpaceList(list: InventorySpaceList): InventorySpaceList {
  if (!list || !validRows<InventorySpace>(list.spaces, validSpace) || !validRows<InventoryInvite>(list.invites, validInvite)) {
    throw invalidResponse();
  }
  return list;
}

export function validateInventoryMembers(members: InventoryMember[]): InventoryMember[] {
  if (!validRows<InventoryMember>(members, validMember)) {
    throw invalidResponse();
  }
  return members;
}

export function validateInventoryInvites(invites: InventoryInvite[]): InventoryInvite[] {
  if (!validRows<InventoryInvite>(invites, validInvite)) {
    throw invalidResponse();
  }
  return invites;
}

export function validateInventoryUsers(users: InventoryUserHit[]): InventoryUserHit[] {
  if (!validRows<InventoryUserHit>(users, validUser)) {
    throw invalidResponse();
  }
  return users;
}

export function validateInventorySnapshot(snapshot: InventorySnapshot, spaceId: string): InventorySnapshot {
  if (!snapshot || !validSpace(snapshot.space) || snapshot.space.id !== spaceId || !validSeq(snapshot.seq) ||
    !validRows<InventoryMember>(snapshot.members, validMember) || !validRows<InventoryLocation>(snapshot.locations, validLocation) ||
    !validRows<InventoryCategory>(snapshot.categories, validCategory) || !validRows<InventoryItem>(snapshot.items, validItem) ||
    (snapshot.purchases !== undefined && !validRows<InventoryPurchase>(snapshot.purchases, validPurchase))) {
    throw invalidResponse();
  }
  return snapshot;
}

export function validateInventoryMutation(mutation: InventoryMutation): InventoryMutation {
  if (!mutation || !validSeq(mutation.seq) ||
    (mutation.locations !== undefined && !validRows<InventoryLocation>(mutation.locations, validLocation)) ||
    (mutation.categories !== undefined && !validRows<InventoryCategory>(mutation.categories, validCategory)) ||
    (mutation.items !== undefined && !validRows<InventoryItem>(mutation.items, validItem)) ||
    (mutation.purchases !== undefined && !validRows<InventoryPurchase>(mutation.purchases, validPurchase))) {
    throw invalidResponse();
  }
  return mutation;
}

export function validateInventoryTrash(trash: InventoryTrash): InventoryTrash {
  if (!trash || !validRows<InventoryLocation>(trash.locations, validLocation) || !validRows<InventoryItem>(trash.items, validItem)) {
    throw invalidResponse();
  }
  return trash;
}

export function validateInventoryActivityPage(page: InventoryActivityPage): InventoryActivityPage {
  if (!page || !validRows<InventoryActivity>(page.items, validActivity) || typeof page.hasMore !== 'boolean') {
    throw invalidResponse();
  }
  return page;
}
