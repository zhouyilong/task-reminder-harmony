import { parseRepeatMode, RepeatMode, RepeatModeValue } from '../models/kinds';
import { SyncRecurringTaskRow } from '../models/syncModels';
import { localDayIndex, now, parseBusinessDateTime } from './time';

export type CountdownTone = 'overdue' | 'today' | 'soon' | 'later';

export interface Countdown {
  label: string;
  tone: CountdownTone;
  days: number;
}

export const SOON_DAYS: number = 7;

const LONG_PERIOD_MODES: RepeatModeValue[] = [
  RepeatMode.MONTHLY, RepeatMode.MONTHLY_LAST_DAY, RepeatMode.MONTHLY_LAST_WORKDAY,
  RepeatMode.EVERY_N_MONTHS, RepeatMode.YEARLY, RepeatMode.LUNAR_YEARLY
];

export function daysUntil(value: string | null | undefined, ref: Date = now()): number | null {
  const day = value?.trim().slice(0, 10);
  const target = day === undefined ? null : parseBusinessDateTime(day + 'T00:00:00');
  const today = localDayIndex(ref);
  return target === null || !Number.isFinite(today) ? null : localDayIndex(target) - today;
}

export function dueCountdown(dueAt: string | null | undefined, ref: Date = now()): Countdown | null {
  const days = daysUntil(dueAt, ref);
  if (days === null) {
    return null;
  }
  if (days < 0) {
    return { label: `已逾期 ${-days} 天`, tone: 'overdue', days: days };
  }
  if (days === 0) {
    return { label: '今天到期', tone: 'today', days: days };
  }
  return { label: days === 1 ? '明天到期' : `还剩 ${days} 天`, tone: days <= SOON_DAYS ? 'soon' : 'later', days: days };
}

export function recurringCountdown(row: SyncRecurringTaskRow, ref: Date = now()): string {
  if (row.isPaused || !LONG_PERIOD_MODES.includes(parseRepeatMode(row.repeatMode))) {
    return '';
  }
  const days = daysUntil(row.nextTrigger, ref);
  if (days === null || days < 0) {
    return '';
  }
  return days === 0 ? '今天' : days === 1 ? '明天' : `${days} 天后`;
}
