import { common } from '@kit.AbilityKit';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MAX_AGENT_REMINDER_SLOTS } from '../../common/constants';
import {
  buildDoneMap,
  familyRecordId,
  isCompletionDone,
  isFamilyEntryMine
} from '../../common/familyRules';
import { isChinaWorkday } from '../../common/holidays';
import { parseReviewState, REVIEW_STATE_KEY, ReviewScope, ReviewState } from '../../common/review';
import { recurringTodoDueString, recurringTodoId } from '../../common/recurringTodo';
import { isQuietTime, isRestingTime, isTodoOnTriggerRecurring } from '../../common/recurrence';
import { formatDate, formatDateTime, formatTimeHM, now } from '../../common/time';
import { AppPrefs, AppPrefsSnapshot } from '../../data/prefs/AppPrefs';
import { RecordDao } from '../../data/rdb/RecordDao';
import { RecurringDao } from '../../data/rdb/RecurringDao';
import { AgentReminderRecord, SyncMetaDao } from '../../data/rdb/SyncMetaDao';
import { TaskDao } from '../../data/rdb/TaskDao';
import { FamilyBoardData } from '../../models/familyModels';
import { ReminderAction, ReminderKind } from '../../models/kinds';
import { SyncReminderRecordRow, SyncTaskRow } from '../../models/syncModels';
import { createNotificationWantAgent } from './NotificationWantAgent';
import {
  buildFamilyReminderPlans,
  findReminderOccurrence, foregroundReminderDelay, isForegroundReminderDue, OFFWORK_REVIEW_KEY, offworkReviewPlan,
  parseFamilyReminderPlanKey, parseReminderPlanTarget,
  currentRecurringOccurrence, pendingTaskReminderCursor, projectedRecurringPlans, reminderOccurrenceKey, ReminderNotificationIds, ReminderPlan,
  reminderPlanTargetUri,
  taskReminderPlans
} from './ReminderPlanUtils';

const REMINDER_GROUP = 'taskreminder-agent';
const LOG_DOMAIN = 0x3200;
const LOG_TAG = 'ReminderScheduler';
const PERMISSION_DENIED = 201;
const NOT_SUPPORTED = 801;
const NOTIFICATION_DISABLED = 1700001;
const QUOTA_EXCEEDED = 1700002;
const REMINDER_NOT_FOUND = 1700003;
const BUNDLE_NOT_FOUND = 1700004;
const LOCAL_NOTIFICATION_DISABLED = 1600004;
const LOCAL_SLOT_DISABLED = 1600005;

export interface ReminderQuotaStatus {
  notificationEnabled: boolean;
  agentAvailable: boolean;
  scheduledCount: number;
  maxSlots: number;
  lastError: string | null;
}

export class ReminderScheduler {
  private notificationEnabled = false;
  private agentAvailable = true;
  private scheduledCount = 0;
  private lastError: string | null = null;
  private queue: Promise<void> = Promise.resolve();
  private permissionFlight: Promise<boolean> | null = null;
  private foreground = false;
  private foregroundTimer = -1;
  private foregroundPlans = new Map<string, ReminderPlan>();
  private readonly fired = new Set<string>();
  private readonly notificationIds = new ReminderNotificationIds();
  private cancelGeneration = 0;
  private lastReviewOccurrence = '';

  private readonly context: common.UIAbilityContext;
  private readonly prefs: AppPrefs;
  private readonly tasks: TaskDao;
  private readonly recurring: RecurringDao;
  private readonly records: RecordDao;
  private readonly meta: SyncMetaDao;
  private readonly onStatus: (status: ReminderQuotaStatus) => void;
  private readonly onReminderFired?: (title: string, content: string) => void;

  private readonly onReviewDue?: (scope: ReviewScope, key: string) => void;
  private readonly getFamilyBoards?: () => FamilyBoardData[];

