import { abilityAccessCtrl, common, Permissions, Want, wantAgent } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { AppStorageV2 } from '@kit.ArkUI';
import { audio } from '@kit.AudioKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import {
  CallApiPort, CallClock, CallPhase, CallSession, CallSnapshot, microphoneErrorText
} from '../common/callSession';
import { Logger } from '../common/logger';
import { ChatCall, ChatCallRecord, ChatCallSession, ChatEventPayload } from '../models/chatModels';
import { AppRuntime } from '../services/AppRuntime';
import { CallRingMode, CallWebBridge } from '../services/call/CallWebBridge';

const STORE_KEY = 'TaskReminderCallStore';
const MICROPHONE_PERMISSION: Permissions = 'ohos.permission.MICROPHONE';
// 结束后界面再停留一会儿，看清结果；出错时多留一会儿。
const CLOSE_DELAY_MS = 1600;
const ERROR_CLOSE_DELAY_MS = 4000;
// 服务端 45 秒算未接；本机多等几秒，没收到结束事件也收起来电界面。
const RING_GRACE_MS = 5000;

// 由 AppStore 注入，避免两个状态容器互相引用。
export interface CallStoreHost {
  currentUserId: () => string;
  // 来电是否响铃：会话免打扰或勿扰时段只弹界面。
  shouldRing: (muted: boolean) => boolean;
  showToast: (message: string) => void;
}

export interface OutgoingCallTarget {
  conversationId: string;
  peerName: string;
  peerAvatar: string | null;
}

class CallServerApi implements CallApiPort {
  private readonly conversationId: string;

  constructor(conversationId: string) {
    this.conversationId = conversationId;
  }

  dial(): Promise<ChatCallSession> {
    return AppRuntime.getInstance().getChatService().startCall(this.conversationId);
  }

  accept(callId: string): Promise<ChatCallSession> {
    return AppRuntime.getInstance().getChatService().acceptCall(callId);
  }

  signal(callId: string, kind: string, data: string): Promise<void> {
    return AppRuntime.getInstance().getChatService().signalCall(callId, kind, data);
  }

  ping(callId: string): Promise<boolean> {
    return AppRuntime.getInstance().getChatService().pingCall(callId);
  }

  hangUp(callId: string): Promise<void> {
    return AppRuntime.getInstance().getChatService().hangUpCall(callId);
  }
}

class SystemCallClock implements CallClock {
  now(): number {
    return Date.now();
  }

  setTimer(callback: () => void, delay: number): number {
    return setTimeout(callback, delay);
  }

  clearTimer(id: number): void {
    clearTimeout(id);
  }
}

@ObservedV2
export class CallStore {
  @Trace visible: boolean = false;
  @Trace bridge: CallWebBridge | null = null;
  @Trace phase: string = CallPhase.ENDED;
  @Trace incoming: boolean = false;
  @Trace muted: boolean = false;
  @Trace speaker: boolean = false;
  @Trace peerName: string = '';
  @Trace peerAvatar: string | null = null;
  @Trace connectedAt: number | null = null;
  @Trace result: ChatCallRecord | null = null;
  @Trace error: string = '';
  // 每秒递增，界面据此刷新通话时长。
  @Trace tick: number = 0;

  private context: common.UIAbilityContext | null = null;
  private host: CallStoreHost | null = null;
  private session: CallSession | null = null;
  private conversationId: string = '';
  private ringMuted: boolean = false;
  private closeTimer: number = -1;
  private ringTimer: number = -1;
  private tickTimer: number = -1;
  private resourcesActive: boolean = false;
  private audioSession: audio.AudioSessionManager | null = null;
  private avCallSession: avSession.AVSession | null = null;
  private backgroundRunning: boolean = false;

  static obtain(): CallStore {
    return AppStorageV2.connect(CallStore, STORE_KEY, (): CallStore => new CallStore()) ?? new CallStore();
  }

  init(context: common.UIAbilityContext, host: CallStoreHost): void {
    this.context = context;
    this.host = host;
  }

  get busy(): boolean {
    return this.session !== null && this.session.state.phase !== CallPhase.ENDED;
  }

  isConversationInCall(conversationId: string): boolean {
    return this.busy && this.conversationId === conversationId;
  }

  async startOutgoing(target: OutgoingCallTarget): Promise<void> {
    if (this.busy) {
      this.toast('正在通话中');
      return;
    }
    if (!(await this.ensureMicrophonePermission())) {
      this.toast('需要麦克风权限才能语音通话');
      return;
    }
    if (this.busy) {
      return;
    }
    const session = this.open(false, null, target.conversationId, target.peerName, target.peerAvatar);
    this.startResources().catch(() => {});
    session.dial();
  }

