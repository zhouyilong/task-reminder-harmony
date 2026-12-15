// 一对一语音通话的连接过程：取麦克风、呼叫或接听、经服务端交换 WebRTC 信令、断线恢复与挂断。
// 与桌面端 src/callSession.ts 的规则一致；WebRTC 本身在通话页（rawfile/call/call.html）里，经 CallPeerPort 驱动。
import { ChatCallRecord, ChatCallSession, ChatEventPayload, ChatIceServer } from '../models/chatModels';
import { ChatCallResult } from '../models/kinds';

// 与服务端 CALL_PING_SECONDS 一致。
export const CALL_PING_MS = 15000;
// 连接中断后多久还没自己恢复就重新协商，以及总共等多久后放弃。
export const CALL_RESTART_DELAY_MS = 3000;
export const CALL_GIVE_UP_MS = 30000;

export enum CallPhase {
  PREPARING = 'preparing',
  CALLING = 'calling',
  RINGING = 'ringing',
  CONNECTING = 'connecting',
  ACTIVE = 'active',
  RECONNECTING = 'reconnecting',
  ENDED = 'ended'
}

export interface CallApiPort {
  dial(): Promise<ChatCallSession>;
  accept(callId: string): Promise<ChatCallSession>;
  signal(callId: string, kind: string, data: string): Promise<void>;
  ping(callId: string): Promise<boolean>;
  hangUp(callId: string): Promise<void>;
}

// 通话页里的 WebRTC：结果经 CallSession 的 onMicrophone*、onLocalSignal、onConnectionState 回报。
export interface CallPeerPort {
  openMicrophone(): void;
  connect(iceServersJson: string, caller: boolean): void;
  remote(kind: string, data: string): void;
  restartIce(): void;
  setMuted(muted: boolean): void;
  close(): void;
}

export interface CallClock {
  now(): number;
  setTimer(callback: () => void, delay: number): number;
  clearTimer(id: number): void;
}

export interface CallSnapshot {
  phase: string;
  muted: boolean;
  // 音频第一次接通的时间（毫秒），还没接通时为空。
  connectedAt: number | null;
  // 结束的结果；没有建立通话就失败时只有 error。
  result: ChatCallRecord | null;
  error: string;
}

export type CallSnapshotListener = (snapshot: CallSnapshot) => void;

interface QueuedSignal {
  kind: string;
  data: string;
}

type MicrophoneAction = 'none' | 'dial' | 'accept';

export function callPhaseText(phase: string): string {
  switch (phase) {
    case CallPhase.PREPARING:
      return '正在准备…';
    case CallPhase.CALLING:
      return '正在呼叫…';
    case CallPhase.RINGING:
      return '邀请你语音通话';
    case CallPhase.CONNECTING:
      return '正在连接…';
    case CallPhase.RECONNECTING:
      return '连接中断，正在恢复…';
    case CallPhase.ENDED:
      return '通话已结束';
    default:
      return '';
  }
}

// 通话页 getUserMedia 失败时的 DOMException 名称。
export function microphoneErrorText(name: string): string {
  if (name === 'NotFoundError' || name === 'OverconstrainedError') {
    return '没有找到麦克风';
  }
  if (name === 'NotAllowedError' || name === 'SecurityError') {
    return '无法使用麦克风：请在系统设置中允许“轻醒”使用麦克风';
  }
  if (name === 'NotReadableError') {
    return '麦克风被其他应用占用';
  }
  return '无法使用麦克风';
}

export class CallSession {
  private snapshot: CallSnapshot;
  private callId: string | null;
  private readonly incoming: boolean;
  private readonly api: CallApiPort;
  private readonly peer: CallPeerPort;
  private readonly clock: CallClock;
  private readonly onChange: CallSnapshotListener;
  private readonly timers = new Map<string, number>();
  // 连接参数到手之前收到的信令。
  private queued: QueuedSignal[] = [];
  private iceServers: ChatIceServer[] | null = null;
  private acceptedEarly = false;
  private microphoneReady = false;
  private microphoneAction: MicrophoneAction = 'none';
  private connected = false;

  constructor(incoming: boolean, callId: string | null, api: CallApiPort, peer: CallPeerPort, clock: CallClock,
    onChange: CallSnapshotListener) {
    this.incoming = incoming;
    this.callId = callId;
    this.api = api;
    this.peer = peer;
    this.clock = clock;
    this.onChange = onChange;
    this.snapshot = {
      phase: incoming ? CallPhase.RINGING : CallPhase.PREPARING, muted: false, connectedAt: null, result: null,
      error: ''
    };
  }

