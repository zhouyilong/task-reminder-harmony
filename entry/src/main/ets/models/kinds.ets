// 协议类型使用开放字符串，已知值通过枚举常量和 isKnown 辅助函数识别。

export enum TaskStatus {
  PENDING = 'PENDING',
  COMPLETED = 'COMPLETED'
}

export type TaskStatusValue = string;

export function isKnownTaskStatus(value: TaskStatusValue): boolean {
  return value === TaskStatus.PENDING ||
    value === TaskStatus.COMPLETED;
}

export function parseTaskStatus(value: string): TaskStatusValue {
  return value;
}

export enum TaskType {
  ONE_TIME = 'ONE_TIME',
  RECURRING = 'RECURRING'
}

export type TaskTypeValue = string;

export function isKnownTaskType(value: TaskTypeValue): boolean {
  return value === TaskType.ONE_TIME ||
    value === TaskType.RECURRING;
}

export function parseTaskType(value: string): TaskTypeValue {
  return value;
}

export enum ReminderKind {
  TASK = 'TASK',
  RECURRING = 'RECURRING',
  FAMILY = 'FAMILY'
}

export type ReminderKindValue = string;

export function isKnownReminderKind(value: ReminderKindValue): boolean {
  return value === ReminderKind.TASK ||
    value === ReminderKind.RECURRING ||
    value === ReminderKind.FAMILY;
}

export function parseReminderKind(value: string): ReminderKindValue {
  return value;
}

export enum ReminderAction {
  PENDING = 'PENDING',
  COMPLETED = 'COMPLETED',
  DISMISSED = 'DISMISSED',
  SNOOZED = 'SNOOZED'
}

export type ReminderActionValue = string;

export function isKnownReminderAction(value: ReminderActionValue): boolean {
  return value === ReminderAction.PENDING ||
    value === ReminderAction.COMPLETED ||
    value === ReminderAction.DISMISSED ||
    value === ReminderAction.SNOOZED;
}

export function parseReminderAction(value: string): ReminderActionValue {
  return value;
}

export enum RepeatMode {
  INTERVAL_RANGE = 'INTERVAL_RANGE',
  DAILY = 'DAILY',
  WEEKLY = 'WEEKLY',
  MONTHLY = 'MONTHLY',
  WORKDAY = 'WORKDAY',
  MONTHLY_LAST_DAY = 'MONTHLY_LAST_DAY',
  MONTHLY_LAST_WORKDAY = 'MONTHLY_LAST_WORKDAY',
  YEARLY = 'YEARLY',
  LUNAR_YEARLY = 'LUNAR_YEARLY',
  EVERY_N_WEEKS = 'EVERY_N_WEEKS',
  EVERY_N_MONTHS = 'EVERY_N_MONTHS',
  CRON = 'CRON'
}

export type RepeatModeValue = string;

export function isExtendedRepeatMode(value: RepeatModeValue): boolean {
  return value === RepeatMode.YEARLY || value === RepeatMode.LUNAR_YEARLY ||
    value === RepeatMode.EVERY_N_WEEKS || value === RepeatMode.EVERY_N_MONTHS;
}

export function isKnownRepeatMode(value: RepeatModeValue): boolean {
  return value === RepeatMode.INTERVAL_RANGE ||
    value === RepeatMode.DAILY ||
    value === RepeatMode.WEEKLY ||
    value === RepeatMode.MONTHLY ||
    value === RepeatMode.WORKDAY ||
    value === RepeatMode.MONTHLY_LAST_DAY ||
    value === RepeatMode.MONTHLY_LAST_WORKDAY ||
    value === RepeatMode.CRON || isExtendedRepeatMode(value);
}

export function parseRepeatMode(value: string): RepeatModeValue {
  const normalized = value.trim().toUpperCase();
  if (normalized === '' || normalized === 'INTERVAL' || normalized === 'INTERVAL-RANGE') {
    return RepeatMode.INTERVAL_RANGE;
  }
  return isKnownRepeatMode(normalized) ? normalized : value;
}

export enum ChatConversationKind {
  DIRECT = 'direct',
  GROUP = 'group',
  CHANNEL = 'channel',
  TRANSFER = 'transfer'
}

export type ChatConversationKindValue = string;

