import { STICKY_DEFAULT_HEIGHT, STICKY_DEFAULT_WIDTH, STICKY_DEFAULT_X, STICKY_DEFAULT_Y } from '../common/constants';
import { generateUuidV4, nowString } from '../common/time';
import { ChatFileLimits } from './chatModels';
import {
  ReminderAction, ReminderActionValue, ReminderKind, ReminderKindValue, RepeatMode, RepeatModeValue,
  TaskStatus, TaskStatusValue, TaskType, TaskTypeValue, TimeSessionKind, TimeSessionKindValue
} from './kinds';

export interface HealthResponse {
  status: string;
  version: string;
  schemaVersion: string;
  chatEnabled?: boolean;
  chatFeatures?: string[];
  chatFileLimits?: ChatFileLimits | null;
  syncFeatures?: string[];
  authFeatures?: string[];
  workbenchFeatures?: string[];
  readingFeatures?: string[];
  inventoryFeatures?: string[];
  inventoryPhotoMaxBytes?: number | null;
  familyFeatures?: string[];
}

export interface ServerTimeResponse {
  unixMillis: number;
  isoUtc: string;
}

export interface UserInfo {
  id: string;
  username: string;
  nickname: string;
  role: string;
  enabled: boolean;
  mustChangePassword: boolean;
  lastLoginAt: string | null;
  createdAt: string;
  roleKey?: string;
  roleName?: string;
  permissions?: string[];
}

export interface LoginRequest {
  username: string;
  password: string;
  deviceId: string;
  deviceName: string;
}

export interface AuthTokenResponse {
  accessToken: string;
  refreshToken: string;
  expiresInSeconds: number;
  user: UserInfo;
}

export interface RefreshRequest {
  refreshToken: string;
}

export interface LogoutRequest {
  refreshToken?: string | null;
}

export interface UpdateProfileRequest {
  nickname: string;
}

export interface ChangePasswordRequest {
  currentPassword: string;
  newPassword: string;
}

export interface SessionInfo {
  id: string;
  deviceId: string;
  deviceName: string;
  createdAt: string;
  lastUsedAt: string;
  expiresAt: string;
  isCurrent: boolean;
}

export interface QrLoginCodeRequest {
  code: string;
}

export interface QrLoginScanInfo {
  status: string;
  clientKind: string;
  deviceName: string;
  ip: string;
  userAgent: string;
  createdAt: string;
  expiresAt: string;
}

export interface QrLoginActionResponse {
  status: string;
}

export interface ApiErrorBody {
  code: string;
  message: string;
}

export interface SyncTaskRow {
  id: string;
  description: string;
  type: TaskTypeValue;
  status: TaskStatusValue;
  createdAt: string;
  completedAt: string | null;
  reminderTime: string | null;
  updatedAt: string | null;
  deletedAt: string | null;
  stickyContent: string;
  stickyPosX: number;
  stickyPosY: number;
  stickyIsOpen: boolean;
  stickyWidth: number;
  stickyHeight: number;
  tags: string;
  priority: number;
  dueAt: string | null;
  reminderOffsets?: string | null;
  isNote?: boolean | null;
  stickyColor: string;
  sortOrder: number | null;
  project: string;
  urgent: boolean;
}

export interface SyncRecurringTaskRow {
  id: string;
  description: string;
  type: TaskTypeValue;
  status: TaskStatusValue;
  createdAt: string;
  completedAt: string | null;
  intervalMinutes: number;
  lastTriggered: string | null;
  nextTrigger: string;
  isPaused: boolean;
  startTime: string | null;
  endTime: string | null;
  updatedAt: string | null;
  deletedAt: string | null;
  repeatMode: RepeatModeValue;
  scheduleTime: string | null;
  scheduleWeekday: number | null;
  scheduleDay: number | null;
  cronExpression: string | null;
  scheduleWeekdays: number | null;
  tags: string;
  endsOn: string | null;
  remainingCount: number | null;
  tempTrigger: string | null;
  tempReplaces: string | null;
  repeatOptions?: string | null;
}

export interface SyncReminderRecordRow {
  id: string;
  reminderId: string;
  description: string;
  type: ReminderKindValue;
  triggerTime: string;
  closeTime: string | null;
  action: ReminderActionValue;
  updatedAt: string | null;
  deletedAt: string | null;
}

export interface SyncTimeSessionRow {
  id: string;
  taskId: string | null;
  description: string;
  kind: TimeSessionKindValue;
  startedAt: string;
  endedAt: string;
  durationSeconds: number;
  plannedSeconds: number | null;
  completed: boolean;
  updatedAt: string | null;
  deletedAt: string | null;
}

export interface SyncChangeSet {
  tasks: SyncTaskRow[];
  recurringTasks: SyncRecurringTaskRow[];
  reminderRecords: SyncReminderRecordRow[];
  timeSessions?: SyncTimeSessionRow[];
}

export interface SyncPullResponse {
  serverSeq: number;
  hasMore: boolean;
  changes: SyncChangeSet;
}

export interface SyncPushRequest {
  deviceId: string;
  changes: SyncChangeSet;
}

export interface SyncPushResponse {
  serverSeq: number;
  accepted: number;
  rejected: number;
  serverWins: SyncChangeSet;
}

export interface SyncEventPayload {
  serverSeq: number;
  deviceId: string;
}

