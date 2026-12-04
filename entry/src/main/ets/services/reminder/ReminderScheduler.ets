import { common } from '@kit.AbilityKit';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { MAX_AGENT_REMINDER_SLOTS } from '../../common/constants';
import { Logger } from '../../common/logger';
import { effectiveRecurringTrigger, isQuietTime } from '../../common/recurrence';
import { now, parseBusinessDateTime } from '../../common/time';
import { AppPrefs, AppPrefsSnapshot } from '../../data/prefs/AppPrefs';
import { RecurringDao } from '../../data/rdb/RecurringDao';
import { AgentReminderRecord, SyncMetaDao } from '../../data/rdb/SyncMetaDao';
import { TaskDao } from '../../data/rdb/TaskDao';

const REMINDER_GROUP = 'taskreminder-agent';
const PERMISSION_DENIED = 201;
const NOT_SUPPORTED = 801;
const NOTIFICATION_DISABLED = 1700001;
const QUOTA_EXCEEDED = 1700002;
const REMINDER_NOT_FOUND = 1700003;
const BUNDLE_NOT_FOUND = 1700004;

export interface ReminderQuotaStatus {
  notificationEnabled: boolean;
  agentAvailable: boolean;
  scheduledCount: number;
  maxSlots: number;
  lastError: string | null;
}

interface ReminderPlan {
  key: string;
  triggerAt: string;
  date: Date;
  title: string;
  content: string;
}

export class ReminderScheduler {
  private notificationEnabled = false;
  private agentAvailable = true;
  private scheduledCount = 0;
  private lastError: string | null = null;
  private queue: Promise<void> = Promise.resolve();
  private permissionFlight: Promise<boolean> | null = null;

  private readonly context: common.UIAbilityContext;
  private readonly prefs: AppPrefs;
  private readonly tasks: TaskDao;
  private readonly recurring: RecurringDao;
  private readonly meta: SyncMetaDao;
  private readonly onStatus: (status: ReminderQuotaStatus) => void;

  constructor(context: common.UIAbilityContext, prefs: AppPrefs,
    tasks: TaskDao, recurring: RecurringDao, meta: SyncMetaDao,
    onStatus: (status: ReminderQuotaStatus) => void = () => {}) {
    this.context = context;
    this.prefs = prefs;
    this.tasks = tasks;
    this.recurring = recurring;
    this.meta = meta;
    this.onStatus = onStatus;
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
        const plans = this.notificationEnabled ? await this.getPlans() : new Map<string, ReminderPlan>();
        await this.applyPlans(plans);
      } catch (error) {
        this.reportError(error as BusinessError);
      }
      return this.emitStatus();
    });
  }

  cancelAll(): Promise<ReminderQuotaStatus> {
    return this.enqueue(async (): Promise<ReminderQuotaStatus> => {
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
      this.lastError = '通知权限未开启';
    }
    this.emitStatus();
    return this.notificationEnabled;
  }

  private async getPlans(): Promise<Map<string, ReminderPlan>> {
    const settings = this.prefs.getSnapshot();
    const currentTime = now().getTime();
    const plans: ReminderPlan[] = [];
    for (const task of await this.tasks.listReminderCandidates()) {
      this.addPlan(plans, settings, currentTime, 'task:' + task.id, task.reminderTime, '待办提醒', task.description);
    }
    for (const task of await this.recurring.listReminderCandidates()) {
      this.addPlan(plans, settings, currentTime, 'recurring:' + task.id, effectiveRecurringTrigger(task),
        '循环提醒', task.description);
    }
    plans.sort((left: ReminderPlan, right: ReminderPlan) => left.date.getTime() - right.date.getTime() ||
      left.key.localeCompare(right.key));
    const window = new Map<string, ReminderPlan>();
    for (const plan of plans.slice(0, MAX_AGENT_REMINDER_SLOTS)) {
      window.set(plan.key, plan);
    }
    return window;
  }

  private addPlan(plans: ReminderPlan[], settings: AppPrefsSnapshot, currentTime: number, key: string,
    triggerAt: string | null, title: string, content: string): void {
    const date = parseBusinessDateTime(triggerAt);
    if (triggerAt === null || date === null || date.getTime() <= currentTime ||
      (settings.quietEnabled && isQuietTime(settings.quietStart, settings.quietEnd, date))) {
      return;
    }
    const plan: ReminderPlan = {
      key: key, triggerAt: triggerAt, date: new Date(Math.ceil(date.getTime() / 1000) * 1000),
      title: title, content: content.trim().slice(0, 256) || title
    };
    plans.push(plan);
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
        current.reminderReq.content === plan.content && current.reminderReq.title === plan.title) {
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
    const dateTime: reminderAgentManager.LocalDateTime = {
      year: plan.date.getFullYear(), month: plan.date.getMonth() + 1, day: plan.date.getDate(),
      hour: plan.date.getHours(), minute: plan.date.getMinutes(), second: plan.date.getSeconds()
    };
    const request: reminderAgentManager.ReminderRequestCalendar = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR,
      dateTime: dateTime,
      title: plan.title,
      content: plan.content,
      groupId: REMINDER_GROUP,
      slotType: notificationManager.SlotType.SERVICE_INFORMATION
    };
    const systemId = await reminderAgentManager.publishReminder(request);
    const record: AgentReminderRecord = { itemKey: plan.key, systemReminderId: systemId, triggerAt: plan.triggerAt };
    try {
      await this.meta.saveAgentReminder(record);
      this.scheduledCount++;
    } catch (error) {
      await this.cancel(systemId);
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
    switch (error.code) {
      case NOTIFICATION_DISABLED:
        this.notificationEnabled = false;
        this.lastError = '通知权限未开启（1700001）';
        break;
      case QUOTA_EXCEEDED:
        this.lastError = '系统代理提醒名额已满（1700002）';
        break;
      case PERMISSION_DENIED:
      case NOT_SUPPORTED:
      case BUNDLE_NOT_FOUND:
        this.agentAvailable = false;
        this.lastError = '系统代理提醒能力不可用';
        break;
      default:
        this.lastError = '代理提醒对账失败';
    }
    Logger.warn('ReminderScheduler', this.lastError);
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
