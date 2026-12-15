import { describe, expect, it } from '@ohos/hypium';
import {
  CALL_GIVE_UP_MS, CALL_PING_MS, CALL_RESTART_DELAY_MS, CallApiPort, CallClock, CallPeerPort, CallPhase, CallSession,
  CallSnapshot, callPhaseText, microphoneErrorText
} from '../main/ets/common/callSession';
import { ChatCall, ChatCallSession, ChatEventPayload } from '../main/ets/models/chatModels';

interface FakeTimer {
  id: number;
  at: number;
  callback: () => void;
}

class FakeClock implements CallClock {
  current = 1000;
  private nextId = 1;
  timers: FakeTimer[] = [];

  now(): number {
    return this.current;
  }

  setTimer(callback: () => void, delay: number): number {
    const id = this.nextId++;
    this.timers.push({ id: id, at: this.current + delay, callback: callback });
    return id;
  }

  clearTimer(id: number): void {
    this.timers = this.timers.filter((timer: FakeTimer): boolean => timer.id !== id);
  }

  advance(ms: number): void {
    const target = this.current + ms;
    while (true) {
      const due = this.timers.filter((timer: FakeTimer): boolean => timer.at <= target)
        .sort((left: FakeTimer, right: FakeTimer): number => left.at - right.at)[0];
      if (due === undefined) {
        break;
      }
      this.clearTimer(due.id);
      this.current = due.at;
      due.callback();
    }
    this.current = target;
  }
}

class FakePeer implements CallPeerPort {
  log: string[] = [];

  openMicrophone(): void {
    this.log.push('mic');
  }

  connect(iceServersJson: string, caller: boolean): void {
    this.log.push(`connect:${caller ? 'caller' : 'callee'}:${iceServersJson}`);
  }

  remote(kind: string, _data: string): void {
    this.log.push('remote:' + kind);
  }

  restartIce(): void {
    this.log.push('restart');
  }

  setMuted(muted: boolean): void {
    this.log.push('muted:' + muted);
  }

  close(): void {
    this.log.push('close');
  }
}

function testCall(id: string): ChatCall {
  return {
    id: id, conversationId: 'direct', callerId: 'me', callerName: '我', calleeId: 'peer', calleeName: '对方',
    state: 'ringing', ringSeconds: 45
  };
}

class FakeApi implements CallApiPort {
  log: string[] = [];
  pingResult = true;
  dialError = '';
  private dialResolve: ((session: ChatCallSession) => void) | null = null;
  deferDial = false;

  dial(): Promise<ChatCallSession> {
    this.log.push('dial');
    if (this.dialError.length > 0) {
      return Promise.reject(new Error(this.dialError));
    }
    const session: ChatCallSession = { call: testCall('call-1'), iceServers: [{ urls: ['turn:t'] }] };
    if (this.deferDial) {
      return new Promise<ChatCallSession>((resolve: (session: ChatCallSession) => void) => {
        this.dialResolve = resolve;
      });
    }
    return Promise.resolve(session);
  }

  resolveDial(): void {
    this.dialResolve?.({ call: testCall('call-1'), iceServers: [] });
  }

  accept(callId: string): Promise<ChatCallSession> {
    this.log.push('accept:' + callId);
    const session: ChatCallSession = { call: testCall(callId), iceServers: [] };
    return Promise.resolve(session);
  }

  signal(callId: string, kind: string, _data: string): Promise<void> {
    this.log.push(`signal:${callId}:${kind}`);
    return Promise.resolve();
  }

  ping(callId: string): Promise<boolean> {
    this.log.push('ping:' + callId);
    return Promise.resolve(this.pingResult);
  }

  hangUp(callId: string): Promise<void> {
    this.log.push('hangup:' + callId);
    return Promise.resolve();
  }
}

interface Harness {
  session: CallSession;
  api: FakeApi;
  peer: FakePeer;
  clock: FakeClock;
  phases: string[];
}