export function createDefaultTaskRow(id: string = generateUuidV4(), timestamp: string = nowString()): SyncTaskRow {
  return {
    id: id,
    description: '',
    type: TaskType.ONE_TIME,
    status: TaskStatus.PENDING,
    createdAt: timestamp,
    completedAt: null,
    reminderTime: null,
    updatedAt: timestamp,
    deletedAt: null,
    stickyContent: '',
    stickyPosX: STICKY_DEFAULT_X,
    stickyPosY: STICKY_DEFAULT_Y,
    stickyIsOpen: false,
    stickyWidth: STICKY_DEFAULT_WIDTH,
    stickyHeight: STICKY_DEFAULT_HEIGHT,
    tags: '',
    priority: 0,
    dueAt: null,
    reminderOffsets: null,
    isNote: null,
    stickyColor: '',
    sortOrder: null,
    project: '',
    urgent: false
  };
}

export function isTodoTask(task: SyncTaskRow): boolean {
  return task.isNote !== true;
}

export function isNoteTask(task: SyncTaskRow): boolean {
  return task.isNote === true;
}

export function createDefaultRecurringRow(id: string = generateUuidV4(),
  timestamp: string = nowString()): SyncRecurringTaskRow {
  return {
    id: id,
    description: '',
    type: TaskType.RECURRING,
    status: TaskStatus.PENDING,
    createdAt: timestamp,
    completedAt: null,
    intervalMinutes: 60,
    lastTriggered: null,
    nextTrigger: timestamp,
    isPaused: false,
    startTime: null,
    endTime: null,
    updatedAt: timestamp,
    deletedAt: null,
    repeatMode: RepeatMode.INTERVAL_RANGE,
    scheduleTime: null,
    scheduleWeekday: null,
    scheduleDay: null,
    cronExpression: null,
    scheduleWeekdays: null,
    tags: '',
    endsOn: null,
    remainingCount: null,
    tempTrigger: null,
    tempReplaces: null,
    repeatOptions: null
  };
}

export function createDefaultRecordRow(id: string = generateUuidV4(),
  reminderId: string = '', triggerTime: string = nowString()): SyncReminderRecordRow {
  return {
    id: id,
    reminderId: reminderId,
    description: '',
    type: ReminderKind.TASK,
    triggerTime: triggerTime,
    closeTime: null,
    action: ReminderAction.PENDING,
    updatedAt: triggerTime,
    deletedAt: null
  };
}

export function createEmptyChangeSet(): SyncChangeSet {
  return {
    tasks: [],
    recurringTasks: [],
    reminderRecords: []
  };
}

export function cloneTaskRow(row: SyncTaskRow): SyncTaskRow {
  return {
    id: row.id,
    description: row.description,
    type: row.type,
    status: row.status,
    createdAt: row.createdAt,
    completedAt: row.completedAt,
    reminderTime: row.reminderTime,
    updatedAt: row.updatedAt,
    deletedAt: row.deletedAt,
    stickyContent: row.stickyContent,
    stickyPosX: row.stickyPosX,
    stickyPosY: row.stickyPosY,
    stickyIsOpen: row.stickyIsOpen,
    stickyWidth: row.stickyWidth,
    stickyHeight: row.stickyHeight,
    tags: row.tags,
    priority: row.priority,
    dueAt: row.dueAt,
    reminderOffsets: row.reminderOffsets,
    isNote: row.isNote,
    stickyColor: row.stickyColor,
    sortOrder: row.sortOrder,
    project: row.project,
    urgent: row.urgent
  };
}

export function cloneRecurringRow(row: SyncRecurringTaskRow): SyncRecurringTaskRow {
  return {
    id: row.id,
    description: row.description,
    type: row.type,
    status: row.status,
    createdAt: row.createdAt,
    completedAt: row.completedAt,
    intervalMinutes: row.intervalMinutes,
    lastTriggered: row.lastTriggered,
    nextTrigger: row.nextTrigger,
    isPaused: row.isPaused,
    startTime: row.startTime,
    endTime: row.endTime,
    updatedAt: row.updatedAt,
    deletedAt: row.deletedAt,
    repeatMode: row.repeatMode,
    scheduleTime: row.scheduleTime,
    scheduleWeekday: row.scheduleWeekday,
    scheduleDay: row.scheduleDay,
    cronExpression: row.cronExpression,
    scheduleWeekdays: row.scheduleWeekdays,
    tags: row.tags,
    endsOn: row.endsOn,
    remainingCount: row.remainingCount,
    tempTrigger: row.tempTrigger,
    tempReplaces: row.tempReplaces,
    repeatOptions: row.repeatOptions
  };
}

export function createDefaultTimeSessionRow(id: string = generateUuidV4(),
  timestamp: string = nowString()): SyncTimeSessionRow {
  return {
    id: id, taskId: null, description: '', kind: TimeSessionKind.STOPWATCH,
    startedAt: timestamp, endedAt: timestamp, durationSeconds: 0, plannedSeconds: null,
    completed: true, updatedAt: timestamp, deletedAt: null
  };
}

export function cloneTimeSessionRow(row: SyncTimeSessionRow): SyncTimeSessionRow {
  return {
    id: row.id, taskId: row.taskId, description: row.description, kind: row.kind,
    startedAt: row.startedAt, endedAt: row.endedAt, durationSeconds: row.durationSeconds,
    plannedSeconds: row.plannedSeconds, completed: row.completed, updatedAt: row.updatedAt, deletedAt: row.deletedAt
  };
}