  constructor(context: common.UIAbilityContext, prefs: AppPrefs,
    tasks: TaskDao, recurring: RecurringDao, records: RecordDao, meta: SyncMetaDao,
    onStatus: (status: ReminderQuotaStatus) => void = () => {},
    onReminderFired?: (title: string, content: string) => void,
    onReviewDue?: (scope: ReviewScope, key: string) => void,
    getFamilyBoards?: () => FamilyBoardData[]) {
    this.context = context;
    this.prefs = prefs;
    this.tasks = tasks;
    this.recurring = recurring;
    this.records = records;
    this.meta = meta;
    this.onStatus = onStatus;
    this.onReminderFired = onReminderFired;
    this.onReviewDue = onReviewDue;
    this.getFamilyBoards = getFamilyBoards;
  }

  setForeground(foreground: boolean): void {
    this.foreground = foreground;
    if (!foreground) {
      this.stopForegroundTimer();
      this.foregroundPlans.clear();
    }
  }

  getStatus(): ReminderQuotaStatus {
    return {
      notificationEnabled: this.notificationEnabled,
      agentAvailable: this.agentAvailable,
      scheduledCount: this.scheduledCount,
      maxSlots: MAX_AGENT_REMINDER_SLOTS,
      lastError: this.lastError
    };
  }

  async checkAndRequestNotification(): Promise<boolean> {
    if (this.permissionFlight !== null) {
      return this.permissionFlight;
    }
    const flight = this.requestNotification();
    this.permissionFlight = flight;
    try {
      return await flight;
    } finally {
      this.permissionFlight = null;
    }
  }

  reconcile(): Promise<ReminderQuotaStatus> {
    return this.enqueue(async (): Promise<ReminderQuotaStatus> => {
      this.lastError = null;
      try {
        this.notificationEnabled = await notificationManager.isNotificationEnabled();
      } catch (error) {
        this.notificationEnabled = false;
        this.reportNotificationError(error as BusinessError, '检查通知权限失败');

      }
      try {
        const ref = now();
        const candidates = await this.tasks.listReminderCandidates();
        for (const task of candidates) {
          await this.advanceTaskCursor(task, ref);
        }
        const plans = await this.getPlans(candidates, ref);
        if (this.foreground) {
          this.foregroundPlans = plans;
        }
        const window = this.notificationEnabled ? this.getAgentWindow(plans) : new Map<string, ReminderPlan>();
        await this.applyPlans(window);
      } catch (error) {
        this.reportError(error as BusinessError);
      } finally {
        this.scheduleForegroundTimer();
      }
      return this.emitStatus();
    });
  }

  cancelAll(): Promise<ReminderQuotaStatus> {
    this.cancelGeneration++;
    this.stopForegroundTimer();
    this.foregroundPlans.clear();
    return this.enqueue(async (): Promise<ReminderQuotaStatus> => {
      this.stopForegroundTimer();
      this.foregroundPlans.clear();
      this.lastError = null;
      try {
        await this.applyPlans(new Map<string, ReminderPlan>());
      } catch (error) {
        this.reportError(error as BusinessError);
      }
      return this.emitStatus();
    });
  }

  private async requestNotification(): Promise<boolean> {
    this.lastError = null;
    try {
      this.notificationEnabled = await notificationManager.isNotificationEnabled();
      if (!this.notificationEnabled) {
        await notificationManager.requestEnableNotification(this.context);
        this.notificationEnabled = await notificationManager.isNotificationEnabled();
      }
    } catch (error) {
      this.notificationEnabled = false;
      this.reportNotificationError(error as BusinessError, '申请通知权限失败');
    }
    this.emitStatus();
    return this.notificationEnabled;
  }

  private async advanceTaskCursor(task: SyncTaskRow, ref: Date): Promise<void> {
    const next = pendingTaskReminderCursor(task, ref);
    if (next !== null && next !== task.reminderTime) {
      await this.tasks.update(task.id, { reminderTime: next }, task);
    }
  }

