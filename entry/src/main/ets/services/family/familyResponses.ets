// 家庭日历响应结构校验（v3.2.27）。

import {
  FamilyActivity,
  FamilyActivityPage,
  FamilyBoardData,
  FamilyCompletion,
  FamilyEntry,
  FamilyMutation,
  FamilyNoteConflictBody,
  FamilyOccurrence,
  FamilyOccurrencesResponse,
  FamilyPerson,
  FamilyRule,
  FamilyTrash
} from '../../models/familyModels';
import { ApiError } from '../http/ApiClient';

function invalidResponse(): ApiError {
  return new ApiError(0, 'invalid_response', '家庭日历数据格式异常');
}

function isString(value: Object | null | undefined): boolean {
  return typeof value === 'string';
}

function isNullableString(value: Object | null | undefined): boolean {
  return value === null || value === undefined || typeof value === 'string';
}

function isNonNegativeInt(value: Object | null | undefined): boolean {
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0;
}

function isStringArray(value: Object | null | undefined): boolean {
  if (!Array.isArray(value)) {
    return false;
  }
  const arr = value as Object[];
  return arr.every((item: Object): boolean => typeof item === 'string');
}

function isIntArray(value: Object | null | undefined): boolean {
  if (!Array.isArray(value)) {
    return false;
  }
  const arr = value as Object[];
  return arr.every((item: Object): boolean => typeof item === 'number' && Number.isSafeInteger(item));
}

function validRule(rule: FamilyRule | null | undefined): boolean {
  if (rule === null || rule === undefined) {
    return true;
  }
  return typeof rule === 'object' && isString(rule.freq) && rule.freq.length > 0 &&
    typeof rule.interval === 'number' && Number.isSafeInteger(rule.interval) && rule.interval >= 1 &&
    isIntArray(rule.weekdays) && isNullableString(rule.until);
}

function normalizeRule(rule: FamilyRule | null | undefined): FamilyRule | null {
  if (rule === null || rule === undefined) {
    return null;
  }
  return {
    freq: rule.freq,
    interval: rule.interval,
    weekdays: rule.weekdays.slice(),
    until: rule.until ?? null
  };
}

export function validFamilyPerson(person: FamilyPerson | null | undefined): boolean {
  return person !== null && person !== undefined && typeof person === 'object' &&
    isString(person.id) && person.id.length > 0 &&
    isNullableString(person.userId) &&
    isString(person.name) &&
    isString(person.color) &&
    isNullableString(person.leftAt) &&
    isNonNegativeInt(person.seq) &&
    isNullableString(person.deletedAt);
}

function normalizePerson(p: FamilyPerson): FamilyPerson {
  return {
    id: p.id,
    userId: p.userId ?? null,
    name: p.name,
    color: p.color,
    leftAt: p.leftAt ?? null,
    seq: p.seq,
    deletedAt: p.deletedAt ?? null
  };
}

export function validFamilyEntry(entry: FamilyEntry | null | undefined): boolean {
  return entry !== null && entry !== undefined && typeof entry === 'object' &&
    isString(entry.id) && entry.id.length > 0 &&
    isString(entry.kind) && entry.kind.length > 0 &&
    isString(entry.title) &&
    isString(entry.location) &&
    isString(entry.note) &&
    isNonNegativeInt(entry.noteRev) &&
    isNullableString(entry.startDate) &&
    isNullableString(entry.startTime) &&
    isNullableString(entry.endDate) &&
    isNullableString(entry.endTime) &&
    validRule(entry.rule) &&
    isStringArray(entry.skippedDates) &&
    isStringArray(entry.people) &&
    isNullableString(entry.peopleChangedAt) &&
    isNullableString(entry.peopleChangedBy) &&
    isIntArray(entry.reminders) &&
    isString(entry.scheduleChangedAt) &&
    isNonNegativeInt(entry.seq) &&
    isNullableString(entry.createdBy) &&
    isNullableString(entry.updatedBy) &&
    isString(entry.createdAt) &&
    isString(entry.updatedAt) &&
    isNullableString(entry.deletedAt);
}

function normalizeEntry(e: FamilyEntry): FamilyEntry {
  return {
    id: e.id,
    kind: e.kind,
    title: e.title,
    location: e.location,
    note: e.note,
    noteRev: e.noteRev,
    startDate: e.startDate ?? null,
    startTime: e.startTime ?? null,
    endDate: e.endDate ?? null,
    endTime: e.endTime ?? null,
    rule: normalizeRule(e.rule),
    skippedDates: e.skippedDates.slice(),
    people: e.people.slice(),
    peopleChangedAt: e.peopleChangedAt ?? null,
    peopleChangedBy: e.peopleChangedBy ?? null,
    reminders: e.reminders.slice(),
    scheduleChangedAt: e.scheduleChangedAt,
    seq: e.seq,
    createdBy: e.createdBy ?? null,
    updatedBy: e.updatedBy ?? null,
    createdAt: e.createdAt,
    updatedAt: e.updatedAt,
    deletedAt: e.deletedAt ?? null
  };
}

export function validFamilyCompletion(comp: FamilyCompletion | null | undefined): boolean {
  return comp !== null && comp !== undefined && typeof comp === 'object' &&
    isString(comp.entryId) && comp.entryId.length > 0 &&
    isString(comp.occurrence) && comp.occurrence.length > 0 &&
    isNullableString(comp.doneBy) &&
    isNullableString(comp.doneAt) &&
    isNonNegativeInt(comp.seq);
}

function normalizeCompletion(c: FamilyCompletion): FamilyCompletion {
  return {
    entryId: c.entryId,
    occurrence: c.occurrence,
    doneBy: c.doneBy ?? null,
    doneAt: c.doneAt ?? null,
    seq: c.seq
  };
}

