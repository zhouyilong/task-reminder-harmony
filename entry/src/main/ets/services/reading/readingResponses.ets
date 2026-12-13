import { isSha256Hex } from '../../common/chatFiles';
import { READING_COVER_MAX_BYTES, READING_MAX_MINUTES, READING_MAX_PAGES } from '../../common/constants';
import { isReadingDate, validateReadingPlanRange } from '../../common/readingLogic';
import {
  ReaderSnapshot, ReadingActivity, ReadingBook, ReadingCover, ReadingEventPayload, ReadingInvite, ReadingLog,
  ReadingLogPage, ReadingManager, ReadingMutation, ReadingPlan, ReadingPlanBook, ReadingReader, ReadingReaderList,
  ReadingUploadedFile, ReadingUser
} from '../../models/readingModels';
import { ApiError } from '../http/ApiClient';

function invalidResponse(): ApiError {
  return new ApiError(0, 'invalid_reading_response', '服务器返回的阅读数据无效');
}

function validVersion(value: number): boolean {
  return Number.isSafeInteger(value) && value >= 0;
}

export function validReadingId(value: string): boolean {
  return typeof value === 'string' && /^[a-zA-Z0-9-]+$/.test(value);
}

function nullableDate(value: string | null): boolean {
  return value === null || isReadingDate(value);
}

function inRange(value: number, max: number): boolean {
  return Number.isSafeInteger(value) && value > 0 && value <= max;
}

function validRows<T>(rows: T[] | null, check: (row: T | null) => boolean): boolean {
  return Array.isArray(rows) && rows.every(check);
}

function validReader(reader: ReadingReader | null): boolean {
  return !!reader && validReadingId(reader.id) && (reader.kind === 'self' || reader.kind === 'managed') &&
    typeof reader.name === 'string' && typeof reader.color === 'string' &&
    (reader.birthYear === null || Number.isSafeInteger(reader.birthYear)) &&
    (reader.selfUserId === null || validReadingId(reader.selfUserId)) && validReadingId(reader.ownerId) &&
    (reader.myRole === 'owner' || reader.myRole === 'manager') && validVersion(reader.version) &&
    nullableDate(reader.lastReadOn) && typeof reader.createdAt === 'string';
}

function validManager(manager: ReadingManager | null): boolean {
  return !!manager && validReadingId(manager.userId) && typeof manager.username === 'string' &&
    typeof manager.nickname === 'string' && (manager.role === 'owner' || manager.role === 'manager') &&
    typeof manager.joinedAt === 'string';
}

function validInvite(invite: ReadingInvite | null): boolean {
  return !!invite && validReadingId(invite.id) && (invite.kind === 'manage' || invite.kind === 'plan_for') &&
    validReadingId(invite.readerId) && typeof invite.readerName === 'string' && validReadingId(invite.fromUserId) &&
    typeof invite.fromName === 'string' && validReadingId(invite.toUserId) && typeof invite.toName === 'string' &&
    typeof invite.toUsername === 'string' && typeof invite.status === 'string' && typeof invite.createdAt === 'string' &&
    typeof invite.expiresAt === 'string';
}

function validUser(user: ReadingUser | null): boolean {
  return !!user && validReadingId(user.id) && typeof user.username === 'string' && typeof user.nickname === 'string' &&
    typeof user.manager === 'boolean' && typeof user.invited === 'boolean';
}

function validCover(cover: ReadingCover | null): boolean {
  return cover === null || (!!cover && isSha256Hex(cover.sha256) && isSha256Hex(cover.thumb));
}

// 保留服务端新增的状态、分类和周期，未知值不参与已读判定。
function validBook(book: ReadingBook | null): boolean {
  return !!book && validReadingId(book.id) && typeof book.title === 'string' && typeof book.author === 'string' &&
    (book.totalPages === null || inRange(book.totalPages, READING_MAX_PAGES)) &&
    typeof book.category === 'string' && book.category.length > 0 && typeof book.status === 'string' &&
    book.status.length > 0 && nullableDate(book.startedOn) && nullableDate(book.finishedOn) &&
    (book.rating === null || inRange(book.rating, 5)) && typeof book.review === 'string' && validCover(book.cover) &&
    validReadingId(book.createdBy) && typeof book.createdAt === 'string' && typeof book.updatedAt === 'string';
}

function validPlanBook(item: ReadingPlanBook | null): boolean {
  return !!item && validReadingId(item.bookId) && (item.due === undefined || nullableDate(item.due));
}