  private async getPlans(tasks: SyncTaskRow[], ref: Date): Promise<Map<string, ReminderPlan>> {
    const settings = this.prefs.getSnapshot();
    const currentTime = ref.getTime();
    const plans: ReminderPlan[] = [];
    if (this.notificationEnabled) {
      for (const task of tasks) {
        for (const plan of taskReminderPlans(task)) {
          this.addPlan(plans, settings, currentTime, plan);
        }
      }
      // 排队对账可能与前台定时器同时到期；保留尚未消费的时刻并按最新规则重算。
      let from = currentTime;
      for (const pending of this.foregroundPlans.values()) {
        if (pending.key.startsWith('recurring:') && pending.date.getTime() <= currentTime) {
          from = pending.date.getTime() - 1;
          break;
        }
      }
      const boundary = from === currentTime ? ref : new Date(from);
      for (const task of await this.recurring.listReminderCandidates()) {
        for (const plan of projectedRecurringPlans(task, boundary, MAX_AGENT_REMINDER_SLOTS,
          settings.quietEnabled ? settings.quietStart : '', settings.quietEnabled ? settings.quietEnd : '')) {
          this.addPlan(plans, settings, currentTime, plan);
        }
      }
      const familyBoards = this.getFamilyBoards?.() ?? [];
      if (familyBoards.length > 0 && settings.activeUserId.length > 0) {
        const recordedIds = await this.loadFamilyRecordedIds();
        const familyBoundary = this.familyBoundaryRef(currentTime, ref);
        for (const plan of buildFamilyReminderPlans(familyBoards, settings.activeUserId,
          settings.familyMutedSpaceIds, familyBoundary, MAX_AGENT_REMINDER_SLOTS, recordedIds,
          settings.quietEnabled ? settings.quietStart : '', settings.quietEnabled ? settings.quietEnd : '')) {
          this.addPlan(plans, settings, currentTime, plan);
        }
      }
    }
    const state = parseReviewState(await this.meta.getMeta(REVIEW_STATE_KEY));
    const previous = this.foregroundPlans.get(OFFWORK_REVIEW_KEY);
    // Preserve an occurrence that became due while a reconciliation was queued.
    const review = this.foreground && previous !== undefined && previous.date.getTime() <= currentTime &&
      this.isReviewPlanCurrent(previous, settings, state, ref) && this.lastReviewOccurrence !== reminderOccurrenceKey(previous) ?
      previous : offworkReviewPlan(settings.reviewPrefs, state, ref);
    if (review !== null) {
      this.addPlan(plans, settings, currentTime, review);
    }
    plans.sort((left: ReminderPlan, right: ReminderPlan) => left.date.getTime() - right.date.getTime() ||
      left.key.localeCompare(right.key));
    const ordered = new Map<string, ReminderPlan>();
    for (const plan of plans) {
      ordered.set(plan.key, plan);
    }
    return ordered;
  }

  private getAgentWindow(plans: Map<string, ReminderPlan>): Map<string, ReminderPlan> {
    const window = new Map<string, ReminderPlan>();
    for (const plan of plans.values()) {
      if (window.size >= MAX_AGENT_REMINDER_SLOTS) {
        break;
      }
      if (plan.key !== OFFWORK_REVIEW_KEY || !this.foreground) {
        window.set(plan.key, plan);
      }
    }
    return window;
  }

  private addPlan(plans: ReminderPlan[], settings: AppPrefsSnapshot, currentTime: number, plan: ReminderPlan): void {
    if (settings.quietEnabled && isQuietTime(settings.quietStart, settings.quietEnd, plan.date)) {
      return;
    }
    // Keep a pending foreground occurrence that became due during reconciliation.
    if (plan.date.getTime() <= currentTime && this.foregroundPlans.get(plan.key)?.triggerAt !== plan.triggerAt) {
      return;
    }
    if (!this.fired.has(reminderOccurrenceKey(plan))) {
      plan.content = this.formatContent(plan.content, plan.title);
      plans.push(plan);
    }
  }

  private stopForegroundTimer(): void {
    if (this.foregroundTimer >= 0) {
      clearTimeout(this.foregroundTimer);
      this.foregroundTimer = -1;
    }
  }