  async accept(): Promise<void> {
    const session = this.session;
    if (session === null || !session.isIncoming || session.state.phase !== CallPhase.RINGING) {
      return;
    }
    this.bridge?.ring('none');
    this.clearTimer('ring');
    const granted = await this.ensureMicrophonePermission();
    if (session !== this.session || session.state.phase !== CallPhase.RINGING) {
      return;
    }
    session.accept();
    if (!granted) {
      session.onMicrophoneError(microphoneErrorText('NotAllowedError'));
      return;
    }
    this.startResources().catch(() => {});
  }

  hangUp(): void {
    this.session?.hangUp().catch(() => {});
  }

  toggleMute(): void {
    this.session?.toggleMute();
  }

  toggleSpeaker(): void {
    this.speaker = !this.speaker;
    this.applyOutputDevice().catch(() => {});
  }

  // 结束后的结果界面可以直接关掉。
  dismiss(): void {
    if (!this.busy) {
      this.close();
    }
  }

  handleEvent(event: ChatEventPayload): void {
    if (event.type === 'call_incoming') {
      if (event.call !== undefined) {
        this.onIncoming(event.call, event.muted === true);
      }
      return;
    }
    const session = this.session;
    if (session === null) {
      return;
    }
    if (event.type === 'call_accepted' && session.isIncoming && session.id === event.callId &&
      session.state.phase === CallPhase.RINGING) {
      // 被叫在别的设备上接听了，本机停止响铃，不要挂断。
      this.endLocally('已在其他设备接听');
      return;
    }
    session.handleEvent(event);
  }

  // 刚连上事件流时补取正在呼叫本人的来电（应用在后台时收不到 call_incoming）。
  async checkRinging(): Promise<void> {
    if (this.busy || this.host === null) {
      return;
    }
    try {
      const call = await AppRuntime.getInstance().getChatService().ringingCall();
      if (call !== null && !this.busy) {
        this.onIncoming(call, false);
      }
    } catch (error) {
      Logger.warn('CallStore', '补取来电失败');
    }
  }

  // 退出登录或切换账号：挂断并收起。
  reset(): void {
    if (this.busy) {
      this.session?.hangUp().catch(() => {});
    }
    this.close();
  }

  private onIncoming(call: ChatCall, muted: boolean): void {
    const host = this.host;
    if (host === null || this.busy || call.calleeId !== host.currentUserId()) {
      return;
    }
    this.ringMuted = !host.shouldRing(muted);
    this.open(true, call.id, call.conversationId, call.callerName, call.callerAvatar ?? null);
    const ringMs = Math.max(1, call.ringSeconds) * 1000 + RING_GRACE_MS;
    this.setTimer('ring', ringMs, () => {
      if (this.session !== null && this.session.state.phase === CallPhase.RINGING) {
        this.endLocally('对方已取消');
      }
    });
  }

  private open(incoming: boolean, callId: string | null, conversationId: string, peerName: string,
    peerAvatar: string | null): CallSession {
    this.clearTimer('close');
    const bridge = new CallWebBridge({
      onMicrophoneReady: () => this.session?.onMicrophoneReady(),
      onMicrophoneError: (name: string) => this.session?.onMicrophoneError(microphoneErrorText(name)),
      onSignal: (kind: string, data: string) => this.session?.onLocalSignal(kind, data),
      onConnectionState: (state: string) => this.session?.onConnectionState(state)
    });
    const session = new CallSession(incoming, callId, new CallServerApi(conversationId), bridge,
      new SystemCallClock(), (snapshot: CallSnapshot): void => {
        if (this.session === session) {
          this.apply(snapshot);
        }
      });
    this.session = session;
    this.bridge = bridge;
    this.conversationId = conversationId;
    this.incoming = incoming;
    this.peerName = peerName;
    this.peerAvatar = peerAvatar;
    this.speaker = false;
    this.visible = true;
    this.apply(session.state);
    return session;
  }

  private apply(snapshot: CallSnapshot): void {
    const before = this.phase;
    this.phase = snapshot.phase;
    this.muted = snapshot.muted;
    this.connectedAt = snapshot.connectedAt;
    this.result = snapshot.result;
    this.error = snapshot.error;
    if (before === snapshot.phase) {
      return;
    }
    this.bridge?.ring(this.ringModeFor(snapshot.phase));
    if (snapshot.phase === CallPhase.ACTIVE) {
      this.startTick();
    }
    if (snapshot.phase === CallPhase.ENDED) {
      this.clearTimer('ring');
      this.clearTimer('tick');
      this.stopResources().catch(() => {});
      this.setTimer('close', snapshot.error.length > 0 ? ERROR_CLOSE_DELAY_MS : CLOSE_DELAY_MS, () => this.close());
    }
  }

  private ringModeFor(phase: string): CallRingMode {
    if (phase === CallPhase.RINGING) {
      return this.ringMuted ? 'none' : 'incoming';
    }
    return phase === CallPhase.CALLING ? 'outgoing' : 'none';
  }