function validPlan(plan: ReadingPlan | null): boolean {
  return !!plan && validReadingId(plan.id) && typeof plan.title === 'string' && typeof plan.period === 'string' &&
    plan.period.length > 0 && validateReadingPlanRange(plan.startDate, plan.endDate) === null &&
    (plan.dailyMinutes === null || inRange(plan.dailyMinutes, READING_MAX_MINUTES)) &&
    (plan.weeklyDays === null || inRange(plan.weeklyDays, 7)) && validRows<ReadingPlanBook>(plan.books, validPlanBook) &&
    typeof plan.note === 'string' && validReadingId(plan.createdBy) && typeof plan.createdByName === 'string' &&
    typeof plan.createdAt === 'string' && typeof plan.updatedAt === 'string';
}

function validLog(log: ReadingLog | null): boolean {
  return !!log && validReadingId(log.id) && (log.bookId === null || validReadingId(log.bookId)) &&
    typeof log.bookTitle === 'string' && isReadingDate(log.readOn) && inRange(log.minutes, READING_MAX_MINUTES) &&
    (log.pageTo === null || inRange(log.pageTo, READING_MAX_PAGES)) && typeof log.note === 'string' &&
    typeof log.together === 'boolean' && validReadingId(log.recordedBy) && typeof log.recordedByName === 'string' &&
    typeof log.createdAt === 'string';
}

function validActivity(activity: ReadingActivity | null): boolean {
  return !!activity && validVersion(activity.id) && validReadingId(activity.actorId) &&
    typeof activity.actorName === 'string' && typeof activity.summary === 'string' && typeof activity.createdAt === 'string';
}

export function validateReadingReader(reader: ReadingReader, id?: string): ReadingReader {
  if (!validReader(reader) || (id !== undefined && reader.id !== id)) {
    throw invalidResponse();
  }
  return reader;
}

export function validateReadingReaderList(list: ReadingReaderList): ReadingReaderList {
  if (!list || !validRows<ReadingReader>(list.readers, validReader) || !validRows<ReadingInvite>(list.invites, validInvite) ||
    !validRows<ReadingInvite>(list.sent, validInvite)) {
    throw invalidResponse();
  }
  return list;
}

export function validateReadingSnapshot(snapshot: ReaderSnapshot, readerId: string): ReaderSnapshot {
  if (!snapshot || !validReader(snapshot.reader) || snapshot.reader.id !== readerId ||
    !validRows<ReadingManager>(snapshot.managers, validManager) || !validRows<ReadingInvite>(snapshot.invites, validInvite) ||
    !validRows<ReadingBook>(snapshot.books, validBook) || !validRows<ReadingPlan>(snapshot.plans, validPlan) ||
    !validRows<ReadingLog>(snapshot.logs, validLog) ||
    (snapshot.logsSince !== '' && !isReadingDate(snapshot.logsSince)) ||
    !validRows<ReadingActivity>(snapshot.activities, validActivity)) {
    throw invalidResponse();
  }
  return snapshot;
}

export function validateReadingLogPage(page: ReadingLogPage, year: number): ReadingLogPage {
  if (!page || !Number.isSafeInteger(page.year) || page.year !== year || !validRows<ReadingLog>(page.logs, validLog) ||
    !page.logs.every((log: ReadingLog): boolean => log.readOn.startsWith(year + '-'))) {
    throw invalidResponse();
  }
  return page;
}

export function validateReadingMutation(mutation: ReadingMutation): ReadingMutation {
  if (!mutation || !validVersion(mutation.version)) {
    throw invalidResponse();
  }
  return mutation;
}

export function validateReadingUsers(users: ReadingUser[]): ReadingUser[] {
  if (!validRows<ReadingUser>(users, validUser)) {
    throw invalidResponse();
  }
  return users;
}

export function validateReadingInvites(invites: ReadingInvite[]): ReadingInvite[] {
  if (!validRows<ReadingInvite>(invites, validInvite)) {
    throw invalidResponse();
  }
  return invites;
}

export function validateReadingInvite(invite: ReadingInvite): ReadingInvite {
  if (!validInvite(invite)) {
    throw invalidResponse();
  }
  return invite;
}

export function validateReadingUploadedFile(file: ReadingUploadedFile): ReadingUploadedFile {
  if (!file || !isSha256Hex(file.sha256) || !inRange(file.size, READING_COVER_MAX_BYTES) ||
    !['image/webp', 'image/jpeg', 'image/png'].includes(file.mime) || typeof file.deduplicated !== 'boolean') {
    throw invalidResponse();
  }
  return file;
}

export function parseReadingEvent(data: string): ReadingEventPayload | null {
  try {
    const event = JSON.parse(data) as ReadingEventPayload | null;
    if (!event || !validVersion(event.version)) {
      return null;
    }
    if (event.kind === 'invite') {
      return event.readerId === null ? event : null;
    }
    if (event.readerId !== null && validReadingId(event.readerId) &&
      (event.kind === 'data' || event.kind === 'managers' || event.kind === 'removed')) {
      return event;
    }
  } catch (error) {
    // 畸形帧不影响后续事件。
  }
  return null;
}
