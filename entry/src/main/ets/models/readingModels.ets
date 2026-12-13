// 阅读成长（v3.2.14）协议类型：与 `task_reminder_core::reading` 的 DTO 一一对应（camelCase）。

export type ReaderKind = 'self' | 'managed';
export type ManagerRole = 'owner' | 'manager';
export type BookStatus = 'want' | 'reading' | 'finished' | 'abandoned';
export type BookCategory =
  | 'picture'
  | 'children'
  | 'literature'
  | 'science'
  | 'history'
  | 'social'
  | 'growth'
  | 'language'
  | 'study'
  | 'other';
export type PlanPeriod = 'week' | 'month' | 'custom';
export type InviteKind = 'manage' | 'plan_for';

export interface ReadingReader {
  id: string;
  kind: ReaderKind;
  name: string;
  color: string;
  birthYear: number | null;
  selfUserId: string | null;
  ownerId: string;
  myRole: ManagerRole;
  version: number;
  lastReadOn: string | null;
  createdAt: string;
}

export interface ReadingManager {
  userId: string;
  username: string;
  nickname: string;
  role: ManagerRole;
  joinedAt: string;
}

export interface ReadingInvite {
  id: string;
  kind: InviteKind;
  readerId: string;
  readerName: string;
  fromUserId: string;
  fromName: string;
  toUserId: string;
  toName: string;
  toUsername: string;
  status: string;
  createdAt: string;
  expiresAt: string;
}

export interface ReadingReaderList {
  readers: ReadingReader[];
  invites: ReadingInvite[];
  sent: ReadingInvite[];
}

export interface ReadingUser {
  id: string;
  username: string;
  nickname: string;
  manager: boolean;
  invited: boolean;
}

export interface ReadingCover {
  sha256: string;
  thumb: string;
}

export interface ReadingBook {
  id: string;
  title: string;
  author: string;
  totalPages: number | null;
  category: BookCategory;
  status: BookStatus;
  startedOn: string | null;
  finishedOn: string | null;
  rating: number | null;
  review: string;
  cover: ReadingCover | null;
  createdBy: string;
  createdAt: string;
  updatedAt: string;
}

export interface ReadingPlanBook {
  bookId: string;
  due?: string | null;
}

export interface ReadingPlan {
  id: string;
  title: string;
  period: PlanPeriod;
  startDate: string;
  endDate: string;
  dailyMinutes: number | null;
  weeklyDays: number | null;
  books: ReadingPlanBook[];
  note: string;
  createdBy: string;
  createdByName: string;
  createdAt: string;
  updatedAt: string;
}

export interface ReadingLog {
  id: string;
  bookId: string | null;
  bookTitle: string;
  readOn: string;
  minutes: number;
  pageTo: number | null;
  note: string;
  together: boolean;
  recordedBy: string;
  recordedByName: string;
  createdAt: string;
}

export interface ReadingActivity {
  id: number;
  actorId: string;
  actorName: string;
  summary: string;
  createdAt: string;
}

export interface ReaderSnapshot {
  reader: ReadingReader;
  managers: ReadingManager[];
  invites: ReadingInvite[];
  books: ReadingBook[];
  plans: ReadingPlan[];
  logs: ReadingLog[];
  logsSince: string;
  activities: ReadingActivity[];
}

export interface ReadingLogPage {
  year: number;
  logs: ReadingLog[];
}

export interface ReadingMutation {
  version: number;
}

export type ReadingPhase = 'loading' | 'unsupported' | 'ready' | 'error';
export type ReadingEventKind = 'data' | 'managers' | 'invite' | 'removed';
export type ReadingPaceTone = 'success' | 'warning' | 'muted';
export type ReadingPlanPhase = 'upcoming' | 'active' | 'ended';

export interface ReadingEventPayload {
  readerId: string | null;
  version: number;
  kind: ReadingEventKind;
}

export interface ReadingFileLookupRequest {
  sha256: string;
  size: number;
}

export interface ReadingUploadedFile extends ReadingFileLookupRequest {
  mime: string;
  deduplicated: boolean;
}

// Patch 可空字段以 null 清除，undefined 由 JSON.stringify 省略。
export interface ReaderPatch {
  name?: string;
  color?: string;
  birthYear?: number | null;
}

export interface ReaderCreateRequest extends ReaderPatch {
  id: string;
  name: string;
}

export interface ReadingInviteRequest {
  userIds: string[];
}

export interface ReadingPlanForRequest {
  userId: string;
}

export interface BookPatch {
  title?: string;
  author?: string;
  totalPages?: number | null;
  category?: BookCategory;
  status?: BookStatus;
  startedOn?: string | null;
  finishedOn?: string | null;
  rating?: number | null;
  review?: string;
  cover?: ReadingCover | null;
}

export interface BookCreateRequest extends BookPatch {
  id: string;
  title: string;
}

export interface PlanPatch {
  title?: string;
  period?: PlanPeriod;
  startDate?: string;
  endDate?: string;
  dailyMinutes?: number | null;
  weeklyDays?: number | null;
  books?: ReadingPlanBook[];
  note?: string;
}

export interface PlanCreateRequest extends PlanPatch {
  id: string;
  title: string;
  period: PlanPeriod;
  startDate: string;
  endDate: string;
}

export interface LogPatch {
  bookId?: string | null;
  readOn?: string;
  minutes?: number;
  pageTo?: number | null;
  note?: string;
  together?: boolean;
}

export interface LogCreateRequest extends LogPatch {
  id: string;
  readOn: string;
  minutes: number;
  finishBook?: boolean;
}

export interface ReadingDailyReminderRequest {
  description: string;
  time: string;
  workdayOnly: boolean;
  endsOn: string | null;
}

export interface ReadingDateRange {
  start: string;
  end: string;
}

export interface ReadingStreak {
  days: number;
  readToday: boolean;
}

export interface ReadingMonthStats {
  month: number;
  minutes: number;
  days: number;
}

export interface ReadingYearStats {
  months: ReadingMonthStats[];
  minutes: number;
  days: number;
  finished: ReadingBook[];
}

export interface ReadingPlanTemplate {
  key: string;
  label: string;
  hint: string;
  period: PlanPeriod;
  dailyMinutes: number | null;
  weeklyDays: number | null;
  /** 自定义周期的天数。 */
  days?: number;
  title?: string;
}

export interface ReadingCalendarCell {
  date: string;
  day: number;
  inMonth: boolean;
  minutes: number;
  level: number;
}

export interface ReadingPlanProgress {
  phase: ReadingPlanPhase;
  totalDays: number;
  /** 已经过去的天数（不含今天；结束后等于总天数）。 */
  pastDays: number;
  /** 剩余天数（含今天）。 */
  remainingDays: number;
  /** 还有几天开始（未开始时）。 */
  startsIn: number;
  minutes: number;
  /** 整个周期的分钟目标（每日目标 × 天数），没有每日目标时为空。 */
  targetMinutes: number | null;
  readDays: number;
  /** 应读天数：设了每周天数时按周折算，否则只设每日时长时为每天。 */
  targetDays: number | null;
  booksDone: number;
  booksTotal: number;
  /** 落后几天（按分钟与天数折算，取较大者）。 */
  behindDays: number;
  /** 落后几本（按时间占比与每本的目标日期）。 */
  behindBooks: number;
  /** 超前几天（按分钟折算）。 */
  aheadDays: number;
  /** 结束时各项目标都已达成。 */
  achieved: boolean;
}

export interface ReadingTimerResult {
  readerId: string;
  bookId: string;
  minutes: number;
}