function harness(incoming: boolean, callId: string | null = null): Harness {
  const api = new FakeApi();
  const peer = new FakePeer();
  const clock = new FakeClock();
  const phases: string[] = [];
  const session = new CallSession(incoming, callId, api, peer, clock, (snapshot: CallSnapshot): void => {
    if (phases[phases.length - 1] !== snapshot.phase) {
      phases.push(snapshot.phase);
    }
  });
  return { session: session, api: api, peer: peer, clock: clock, phases: phases };
}

async function settle(): Promise<void> {
  for (let i = 0; i < 6; i++) {
    await Promise.resolve();
  }
}

function event(type: string, callId: string): ChatEventPayload {
  return { type: type, callId: callId };
}

export default function callSessionTest(): void {
  describe('CallSession', (): void => {
    it('dialsAfterTheMicrophoneOpensAndConnectsWhenAccepted', 0, async (): Promise<void> => {
      const h = harness(false);
      h.session.dial();
      expect(h.peer.log.join(',')).assertEqual('mic');
      expect(h.api.log.length).assertEqual(0);
      h.session.onMicrophoneReady();
      await settle();
      expect(h.session.state.phase).assertEqual(CallPhase.CALLING);
      expect(h.session.id).assertEqual('call-1');
      const early: ChatEventPayload = { type: 'call_signal', callId: 'call-1', kind: 'answer', data: '{}' };
      h.session.handleEvent(early);
      h.session.handleEvent(event('call_accepted', 'call-1'));
      expect(h.peer.log.slice(1).join(',')).assertEqual('connect:caller:[{"urls":["turn:t"]}],remote:answer');
      h.session.onLocalSignal('offer', '{"sdp":"x"}');
      await settle();
      expect(h.api.log.join(',')).assertEqual('dial,signal:call-1:offer');
      h.session.onConnectionState('connected');
      expect(h.session.state.phase).assertEqual(CallPhase.ACTIVE);
      h.clock.advance(65000);
      await settle();
      await h.session.hangUp();
      expect(h.session.state.result?.result).assertEqual('completed');
      expect(h.session.state.result?.durationSeconds).assertEqual(65);
      expect(h.api.log[h.api.log.length - 1]).assertEqual('hangup:call-1');
      expect(h.peer.log[h.peer.log.length - 1]).assertEqual('close');
      expect(h.phases.join(',')).assertEqual('calling,connecting,active,ended');
    });

    it('connectsWhenTheCalleeAnswersBeforeTheDialRequestReturns', 0, async (): Promise<void> => {
      const h = harness(false);
      h.api.deferDial = true;
      h.session.dial();
      h.session.onMicrophoneReady();
      h.session.handleEvent(event('call_accepted', 'call-1'));
      expect(h.peer.log.join(',')).assertEqual('mic');
      h.api.resolveDial();
      await settle();
      expect(h.peer.log[1]).assertEqual('connect:caller:[]');
    });

    it('cancelsTheServerCallWhenHungUpWhileDialing', 0, async (): Promise<void> => {
      const h = harness(false);
      h.api.deferDial = true;
      h.session.dial();
      h.session.onMicrophoneReady();
      await h.session.hangUp();
      expect(h.session.state.result?.result).assertEqual('cancelled');
      h.api.resolveDial();
      await settle();
      expect(h.api.log.join(',')).assertEqual('dial,hangup:call-1');
      expect(h.session.state.phase).assertEqual(CallPhase.ENDED);
    });

    it('declinesOrAcceptsAnIncomingCall', 0, async (): Promise<void> => {
      const declined = harness(true, 'in-1');
      expect(declined.session.state.phase).assertEqual(CallPhase.RINGING);
      await declined.session.hangUp();
      expect(declined.session.state.result?.result).assertEqual('declined');
      expect(declined.api.log.join(',')).assertEqual('hangup:in-1');

      const h = harness(true, 'in-2');
      h.session.handleEvent(event('call_accepted', 'in-2'));
      h.session.accept();
      expect(h.session.state.phase).assertEqual(CallPhase.CONNECTING);
      h.session.onMicrophoneReady();
      await settle();
      expect(h.api.log.join(',')).assertEqual('accept:in-2');
      expect(h.peer.log.join(',')).assertEqual('mic,connect:callee:[]');
      h.session.handleEvent(event('call_signal', 'other'));
      h.session.onConnectionState('disconnected');
      h.clock.advance(CALL_RESTART_DELAY_MS * 2);
      expect(h.peer.log.includes('restart')).assertFalse();
    });

    it('reportsMicrophoneAndDialFailures', 0, async (): Promise<void> => {
      const mic = harness(true, 'in-3');
      mic.session.accept();
      mic.session.onMicrophoneError(microphoneErrorText('NotAllowedError'));
      await settle();
      expect(mic.session.state.error).assertEqual('无法使用麦克风：请在系统设置中允许“轻醒”使用麦克风');
      expect(mic.session.state.result).assertNull();
      expect(mic.api.log.join(',')).assertEqual('hangup:in-3');

      const dial = harness(false);
      dial.api.dialError = '对方不在线，无法接通';
      dial.session.dial();
      dial.session.onMicrophoneReady();
      await settle();
      expect(dial.session.state.error).assertEqual('对方不在线，无法接通');
      expect(dial.api.log.join(',')).assertEqual('dial');
      expect(microphoneErrorText('NotFoundError')).assertEqual('没有找到麦克风');
      expect(microphoneErrorText('Other')).assertEqual('无法使用麦克风');
    });

    it('restartsIceAndGivesUpAfterALongDisconnect', 0, async (): Promise<void> => {
      const h = harness(false);
      h.session.dial();
      h.session.onMicrophoneReady();
      await settle();
      h.session.handleEvent(event('call_accepted', 'call-1'));
      h.session.onConnectionState('connected');
      h.clock.advance(10000);
      h.session.onConnectionState('disconnected');
      expect(h.session.state.phase).assertEqual(CallPhase.RECONNECTING);
      h.clock.advance(CALL_RESTART_DELAY_MS);
      expect(h.peer.log.filter((entry: string): boolean => entry === 'restart').length).assertEqual(1);
      h.clock.advance(CALL_RESTART_DELAY_MS * 2);
      expect(h.peer.log.filter((entry: string): boolean => entry === 'restart').length).assertEqual(2);
      h.session.onConnectionState('connected');
      h.clock.advance(CALL_RESTART_DELAY_MS * 4);
      expect(h.peer.log.filter((entry: string): boolean => entry === 'restart').length).assertEqual(2);
      h.session.onConnectionState('failed');
      h.clock.advance(CALL_GIVE_UP_MS);
      await settle();
      expect(h.session.state.error).assertEqual('连接中断');
      expect(h.session.state.result?.result).assertEqual('completed');
      expect(h.api.log[h.api.log.length - 1]).assertEqual('hangup:call-1');
    });

    it('endsOnServerEventsOrAMissingHeartbeat', 0, async (): Promise<void> => {
      const ended = harness(true, 'in-4');
      ended.session.handleEvent({ type: 'call_ended', callId: 'other', result: 'missed', durationSeconds: 0 });
      expect(ended.session.state.phase).assertEqual(CallPhase.RINGING);
      ended.session.handleEvent({ type: 'call_ended', callId: 'in-4', result: 'cancelled', durationSeconds: 0 });
      expect(ended.session.state.result?.result).assertEqual('cancelled');
      expect(ended.api.log.length).assertEqual(0);

      const h = harness(false);
      h.session.dial();
      h.session.onMicrophoneReady();
      await settle();
      h.clock.advance(CALL_PING_MS);
      await settle();
      expect(h.api.log.join(',')).assertEqual('dial,ping:call-1');
      h.api.pingResult = false;
      h.clock.advance(CALL_PING_MS);
      await settle();
      expect(h.session.state.phase).assertEqual(CallPhase.ENDED);
      expect(h.clock.timers.length).assertEqual(0);
    });

    it('togglesMuteAndDescribesPhases', 0, (): void => {
      const h = harness(true, 'in-5');
      h.session.toggleMute();
      expect(h.session.state.muted).assertTrue();
      h.session.toggleMute();
      expect(h.peer.log.join(',')).assertEqual('muted:true,muted:false');
      expect(callPhaseText(CallPhase.CALLING)).assertEqual('正在呼叫…');
      expect(callPhaseText(CallPhase.ACTIVE)).assertEqual('');
    });
  });
}
