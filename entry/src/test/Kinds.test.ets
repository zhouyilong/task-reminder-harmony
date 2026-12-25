import { describe, expect, it } from '@ohos/hypium';
import { maskSecret } from '../main/ets/common/logger';
import { ChatEventPayload } from '../main/ets/models/chatModels';
import {
  ChatConversationChange, ChatConversationKind, ChatMemberRole, ChatMessageType, isKnownChatConversationChange,
  isAttachmentMessageType, isExtendedRepeatMode, isKnownChatConversationKind, isKnownChatMemberRole, isKnownChatMessageType, isKnownReminderAction,
  isKnownReminderKind, isKnownRepeatMode, isKnownSyncStatusCode, isKnownTaskStatus, isKnownTaskType, isKnownThemeMode,
  parseChatConversationChange, parseChatConversationKind, parseChatMemberRole, parseChatMessageType,
  parseReminderAction, parseReminderKind, parseRepeatMode, parseSyncStatusCode, parseTaskStatus, parseTaskType,
  parseThemeMode, ReminderAction, ReminderKind, RepeatMode, RepeatModeValue, SyncStatusCode, TaskStatus, TaskType, ThemeMode
} from '../main/ets/models/kinds';
import { cloneRecurringRow, cloneTaskRow, createDefaultRecurringRow, createDefaultTaskRow,
  SyncRecurringTaskRow, SyncTaskRow } from '../main/ets/models/syncModels';

import { isKnownTimeSessionKind, parseTimeSessionKind, TimeSessionKind } from '../main/ets/models/kinds';
import { cloneTimeSessionRow, createDefaultTimeSessionRow, SyncTimeSessionRow } from '../main/ets/models/syncModels';