  private scheduleForegroundTimer(): void {
    this.stopForegroundTimer();
    if (!this.foreground) {
      return;
    }
    for (const plan of this.foregroundPlans.values()) {
      this.foregroundTimer = setTimeout((): void => {
        this.foregroundTimer = -1;
        this.enqueue((): Promise<ReminderQuotaStatus> => this.fireDueReminders());
      }, foregroundReminderDelay(plan, now().getTime()));
      return;
    }
  }

  private async fireDueReminders(): Promise<ReminderQuotaStatus> {
    const generation = this.cancelGeneration;
    let consumed = false;
    for (const plan of this.foregroundPlans.values()) {
      if (!this.foreground || plan.date.getTime() > now().getTime()) {
        break;
      }
      this.foregroundPlans.delete(plan.key);
      consumed = true;
      try {
        if (plan.key === OFFWORK_REVIEW_KEY) {
          await this.fireOffworkReview(plan);
        } else if (this.notificationEnabled) {
          await this.fireForegroundReminder(plan);
        }
      } catch (error) {
        this.reportNotificationError(error as BusinessError, '处理前台提醒失败');
      }
    }
    if (consumed && generation === this.cancelGeneration) {
      // Rebuild from storage so the next occurrence of a recurring reminder can enter the window.
      this.reconcile().catch(() => {});
    }
    this.scheduleForegroundTimer();
    return this.emitStatus();
  }

  private isReviewPlanCurrent(plan: ReminderPlan, settings: AppPrefsSnapshot, state: ReviewState, ref: Date): boolean {
    const day = formatDate(plan.date);
    return day === formatDate(ref) && state.daily < day &&
      settings.reviewPrefs.offworkTime === formatTimeHM(plan.date) &&
      (!settings.reviewPrefs.workdaysOnly || isChinaWorkday(plan.date));
  }

  private async fireOffworkReview(plan: ReminderPlan): Promise<void> {
    const generation = this.cancelGeneration;
    const state = parseReviewState(await this.meta.getMeta(REVIEW_STATE_KEY));
    const settings = this.prefs.getSnapshot();
    const ref = now();
    if (!this.foreground || generation !== this.cancelGeneration ||
      !this.isReviewPlanCurrent(plan, settings, state, ref) ||
      plan.date.getTime() > ref.getTime() || this.lastReviewOccurrence === reminderOccurrenceKey(plan) ||
      (settings.quietEnabled && isQuietTime(settings.quietStart, settings.quietEnd, ref))) {
      return;
    }
    this.lastReviewOccurrence = reminderOccurrenceKey(plan);
    this.onReviewDue?.('day', formatDate(plan.date));
  }