  get state(): CallSnapshot {
    return this.snapshot;
  }

  get id(): string | null {
    return this.callId;
  }

  get isIncoming(): boolean {
    return this.incoming;
  }

  private get over(): boolean {
    return this.snapshot.phase === CallPhase.ENDED;
  }

  // 呼叫对方：先拿到麦克风再呼叫，避免对方接起来却没有声音。
  dial(): void {
    if (this.incoming || this.microphoneAction !== 'none' || this.over) {
      return;
    }
    this.microphoneAction = 'dial';
    this.peer.openMicrophone();
  }

  accept(): void {
    if (!this.incoming || this.snapshot.phase !== CallPhase.RINGING) {
      return;
    }
    this.update(CallPhase.CONNECTING);
    this.microphoneAction = 'accept';
    this.peer.openMicrophone();
  }

  onMicrophoneReady(): void {
    if (this.over) {
      this.peer.close();
      return;
    }
    if (this.microphoneReady) {
      return;
    }
    this.microphoneReady = true;
    if (this.microphoneAction === 'dial') {
      this.runDial().catch(() => {});
    } else if (this.microphoneAction === 'accept') {
      this.runAccept().catch(() => {});
    }
  }

  onMicrophoneError(message: string): void {
    this.fail(message);
  }

  onLocalSignal(kind: string, data: string): void {
    const callId = this.callId;
    if (this.over || callId === null) {
      return;
    }
    // 个别候选丢失不影响；描述丢失时由断线重试重新协商。
    this.api.signal(callId, kind, data).catch(() => {});
  }

  onConnectionState(state: string): void {
    if (this.over) {
      return;
    }
    if (state === 'connected') {
      this.cancel('give-up');
      this.cancel('restart');
      this.snapshot = this.with(CallPhase.ACTIVE);
      if (this.snapshot.connectedAt === null) {
        this.snapshot.connectedAt = this.clock.now();
      }
      this.onChange(this.snapshot);
    } else if (state === 'disconnected' || state === 'failed') {
      if (this.snapshot.connectedAt !== null) {
        this.update(CallPhase.RECONNECTING);
      }
      if (!this.timers.has('give-up')) {
        this.after('give-up', CALL_GIVE_UP_MS, () => this.giveUp());
      }
      // 只由呼叫方发起协商，双方不会同时发出 offer。
      if (!this.incoming) {
        this.scheduleRestart(state === 'failed' ? 0 : CALL_RESTART_DELAY_MS);
      }
    }
  }

  toggleMute(): void {
    if (this.over) {
      return;
    }
    const muted = !this.snapshot.muted;
    this.peer.setMuted(muted);
    this.snapshot = this.with(this.snapshot.phase);
    this.snapshot.muted = muted;
    this.onChange(this.snapshot);
  }

  // 挂断、拒绝或取消。
  async hangUp(): Promise<void> {
    if (this.over) {
      return;
    }
    const connectedAt = this.snapshot.connectedAt;
    if (connectedAt !== null) {
      this.finish(this.record(ChatCallResult.COMPLETED, this.elapsed()), '');
    } else {
      const declined = this.incoming && this.snapshot.phase === CallPhase.RINGING;
      this.finish(this.record(declined ? ChatCallResult.DECLINED : ChatCallResult.CANCELLED, 0), '');
    }
    await this.sendHangUp();
  }

  handleEvent(event: ChatEventPayload): void {
    if (this.over || (this.callId !== null && event.callId !== this.callId)) {
      return;
    }
    if (event.type === 'call_ended') {
      // 呼叫请求还没返回时不知道编号，可能是上一通的事件。
      if (this.callId !== null) {
        this.finish(this.record(event.result ?? ChatCallResult.MISSED, event.durationSeconds ?? 0), '');
      }
    } else if (event.type === 'call_accepted') {
      if (this.incoming) {
        return;
      }
      if (this.iceServers !== null) {
        this.connect();
      } else {
        this.acceptedEarly = true;
      }
    } else if (event.type === 'call_signal' && event.kind !== undefined && event.data !== undefined) {
      if (this.connected) {
        this.peer.remote(event.kind, event.data);
      } else {
        this.queued.push({ kind: event.kind, data: event.data });
      }
    }
  }

