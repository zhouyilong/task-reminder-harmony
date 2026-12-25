// 家庭日历与共同待办（v3.2.27）数据模型与请求协议 DTO，与主仓库 `crates/core/src/family.rs` 对齐。

export type FamilyEntryKind = 'event' | 'todo';
export type FamilyRuleFreq = 'daily' | 'weekly' | 'monthly' | 'yearly' | 'lunarYearly';
export type FamilyDeleteScope = 'one' | 'after' | 'all';
export type FamilyPhase = 'loading' | 'ready' | 'empty' | 'unsupported' | 'offlineEmpty' | 'error';

export interface FamilyRule {
  freq: FamilyRuleFreq | string;
  interval: number;
  weekdays: number[];
  until: string | null;
}

export interface FamilyPerson {
  id: string;
  userId: string | null;
  name: string;
  color: string;
  leftAt: string | null;
  seq: number;
  deletedAt: string | null;
}

export interface FamilyEntry {
  id: string;
  kind: FamilyEntryKind | string;
  title: string;
  location: string;
  note: string;
  noteRev: number;
  startDate: string | null;
  startTime: string | null;
  endDate: string | null;
  endTime: string | null;
  rule: FamilyRule | null;
  skippedDates: string[];
  people: string[];
  peopleChangedAt: string | null;
  peopleChangedBy: string | null;
  reminders: number[];
  scheduleChangedAt: string;
  seq: number;
  createdBy: string | null;
  updatedBy: string | null;
  createdAt: string;
  updatedAt: string;
  deletedAt: string | null;
}

export interface FamilyCompletion {
  entryId: string;
  occurrence: string;
  doneBy: string | null;
  doneAt: string | null;
  seq: number;
}

export interface FamilyBoardData {
  spaceId: string;
  spaceName: string;
  me: string;
  seq: number;
  people: FamilyPerson[];
  entries: FamilyEntry[];
  completions: FamilyCompletion[];
}

export interface FamilyMutation {
  seq: number;
  people: FamilyPerson[];
  entries: FamilyEntry[];
  completions: FamilyCompletion[];
}

export interface FamilyTrash {
  entries: FamilyEntry[];
}

export interface FamilyActivity {
  id: number;
  actorName: string;
  action: string;
  targetId: string | null;
  targetName: string;
  summary: string;
  createdAt: string;
}

export interface FamilyActivityPage {
  activities: FamilyActivity[];
  hasMore: boolean;
}

export interface FamilyOccurrence {
  entryId: string;
  occurrence: string;
  startDate: string;
  endDate: string;
  doneBy: string | null;
  doneAt: string | null;
  missed: boolean;
  remindAt: string[];
}

export interface FamilyOccurrencesResponse {
  seq: number;
  entries: FamilyEntry[];
  occurrences: FamilyOccurrence[];
}

export interface FamilyOccurrenceRow {
  spaceId: string;
  spaceName: string;
  entryId: string;
  occurrence: string;
  startDate: string;
  endDate: string;
  doneBy: string | null;
  doneAt: string | null;
  missed: boolean;
  remindAt: string[];
  mine: boolean;
}

export interface FamilyTodoRow {
  spaceId: string;
  spaceName: string;
  entryId: string;
  occurrence: string;
  date: string | null;
  overdue: boolean;
  mine: boolean;
}

export interface FamilyEventPayload {
  spaceId: string;
  seq: number;
}

// ---------- 请求体 ----------

export interface FamilyPersonCreateRequest {
  id: string;
  name: string;
  color?: string;
}

export interface FamilyPersonPatchRequest {
  name?: string;
  color?: string;
}

export interface FamilyEntryCreateRequest {
  id: string;
  kind: FamilyEntryKind;
  title: string;
  location: string;
  note: string;
  startDate: string | null;
  startTime: string | null;
  endDate: string | null;
  endTime: string | null;
  rule: FamilyRule | null;
  people: string[];
  reminders?: number[];
}

export interface FamilyEntryPatchRequest {
  kind?: FamilyEntryKind;
  title?: string;
  location?: string;
  note?: string;
  noteRev?: number;
  startDate?: string | null;
  startTime?: string | null;
  endDate?: string | null;
  endTime?: string | null;
  rule?: FamilyRule | null;
  people?: string[];
  reminders?: number[];
}

export interface FamilyEntrySplitRequest {
  occurrence: string;
  id: string;
  patch: FamilyEntryPatchRequest;
}

export interface FamilyEntryDeleteRequest {
  scope: FamilyDeleteScope;
  occurrence?: string;
}

export interface FamilyEntryRestoreRequest {
  occurrence?: string;
}

export interface FamilyEntryCompleteRequest {
  occurrence: string;
  done: boolean;
}

export interface FamilyNoteConflictBody {
  code: string;
  message: string;
  entry?: FamilyEntry;
}

export interface FamilyCachedBoard {
  board: FamilyBoardData;
  syncedAt: string;
}

export interface FamilyLocalReminderMeta {
  /** 本机第一次看到该家庭的时间（本地业务时间 YYYY-MM-DDTHH:MM:SS），早于此不补发。 */
  since: Record<string, string>;
}