  private async fireForegroundReminder(plan: ReminderPlan): Promise<void> {
    const generation = this.cancelGeneration;
    const description = await this.getCurrentDescription(plan);
    if (description === null || !this.foreground) {
      return;
    }
    let record: AgentReminderRecord | undefined;
    try {
      const records = await this.meta.listAgentReminders();
      record = records.find((item: AgentReminderRecord): boolean => item.itemKey === plan.key);
    } catch (error) {
      this.reportError(error as BusinessError);
    }
    this.notificationEnabled = await notificationManager.isNotificationEnabled();
    const current = now();
    const settings = this.prefs.getSnapshot();
    const target = parseReminderPlanTarget(plan.key);
    let recurringRow = target !== null && target.recurring ? await this.recurring.getById(target.id) : null;
    if (!this.foreground || !this.notificationEnabled || generation !== this.cancelGeneration ||
      !isForegroundReminderDue(plan, current.getTime(), this.fired) ||
      (settings.quietEnabled && isQuietTime(settings.quietStart, settings.quietEnd, current))) {
      return;
    }
    if (target !== null && target.recurring && !target.advance && recurringRow !== null &&
      plan.triggerAt !== recurringRow.tempTrigger &&
      (isRestingTime(recurringRow, current) || isRestingTime(recurringRow, plan.date))) {
      return;
    }
    this.fired.add(reminderOccurrenceKey(plan));
    plan.content = this.formatContent(description, plan.title);
    try {
      if (record !== undefined) {
        await this.cancel(record.systemReminderId);
        this.scheduledCount = Math.max(0, this.scheduledCount - 1);
        await this.meta.removeAgentReminder(plan.key);
      }
    } catch (error) {
      this.reportError(error as BusinessError);
    }
    if (generation === this.cancelGeneration) {
      let todoCreated = false;
      if (target !== null && target.recurring && !target.advance) {
        try {
          const recurring = recurringRow ?? await this.recurring.getById(target.id);
          if (recurring !== null && isTodoOnTriggerRecurring(recurring) &&
            currentRecurringOccurrence(recurring, plan) !== null &&
            this.foreground && generation === this.cancelGeneration) {
            const id = recurringTodoId(recurring.id, formatDate(plan.date));
            todoCreated = await this.tasks.createRecurringTodo(id, recurring.description, recurring.tags,
              recurringTodoDueString(plan.date)) !== null;
          }
        } catch (error) {
          this.reportNotificationError(error as BusinessError, '生成循环提醒待办失败');
        }
      }
      if (generation === this.cancelGeneration) {
        const familyTarget = parseFamilyReminderPlanKey(plan.key);
        if (familyTarget !== null && settings.activeUserId.length > 0) {
          await this.recordFamilyReminderHandled(settings.activeUserId, familyTarget.entryId,
            familyTarget.occurrence, plan.triggerAt, plan.content);
        }
      }
      if (generation !== this.cancelGeneration) {
        return;
      }
      try {
        await this.publishForeground(plan);
      } catch (error) {
        this.reportNotificationError(error as BusinessError, '发布前台通知失败');
      }
      if (this.foreground && generation === this.cancelGeneration) {
        this.onReminderFired?.(plan.title, todoCreated ? plan.content + ' · 已生成便签待办' : plan.content);
      }
      if (target !== null && !target.recurring && target.offset !== null) {
        try {
          const task = await this.tasks.getById(target.id);
          if (task !== null) {
            await this.advanceTaskCursor(task, now());
          }
        } catch (error) {
          this.reportNotificationError(error as BusinessError, '推进待办提醒时间失败');
        }
      }
    }
  }

  private async getCurrentDescription(plan: ReminderPlan): Promise<string | null> {
    const familyTarget = parseFamilyReminderPlanKey(plan.key);
    if (familyTarget !== null) {
      const settings = this.prefs.getSnapshot();
      if (settings.familyMutedSpaceIds.includes(familyTarget.spaceId) || settings.activeUserId.length === 0) {
        return null;
      }
      const boards = this.getFamilyBoards?.() ?? [];
      const board = boards.find((b: FamilyBoardData): boolean => b.spaceId === familyTarget.spaceId);
      if (board === undefined) {
        return null;
      }
      const entry = board.entries.find((e): boolean => e.id === familyTarget.entryId && e.deletedAt === null);
      if (entry === undefined || !isFamilyEntryMine(board, entry, settings.activeUserId)) {
        return null;
      }
      const doneMap = buildDoneMap(board.completions);
      if (isCompletionDone(doneMap, entry.id, familyTarget.occurrence)) {
        return null;
      }
      const recId = familyRecordId(settings.activeUserId, entry.id, familyTarget.occurrence, plan.triggerAt);
      const existingRecord = await this.records.getById(recId);
      if (existingRecord !== null) {
        return null;
      }
      const loc = entry.location.trim().length > 0 ? ` · ${entry.location.trim()}` : '';
      return (entry.title.trim() + loc).slice(0, 256);
    }
    const target = parseReminderPlanTarget(plan.key);
    if (target === null) {
      return null;
    }
    if (target.recurring) {
      const recurring = await this.recurring.getById(target.id);
      return recurring === null ? null : currentRecurringOccurrence(recurring, plan)?.content ?? null;
    }
    const task = await this.tasks.getById(target.id);
    return task === null ? null : findReminderOccurrence(taskReminderPlans(task), plan)?.content ?? null;
  }