export function isKnownChatConversationKind(value: ChatConversationKindValue): boolean {
  return value === ChatConversationKind.DIRECT ||
    value === ChatConversationKind.GROUP ||
    value === ChatConversationKind.CHANNEL ||
    value === ChatConversationKind.TRANSFER;
}

export function parseChatConversationKind(value: string): ChatConversationKindValue {
  return value;
}

export enum ChatMessageType {
  TEXT = 'text',
  IMAGE = 'image',
  FILE = 'file',
  SYSTEM = 'system',
  CALL = 'call'
}

export type ChatMessageTypeValue = string;

export function isKnownChatMessageType(value: ChatMessageTypeValue): boolean {
  return value === ChatMessageType.TEXT || value === ChatMessageType.SYSTEM ||
    value === ChatMessageType.CALL || isAttachmentMessageType(value);
}

// 可以收藏、置顶的消息：文字、图片与文件。
export function isOrdinaryChatMessageType(value: ChatMessageTypeValue): boolean {
  return value === ChatMessageType.TEXT || isAttachmentMessageType(value);
}

export enum ChatCallResult {
  COMPLETED = 'completed',
  DECLINED = 'declined',
  CANCELLED = 'cancelled',
  MISSED = 'missed'
}

export type ChatCallResultValue = string;

export function isAttachmentMessageType(value: ChatMessageTypeValue): boolean {
  return value === ChatMessageType.IMAGE || value === ChatMessageType.FILE;
}

export function parseChatMessageType(value: string): ChatMessageTypeValue {
  return value;
}

export enum ChatMemberRole {
  OWNER = 'owner',
  MEMBER = 'member'
}

export type ChatMemberRoleValue = string;

export function isKnownChatMemberRole(value: ChatMemberRoleValue): boolean {
  return value === ChatMemberRole.OWNER ||
    value === ChatMemberRole.MEMBER;
}

export function parseChatMemberRole(value: string): ChatMemberRoleValue {
  return value;
}

export enum ChatConversationChange {
  CREATED = 'created',
  RENAMED = 'renamed',
  MEMBERS_CHANGED = 'members_changed',
  REMOVED = 'removed',
  DISSOLVED = 'dissolved',
  AVATAR_CHANGED = 'avatar_changed',
  PREFERENCES = 'preferences'
}

export type ChatConversationChangeValue = string;

export function isKnownChatConversationChange(value: ChatConversationChangeValue): boolean {
  return value === ChatConversationChange.CREATED ||
    value === ChatConversationChange.RENAMED ||
    value === ChatConversationChange.MEMBERS_CHANGED ||
    value === ChatConversationChange.REMOVED ||
    value === ChatConversationChange.DISSOLVED ||
    value === ChatConversationChange.AVATAR_CHANGED ||
    value === ChatConversationChange.PREFERENCES;
}

export function parseChatConversationChange(value: string): ChatConversationChangeValue {
  return value;
}

export enum SyncStatusCode {
  LOCAL = 'local',
  CONNECTED = 'connected',
  SYNCING = 'syncing',
  OFFLINE = 'offline',
  AUTH_REQUIRED = 'auth_required'
}

export type SyncStatusCodeValue = string;

export function isKnownSyncStatusCode(value: SyncStatusCodeValue): boolean {
  return value === SyncStatusCode.LOCAL ||
    value === SyncStatusCode.CONNECTED ||
    value === SyncStatusCode.SYNCING ||
    value === SyncStatusCode.OFFLINE ||
    value === SyncStatusCode.AUTH_REQUIRED;
}

export function parseSyncStatusCode(value: string): SyncStatusCodeValue {
  return value;
}

export enum ThemeMode {
  SYSTEM = 'system',
  LIGHT = 'light',
  DARK = 'dark'
}

export type ThemeModeValue = string;

export function isKnownThemeMode(value: ThemeModeValue): boolean {
  return value === ThemeMode.SYSTEM ||
    value === ThemeMode.LIGHT ||
    value === ThemeMode.DARK;
}

export function parseThemeMode(value: string): ThemeModeValue {
  return value;
}

export enum TimeSessionKind {
  POMODORO = 'POMODORO',
  STOPWATCH = 'STOPWATCH'
}

export type TimeSessionKindValue = string;

export function isKnownTimeSessionKind(value: string): boolean {
  return value === TimeSessionKind.POMODORO || value === TimeSessionKind.STOPWATCH;
}

export function parseTimeSessionKind(value: string): TimeSessionKindValue {
  return value;
}