  private endLocally(message: string): void {
    this.bridge?.close();
    this.session = null;
    this.phase = CallPhase.ENDED;
    this.error = '';
    this.result = null;
    this.clearTimer('ring');
    this.stopResources().catch(() => {});
    this.toast(message);
    this.close();
  }

  private close(): void {
    this.clearTimer('close');
    this.clearTimer('ring');
    this.clearTimer('tick');
    this.visible = false;
    this.bridge = null;
    if (this.session !== null && this.session.state.phase === CallPhase.ENDED) {
      this.session = null;
    }
  }

  private startTick(): void {
    this.clearTimer('tick');
    this.tickTimer = setInterval(() => {
      this.tick++;
    }, 1000);
  }

  private setTimer(name: string, delay: number, run: () => void): void {
    this.clearTimer(name);
    const id = setTimeout(run, delay);
    if (name === 'close') {
      this.closeTimer = id;
    } else if (name === 'ring') {
      this.ringTimer = id;
    }
  }

  private clearTimer(name: string): void {
    if (name === 'close' && this.closeTimer >= 0) {
      clearTimeout(this.closeTimer);
      this.closeTimer = -1;
    } else if (name === 'ring' && this.ringTimer >= 0) {
      clearTimeout(this.ringTimer);
      this.ringTimer = -1;
    } else if (name === 'tick' && this.tickTimer >= 0) {
      clearInterval(this.tickTimer);
      this.tickTimer = -1;
    }
  }

  private toast(message: string): void {
    this.host?.showToast(message);
  }

  private async ensureMicrophonePermission(): Promise<boolean> {
    const context = this.context;
    if (context === null) {
      return false;
    }
    try {
      const manager = abilityAccessCtrl.createAtManager();
      const result = await manager.requestPermissionsFromUser(context, [MICROPHONE_PERMISSION]);
      if (result.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
        return true;
      }
      // 之前拒绝过时系统不再弹窗，改为拉起设置弹窗。
      if (result.dialogShownResults !== undefined && result.dialogShownResults[0] === false) {
        const states = await manager.requestPermissionOnSetting(context, [MICROPHONE_PERMISSION]);
        return states[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
      }
    } catch (error) {
      Logger.warn('CallStore', '申请麦克风权限失败');
    }
    return false;
  }

  // 通话期间：音频会话设为通话场景（才能切换听筒与扬声器）、接入通话类播控会话并申请 VoIP 长时任务，
  // 切到后台或锁屏时通话不被挂起、不被静音。任何一项失败都不影响前台通话。
  private async startResources(): Promise<void> {
    const context = this.context;
    if (context === null || this.resourcesActive) {
      return;
    }
    this.resourcesActive = true;
    try {
      const manager = audio.getAudioManager().getSessionManager();
      manager.setAudioSessionScene(audio.AudioSessionScene.AUDIO_SESSION_SCENE_VOICE_COMMUNICATION);
      await manager.activateAudioSession({ concurrencyMode: audio.AudioConcurrencyMode.CONCURRENCY_DEFAULT });
      this.audioSession = manager;
      await this.applyOutputDevice();
    } catch (error) {
      Logger.warn('CallStore', '激活通话音频会话失败');
    }
    try {
      const session = await avSession.createAVSession(context, 'taskreminder-call', 'voice_call');
      await session.activate();
      this.avCallSession = session;
    } catch (error) {
      Logger.warn('CallStore', '创建通话播控会话失败');
    }
    try {
      const want: Want = { bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name };
      const agent = await wantAgent.getWantAgent({
        wants: [want],
        operationType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      await backgroundTaskManager.startBackgroundRunning(context, backgroundTaskManager.BackgroundMode.VOIP, agent);
      this.backgroundRunning = true;
    } catch (error) {
      Logger.warn('CallStore', '申请通话长时任务失败');
    }
    // 申请期间通话已经结束：stopResources 当时还没拿到这些资源，这里补一次释放。
    if (!this.busy) {
      this.resourcesActive = true;
      await this.stopResources();
    }
  }

  private async stopResources(): Promise<void> {
    if (!this.resourcesActive) {
      return;
    }
    this.resourcesActive = false;
    const context = this.context;
    if (this.backgroundRunning && context !== null) {
      this.backgroundRunning = false;
      await backgroundTaskManager.stopBackgroundRunning(context).catch(() => {});
    }
    const session = this.avCallSession;
    this.avCallSession = null;
    if (session !== null) {
      await session.destroy().catch(() => {});
    }
    const manager = this.audioSession;
    this.audioSession = null;
    if (manager !== null) {
      await manager.deactivateAudioSession().catch(() => {});
    }
  }

  private async applyOutputDevice(): Promise<void> {
    const manager = this.audioSession;
    if (manager === null) {
      return;
    }
    try {
      await manager.setDefaultOutputDevice(this.speaker ? audio.DeviceType.SPEAKER : audio.DeviceType.EARPIECE);
    } catch (error) {
      Logger.warn('CallStore', '切换听筒与扬声器失败');
    }
  }
}