  private familyBoundaryRef(currentTime: number, ref: Date): Date {
    let from = currentTime;
    for (const pending of this.foregroundPlans.values()) {
      if (pending.key.startsWith('family:') && pending.date.getTime() <= currentTime) {
        from = pending.date.getTime() - 1;
        break;
      }
    }
    return from === currentTime ? ref : new Date(from);
  }

  private async loadFamilyRecordedIds(): Promise<Set<string>> {
    const ids = new Set<string>();
    try {
      const all = await this.records.list(true);
      for (const row of all) {
        if (row.type === ReminderKind.FAMILY) {
          ids.add(row.id);
        }
      }
    } catch {
      // Fall back to empty set if read fails.
    }
    return ids;
  }

  private async recordFamilyReminderHandled(userId: string, entryId: string, occurrence: string,
    triggerAt: string, description: string): Promise<void> {
    try {
      const id = familyRecordId(userId, entryId, occurrence, triggerAt);
      if (await this.records.getById(id) !== null) {
        return;
      }
      const ts = formatDateTime(now());
      const row: SyncReminderRecordRow = {
        id: id,
        reminderId: entryId,
        description: description.slice(0, 256),
        type: ReminderKind.FAMILY,
        triggerTime: triggerAt,
        closeTime: ts,
        action: ReminderAction.DISMISSED,
        updatedAt: ts,
        deletedAt: null
      };
      await this.records.insert(row);
    } catch (error) {
      this.reportNotificationError(error as BusinessError, '写入家庭提醒记录失败');
    }
  }

  private formatContent(description: string, title: string): string {
    return description.trim().slice(0, 256) || title;
  }