  private async runDial(): Promise<void> {
    try {
      const session = await this.api.dial();
      if (this.over) {
        // 等待呼叫结果期间已经挂断：服务端那一通也要结束。
        this.api.hangUp(session.call.id).catch(() => {});
        return;
      }
      this.callId = session.call.id;
      this.iceServers = session.iceServers;
      this.update(CallPhase.CALLING);
      this.startPing();
      // 对方在请求返回之前就接听了。
      if (this.acceptedEarly) {
        this.connect();
      }
    } catch (error) {
      this.fail((error as Error).message || '呼叫失败');
    }
  }

  private async runAccept(): Promise<void> {
    const callId = this.callId;
    if (callId === null) {
      this.fail('来电已失效');
      return;
    }
    try {
      const session = await this.api.accept(callId);
      if (this.over) {
        return;
      }
      this.iceServers = session.iceServers;
      this.startPing();
      this.connect();
    } catch (error) {
      this.fail((error as Error).message || '接听失败');
    }
  }

  private connect(): void {
    if (this.connected || this.over || !this.microphoneReady) {
      return;
    }
    this.connected = true;
    this.update(CallPhase.CONNECTING);
    this.peer.connect(JSON.stringify(this.iceServers ?? []), !this.incoming);
    this.after('give-up', CALL_GIVE_UP_MS, () => this.giveUp());
    for (const signal of this.queued.splice(0)) {
      this.peer.remote(signal.kind, signal.data);
    }
  }

  private startPing(): void {
    this.after('ping', CALL_PING_MS, () => {
      this.pingOnce().catch(() => {});
    });
  }

  private async pingOnce(): Promise<void> {
    const callId = this.callId;
    if (callId === null || this.over) {
      return;
    }
    try {
      if (!(await this.api.ping(callId)) && !this.over) {
        this.finish(this.record(ChatCallResult.COMPLETED, this.elapsed()), '');
        return;
      }
    } catch (error) {
      // 心跳偶尔失败不影响通话，服务端 60 秒没有心跳才会结束。
    }
    if (!this.over) {
      this.startPing();
    }
  }

  private scheduleRestart(delay: number): void {
    this.after('restart', delay, () => {
      this.peer.restartIce();
      // 对方可能还没恢复联网，隔一会儿再试。
      this.scheduleRestart(CALL_RESTART_DELAY_MS * 2);
    });
  }

  private giveUp(): void {
    if (this.over) {
      return;
    }
    const connected = this.snapshot.connectedAt !== null;
    this.finish(connected ? this.record(ChatCallResult.COMPLETED, this.elapsed()) : null,
      connected ? '连接中断' : '无法建立语音连接，请检查网络');
    this.sendHangUp().catch(() => {});
  }

  private fail(error: string): void {
    if (this.over) {
      return;
    }
    this.finish(null, error);
    this.sendHangUp().catch(() => {});
  }

  private async sendHangUp(): Promise<void> {
    const callId = this.callId;
    if (callId === null) {
      return;
    }
    try {
      await this.api.hangUp(callId);
    } catch (error) {
      // 服务端会在 60 秒没有心跳后自动结束这一通。
    }
  }

  private finish(result: ChatCallRecord | null, error: string): void {
    for (const id of this.timers.values()) {
      this.clock.clearTimer(id);
    }
    this.timers.clear();
    this.peer.close();
    this.snapshot = this.with(CallPhase.ENDED);
    this.snapshot.result = result;
    this.snapshot.error = error;
    this.onChange(this.snapshot);
  }

  private record(result: string, durationSeconds: number): ChatCallRecord {
    return { result: result, durationSeconds: durationSeconds };
  }

  private elapsed(): number {
    const connectedAt = this.snapshot.connectedAt;
    return connectedAt === null ? 0 : Math.max(0, Math.floor((this.clock.now() - connectedAt) / 1000));
  }

  private with(phase: string): CallSnapshot {
    return {
      phase: phase, muted: this.snapshot.muted, connectedAt: this.snapshot.connectedAt, result: this.snapshot.result,
      error: this.snapshot.error
    };
  }

  private update(phase: string): void {
    this.snapshot = this.with(phase);
    this.onChange(this.snapshot);
  }

  private after(name: string, delay: number, run: () => void): void {
    this.cancel(name);
    this.timers.set(name, this.clock.setTimer(() => {
      this.timers.delete(name);
      run();
    }, delay));
  }

  private cancel(name: string): void {
    const id = this.timers.get(name);
    if (id !== undefined) {
      this.clock.clearTimer(id);
      this.timers.delete(name);
    }
  }
}
