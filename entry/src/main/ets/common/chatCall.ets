import { ChatCallRecord, ChatMessage } from '../models/chatModels';
import { ChatCallResult, ChatMessageType } from '../models/kinds';

function pad2(value: number): string {
  return value.toString().padStart(2, '0');
}

// 与服务端 format_call_duration 一致：02:05，超过一小时为 1:02:05。
export function formatCallDuration(seconds: number): string {
  const total = Number.isFinite(seconds) ? Math.max(0, Math.floor(seconds)) : 0;
  const tail = `${pad2(Math.floor((total % 3600) / 60))}:${pad2(total % 60)}`;
  return total >= 3600 ? `${Math.floor(total / 3600)}:${tail}` : tail;
}

// 按本人是不是呼叫方区分说法；没有结果（旧服务端）时显示服务端写好的正文。
export function callResultText(call: ChatCallRecord | null | undefined, outgoing: boolean, fallback: string): string {
  if (call === null || call === undefined) {
    return fallback.trim().length > 0 ? fallback.trim() : '语音通话';
  }
  switch (call.result) {
    case ChatCallResult.COMPLETED:
      return `通话时长 ${formatCallDuration(call.durationSeconds)}`;
    case ChatCallResult.DECLINED:
      return outgoing ? '对方已拒绝' : '已拒绝';
    case ChatCallResult.CANCELLED:
      return outgoing ? '已取消' : '对方已取消';
    default:
      return outgoing ? '对方无应答' : '未接听';
  }
}

// 被叫方没有接到（未接或对方先取消）才算未接来电；未知结果按未接处理，与服务端一致。
export function isUnansweredCall(call: ChatCallRecord | null | undefined): boolean {
  if (call === null || call === undefined) {
    return false;
  }
  return call.result !== ChatCallResult.COMPLETED && call.result !== ChatCallResult.DECLINED;
}

export function isMissedCallFor(message: ChatMessage, userId: string): boolean {
  return message.msgType === ChatMessageType.CALL && message.recalledAt === null &&
    message.senderId !== null && message.senderId !== userId && isUnansweredCall(message.call);
}