export default function kindsTest(): void {
  describe('Kinds', () => {
    it('recognizesTheCanonicalProtocolValues', 0, () => {
      expect(isKnownTaskStatus(TaskStatus.COMPLETED)).assertTrue();
      expect(isKnownTaskType(TaskType.RECURRING)).assertTrue();
      expect(isKnownReminderKind(ReminderKind.TASK)).assertTrue();
      expect(isKnownReminderKind(ReminderKind.FAMILY)).assertTrue();
      expect(isKnownReminderAction(ReminderAction.SNOOZED)).assertTrue();
      expect(isKnownRepeatMode(RepeatMode.CRON)).assertTrue();
      expect(isKnownChatConversationKind(ChatConversationKind.CHANNEL)).assertTrue();
      expect(isKnownChatConversationKind(ChatConversationKind.TRANSFER)).assertTrue();
      expect(isKnownChatMessageType(ChatMessageType.TEXT)).assertTrue();
      expect(isKnownChatMessageType(ChatMessageType.IMAGE)).assertTrue();
      expect(isKnownChatMessageType(ChatMessageType.FILE)).assertTrue();
      expect(isAttachmentMessageType('image')).assertTrue();
      expect(isAttachmentMessageType('file')).assertTrue();
      expect(isAttachmentMessageType('text')).assertFalse();
      expect(isKnownChatMessageType(parseChatMessageType('sticker'))).assertFalse();
      expect(isAttachmentMessageType('sticker')).assertFalse();
      expect(isKnownChatMemberRole(ChatMemberRole.OWNER)).assertTrue();
      expect(isKnownChatConversationChange(ChatConversationChange.AVATAR_CHANGED)).assertTrue();
      expect(parseChatConversationChange('avatar_changed')).assertEqual(ChatConversationChange.AVATAR_CHANGED);
      expect(isKnownChatConversationChange(ChatConversationChange.PREFERENCES)).assertTrue();
      expect(isKnownSyncStatusCode(SyncStatusCode.AUTH_REQUIRED)).assertTrue();
      expect(isKnownThemeMode(ThemeMode.SYSTEM)).assertTrue();
    });

    it('preservesFutureValuesAndLegacyRepeatAliases', 0, () => {
      expect(isKnownTaskStatus(parseTaskStatus('completed'))).assertFalse();
      expect(parseTaskType('MULTI_STEP')).assertEqual('MULTI_STEP');
      expect(parseReminderKind('EXTERNAL')).assertEqual('EXTERNAL');
      expect(parseReminderAction('MUTED')).assertEqual('MUTED');
      expect(parseRepeatMode('  biWeekly  ')).assertEqual('  biWeekly  ');
      expect(parseRepeatMode('  interval-range  ')).assertEqual(RepeatMode.INTERVAL_RANGE);
      expect(parseRepeatMode(' workday ')).assertEqual(RepeatMode.WORKDAY);
      expect(parseChatConversationKind('broadcast')).assertEqual('broadcast');
      expect(parseChatMessageType('image')).assertEqual('image');
      expect(parseChatMemberRole('moderator')).assertEqual('moderator');
      expect(parseChatConversationChange('pinned')).assertEqual('pinned');
      expect(parseSyncStatusCode('degraded')).assertEqual('degraded');
      expect(parseThemeMode('system_high_contrast')).assertEqual('system_high_contrast');
    });

    it('keepsFutureValuesAndDesktopFieldsDuringJsonRoundTrip', 0, () => {
      const task = createDefaultTaskRow('task');
      task.status = 'ARCHIVED';
      task.stickyPosX = 513.5;
      task.stickyIsOpen = true;
      task.stickyColor = 'teal';
      const taskJson = JSON.stringify(task);
      const copiedTask = cloneTaskRow(JSON.parse(taskJson) as SyncTaskRow);
      expect(copiedTask.status).assertEqual('ARCHIVED');
      expect(copiedTask.stickyPosX).assertEqual(513.5);
      expect(copiedTask.stickyIsOpen).assertTrue();
      expect(copiedTask.stickyColor).assertEqual('teal');
      expect(JSON.stringify(copiedTask)).assertEqual(taskJson);

      const row = createDefaultRecurringRow('future');
      row.repeatMode = 'BIWEEKLY';
      row.tempReplaces = row.nextTrigger;
      const rowJson = JSON.stringify(row);
      const copiedRow = cloneRecurringRow(JSON.parse(rowJson) as SyncRecurringTaskRow);
      expect(isKnownRepeatMode(copiedRow.repeatMode)).assertFalse();
      expect(JSON.stringify(copiedRow)).assertEqual(rowJson);
    });

    it('usesTheChatEventWireKeysAndMasksCredentials', 0, () => {
      const payload: ChatEventPayload = {
        type: 'conversation_read',
        conversationId: 'public-lobby',
        userId: 'u',
        lastReadMsgId: 7
      };
      expect(JSON.stringify(payload)).assertEqual(
        '{"type":"conversation_read","conversationId":"public-lobby","userId":"u","lastReadMsgId":7}');
      expect(maskSecret('test-credential')).assertEqual('********');
      expect(maskSecret('')).assertEqual('');
    });

    it('recognizesAllFourExtendedModesAndKeepsTheProtocolOpen', 0, () => {
      const modes: RepeatModeValue[] = [RepeatMode.YEARLY, RepeatMode.LUNAR_YEARLY,
        RepeatMode.EVERY_N_WEEKS, RepeatMode.EVERY_N_MONTHS];
      for (const mode of modes) {
        expect(isKnownRepeatMode(mode)).assertTrue();
        expect(isExtendedRepeatMode(mode)).assertTrue();
        expect(parseRepeatMode(mode.toLowerCase())).assertEqual(mode);
      }
      expect(isExtendedRepeatMode(RepeatMode.MONTHLY)).assertFalse();
      expect(isKnownRepeatMode('YEARLY_FUTURE')).assertFalse();
    });

    it('clonesAbsentNullAndPresentSyncColumnsVerbatim', 0, () => {
      const task = createDefaultTaskRow('task');
      const row = createDefaultRecurringRow('recurring');
      expect(cloneTaskRow(task).reminderOffsets).assertNull();
      expect(cloneRecurringRow(row).repeatOptions).assertNull();
      task.reminderOffsets = undefined;
      row.repeatOptions = undefined;
      expect(cloneTaskRow(task).reminderOffsets === undefined).assertTrue();
      expect(cloneRecurringRow(row).repeatOptions === undefined).assertTrue();
      expect(JSON.stringify(cloneTaskRow(task)).includes('reminderOffsets')).assertFalse();
      expect(JSON.stringify(cloneRecurringRow(row)).includes('repeatOptions')).assertFalse();
      task.reminderOffsets = '[60, 0]';
      row.repeatOptions = '{"future":{"keep":true}}';
      expect(cloneTaskRow(task).reminderOffsets).assertEqual(task.reminderOffsets);
      expect(cloneRecurringRow(row).repeatOptions).assertEqual(row.repeatOptions);
    });

    it('keepsUnknownTimeSessionKindsAndAllColumns', 0, (): void => {
      expect(isKnownTimeSessionKind(TimeSessionKind.POMODORO)).assertTrue();
      expect(isKnownTimeSessionKind(TimeSessionKind.STOPWATCH)).assertTrue();
      const row = createDefaultTimeSessionRow('flow', '2026-12-07T09:00:00');
      row.kind = parseTimeSessionKind('FLOW');
      row.taskId = 'task';
      row.plannedSeconds = 120;
      row.completed = false;
      const encoded = JSON.stringify(row);
      const restored = cloneTimeSessionRow(JSON.parse(encoded) as SyncTimeSessionRow);
      expect(isKnownTimeSessionKind(restored.kind)).assertFalse();
      expect(restored.kind).assertEqual('FLOW');
      expect(JSON.stringify(restored)).assertEqual(encoded);
    });
  });
}