  private async publishForeground(plan: ReminderPlan): Promise<void> {
    const generation = this.cancelGeneration;
    const id = this.notificationIds.forKey(plan.key);
    const targetUri = reminderPlanTargetUri(plan.key);
    const agent = targetUri === undefined ? undefined : await createNotificationWantAgent(this.context, targetUri, id);
    if (generation !== this.cancelGeneration) {
      return;
    }
    const request: notificationManager.NotificationRequest = {
      id: id,
      wantAgent: agent,
      appMessageId: reminderOccurrenceKey(plan),
      notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: plan.title, text: plan.content }
      }
    };
    return notificationManager.publish(request);
  }

  private async applyPlans(plans: Map<string, ReminderPlan>): Promise<void> {
    const records = await this.meta.listAgentReminders();
    const active = new Map<number, reminderAgentManager.ReminderInfo>();
    for (const reminder of await reminderAgentManager.getAllValidReminders()) {
      active.set(reminder.reminderId, reminder);
    }
    this.agentAvailable = true;
    const owned = new Set<number>();
    for (const record of records) {
      owned.add(record.systemReminderId);
    }
    for (const reminder of active.values()) {
      if (reminder.reminderReq.groupId === REMINDER_GROUP) {
        owned.add(reminder.reminderId);
      }
    }
    this.scheduledCount = Array.from(owned).filter((id: number) => active.has(id)).length;
    for (const record of records) {
      const current = active.get(record.systemReminderId);
      const plan = plans.get(record.itemKey);
      if (current !== undefined && plan !== undefined && record.triggerAt === plan.triggerAt &&
        current.reminderReq.content === plan.content && current.reminderReq.title === plan.title &&
        current.reminderReq.notificationId === this.notificationIds.forKey(plan.key) &&
        current.reminderReq.slotType === notificationManager.SlotType.SOCIAL_COMMUNICATION &&
        (current.reminderReq.wantAgent?.uri || undefined) === reminderPlanTargetUri(plan.key)) {
        plans.delete(record.itemKey);
        owned.delete(record.systemReminderId);
        continue;
      }
      if (current !== undefined) {
        await this.cancel(record.systemReminderId);
        this.scheduledCount--;
      }
      owned.delete(record.systemReminderId);
      await this.meta.removeAgentReminder(record.itemKey);
    }
    // A process exit between system publication and the map write leaves a group-tagged orphan.
    for (const id of owned) {
      await this.cancel(id);
      this.scheduledCount--;
    }
    for (const plan of plans.values()) {
      if (plan.date.getTime() > now().getTime()) {
        await this.publish(plan);
      }
    }
  }

  private async publish(plan: ReminderPlan): Promise<void> {
    const date = new Date(Math.ceil(plan.date.getTime() / 1000) * 1000);
    const dateTime: reminderAgentManager.LocalDateTime = {
      year: date.getFullYear(), month: date.getMonth() + 1, day: date.getDate(),
      hour: date.getHours(), minute: date.getMinutes(), second: date.getSeconds()
    };
    const request: reminderAgentManager.ReminderRequestCalendar = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR,
      dateTime: dateTime,
      title: plan.title,
      content: plan.content,
      groupId: REMINDER_GROUP,
      notificationId: this.notificationIds.forKey(plan.key),
      slotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
      wantAgent: {
        pkgName: this.context.abilityInfo.bundleName,
        abilityName: this.context.abilityInfo.name,
        uri: reminderPlanTargetUri(plan.key)
      },
      ringDuration: 5,
      notificationRequestProxy: { appMessageId: reminderOccurrenceKey(plan) }
    };
    const systemId = await reminderAgentManager.publishReminder(request);
    const record: AgentReminderRecord = { itemKey: plan.key, systemReminderId: systemId, triggerAt: plan.triggerAt };
    try {
      await this.meta.saveAgentReminder(record);
      this.scheduledCount++;
    } catch (error) {
      try {
        await this.cancel(systemId);
      } catch (cancelError) {
        this.reportError(cancelError as BusinessError);
      }
      throw error as Error;
    }
  }

  private async cancel(reminderId: number): Promise<void> {
    try {
      await reminderAgentManager.cancelReminder(reminderId);
    } catch (error) {
      if ((error as BusinessError).code !== REMINDER_NOT_FOUND) {
        throw error as Error;
      }
    }
  }

  private reportError(error: BusinessError): void {
    let reason: string;
    switch (error.code) {
      case NOTIFICATION_DISABLED:
        this.notificationEnabled = false;
        reason = '通知权限未开启';
        break;
      case QUOTA_EXCEEDED:
        reason = '系统代理提醒名额已满或应用尚未获批代理提醒权限';
        break;
      case PERMISSION_DENIED:
        this.agentAvailable = false;
        reason = '应用缺少系统代理提醒权限，请检查 AGC 开放能力和应用签名';
        break;
      case NOT_SUPPORTED:
        this.agentAvailable = false;
        reason = '当前设备或系统不支持代理提醒';
        break;
      case BUNDLE_NOT_FOUND:
        this.agentAvailable = false;
        reason = '系统代理提醒服务未找到应用包名';
        break;
      default:
        reason = '系统代理提醒操作失败';
    }
    this.recordError(error, reason);
  }

  private reportNotificationError(error: BusinessError, reason: string): void {
    if (error.code === LOCAL_NOTIFICATION_DISABLED) {
      this.notificationEnabled = false;
      reason = '通知权限未开启';
    } else if (error.code === LOCAL_SLOT_DISABLED) {
      reason = '系统提醒通知类别已关闭';
    }
    this.recordError(error, reason);
  }

  private recordError(error: BusinessError, reason: string): void {
    const code = error.code?.toString() ?? '未知';
    this.lastError = `${reason}（错误码 ${code}）`;
    hilog.warn(LOG_DOMAIN, LOG_TAG, '%{public}s，系统消息：%{private}s', this.lastError, error.message ?? '');
  }

  private emitStatus(): ReminderQuotaStatus {
    const status = this.getStatus();
    this.onStatus(status);
    return status;
  }

  private enqueue(operation: () => Promise<ReminderQuotaStatus>): Promise<ReminderQuotaStatus> {
    const result = this.queue.then(operation);
    this.queue = result.then(() => {}, () => {});
    return result;
  }
}
