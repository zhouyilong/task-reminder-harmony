export const MIN_REMINDER_NOTIFICATION_ID = 100000;
const MAX_REMINDER_NOTIFICATION_ID = 2147483646;
const REMINDER_NOTIFICATION_ID_COUNT = MAX_REMINDER_NOTIFICATION_ID - MIN_REMINDER_NOTIFICATION_ID + 1;
const MAX_FOREGROUND_DELAY_MS = 60000;

export interface ReminderPlan {
  key: string;
  triggerAt: string;
  date: Date;
  title: string;
  content: string;
}

export class ReminderNotificationIds {
  private readonly byKey = new Map<string, number>();
  private readonly used = new Set<number>();

  forKey(key: string): number {
    const existing = this.byKey.get(key);
    if (existing !== undefined) {
      return existing;
    }
    let hash = 2166136261;
    for (let index = 0; index < key.length; index++) {
      hash = Math.imul(hash ^ key.charCodeAt(index), 16777619) >>> 0;
    }
    let id = MIN_REMINDER_NOTIFICATION_ID + hash % REMINDER_NOTIFICATION_ID_COUNT;
    while (this.used.has(id)) {
      id = id === MAX_REMINDER_NOTIFICATION_ID ? MIN_REMINDER_NOTIFICATION_ID : id + 1;
    }
    this.byKey.set(key, id);
    this.used.add(id);
    return id;
  }
}

export function reminderOccurrenceKey(plan: ReminderPlan): string {
  return plan.key + '@' + plan.triggerAt;
}

export function isForegroundReminderDue(plan: ReminderPlan, currentTime: number, fired: Set<string>): boolean {
  return plan.date.getTime() <= currentTime && !fired.has(reminderOccurrenceKey(plan));
}

export function foregroundReminderDelay(plan: ReminderPlan, currentTime: number): number {
  return Math.min(MAX_FOREGROUND_DELAY_MS, Math.max(0, plan.date.getTime() - currentTime));
}