export function validateFamilyBoard(raw: FamilyBoardData | null | undefined): FamilyBoardData {
  if (raw === null || raw === undefined || typeof raw !== 'object' ||
    !isString(raw.spaceId) || raw.spaceId.length === 0 ||
    !isString(raw.spaceName) ||
    !isString(raw.me) ||
    !isNonNegativeInt(raw.seq) ||
    !Array.isArray(raw.people) || !raw.people.every(validFamilyPerson) ||
    !Array.isArray(raw.entries) || !raw.entries.every(validFamilyEntry) ||
    !Array.isArray(raw.completions) || !raw.completions.every(validFamilyCompletion)) {
    throw invalidResponse();
  }
  return {
    spaceId: raw.spaceId,
    spaceName: raw.spaceName,
    me: raw.me,
    seq: raw.seq,
    people: raw.people.map<FamilyPerson>(normalizePerson),
    entries: raw.entries.map<FamilyEntry>(normalizeEntry),
    completions: raw.completions.map<FamilyCompletion>(normalizeCompletion)
  };
}

export function validateFamilyMutation(raw: FamilyMutation | null | undefined): FamilyMutation {
  if (raw === null || raw === undefined || typeof raw !== 'object' ||
    !isNonNegativeInt(raw.seq)) {
    throw invalidResponse();
  }
  const people = raw.people ?? [];
  const entries = raw.entries ?? [];
  const completions = raw.completions ?? [];
  if (!Array.isArray(people) || !people.every(validFamilyPerson) ||
    !Array.isArray(entries) || !entries.every(validFamilyEntry) ||
    !Array.isArray(completions) || !completions.every(validFamilyCompletion)) {
    throw invalidResponse();
  }
  return {
    seq: raw.seq,
    people: people.map<FamilyPerson>(normalizePerson),
    entries: entries.map<FamilyEntry>(normalizeEntry),
    completions: completions.map<FamilyCompletion>(normalizeCompletion)
  };
}

export function validateFamilyTrash(raw: FamilyTrash | null | undefined): FamilyTrash {
  if (raw === null || raw === undefined || typeof raw !== 'object' ||
    !Array.isArray(raw.entries) || !raw.entries.every(validFamilyEntry)) {
    throw invalidResponse();
  }
  return {
    entries: raw.entries.map<FamilyEntry>(normalizeEntry)
  };
}

function validActivity(item: FamilyActivity | null | undefined): boolean {
  return item !== null && item !== undefined && typeof item === 'object' &&
    isNonNegativeInt(item.id) &&
    isString(item.actorName) &&
    isString(item.action) &&
    isNullableString(item.targetId) &&
    isString(item.targetName) &&
    isString(item.summary) &&
    isString(item.createdAt);
}

export function validateFamilyActivityPage(raw: FamilyActivityPage | null | undefined): FamilyActivityPage {
  if (raw === null || raw === undefined || typeof raw !== 'object' ||
    typeof raw.hasMore !== 'boolean' ||
    !Array.isArray(raw.activities) || !raw.activities.every(validActivity)) {
    throw invalidResponse();
  }
  return {
    activities: raw.activities.map<FamilyActivity>((item: FamilyActivity): FamilyActivity => ({
      id: item.id,
      actorName: item.actorName,
      action: item.action,
      targetId: item.targetId ?? null,
      targetName: item.targetName,
      summary: item.summary,
      createdAt: item.createdAt
    })),
    hasMore: raw.hasMore
  };
}

function validOccurrence(item: FamilyOccurrence | null | undefined): boolean {
  return item !== null && item !== undefined && typeof item === 'object' &&
    isString(item.entryId) && isString(item.occurrence) &&
    isString(item.startDate) && isString(item.endDate) &&
    isNullableString(item.doneBy) && isNullableString(item.doneAt) &&
    typeof item.missed === 'boolean' && isStringArray(item.remindAt);
}

export function validateFamilyOccurrences(raw: FamilyOccurrencesResponse | null | undefined): FamilyOccurrencesResponse {
  if (raw === null || raw === undefined || typeof raw !== 'object' ||
    !isNonNegativeInt(raw.seq) ||
    !Array.isArray(raw.entries) || !raw.entries.every(validFamilyEntry) ||
    !Array.isArray(raw.occurrences) || !raw.occurrences.every(validOccurrence)) {
    throw invalidResponse();
  }
  return {
    seq: raw.seq,
    entries: raw.entries.map<FamilyEntry>(normalizeEntry),
    occurrences: raw.occurrences.map<FamilyOccurrence>((item: FamilyOccurrence): FamilyOccurrence => ({
      entryId: item.entryId,
      occurrence: item.occurrence,
      startDate: item.startDate,
      endDate: item.endDate,
      doneBy: item.doneBy ?? null,
      doneAt: item.doneAt ?? null,
      missed: item.missed,
      remindAt: item.remindAt.slice()
    }))
  };
}

/** 解析 409 NOTE_CONFLICT 错误体中的最新服务端条目。 */
export function parseFamilyNoteConflict(error: ApiError): FamilyEntry | null {
  if (error.statusCode !== 409 || error.code !== 'NOTE_CONFLICT' || error.rawBody.length === 0) {
    return null;
  }
  try {
    const body = JSON.parse(error.rawBody) as FamilyNoteConflictBody | null;
    if (body !== null && validFamilyEntry(body.entry)) {
      return normalizeEntry(body.entry as FamilyEntry);
    }
  } catch {
    // Ignore malformed conflict body.
  }
  return null;
}
