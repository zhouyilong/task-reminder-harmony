import { webview } from '@kit.ArkWeb';
import { BusinessError } from '@kit.BasicServicesKit';
import { CallPeerPort } from '../../common/callSession';
import { Logger } from '../../common/logger';

export interface CallPeerEvents {
  onMicrophoneReady: () => void;
  onMicrophoneError: (name: string) => void;
  onSignal: (kind: string, data: string) => void;
  onConnectionState: (state: string) => void;
}

export type CallRingMode = 'incoming' | 'outgoing' | 'none';

// 通话页经 window.harmonyCall 调用的方法；方法名须与 CALL_PEER_HOST_METHODS 一致。
export class CallPeerHost {
  private readonly events: CallPeerEvents;

  constructor(events: CallPeerEvents) {
    this.events = events;
  }

  micReady(): void {
    this.events.onMicrophoneReady();
  }

  micError(name: string): void {
    this.events.onMicrophoneError(typeof name === 'string' ? name : 'Error');
  }

  signal(kind: string, data: string): void {
    if (typeof kind === 'string' && typeof data === 'string') {
      this.events.onSignal(kind, data);
    }
  }

  connectionState(state: string): void {
    if (typeof state === 'string') {
      this.events.onConnectionState(state);
    }
  }

  log(message: string): void {
    Logger.info('CallPeer', String(message));
  }
}

export const CALL_PEER_HOST_NAME = 'harmonyCall';
export const CALL_PEER_HOST_METHODS: string[] = ['micReady', 'micError', 'signal', 'connectionState', 'log'];

// 驱动通话页里的 WebRTC。页面加载完之前的指令先排队。
export class CallWebBridge implements CallPeerPort {
  readonly controller: webview.WebviewController = new webview.WebviewController();
  readonly host: CallPeerHost;
  private ready = false;
  private pending: string[] = [];

  constructor(events: CallPeerEvents) {
    this.host = new CallPeerHost(events);
  }

  markReady(): void {
    if (this.ready) {
      return;
    }
    this.ready = true;
    for (const script of this.pending.splice(0)) {
      this.exec(script);
    }
  }

  openMicrophone(): void {
    this.exec('callPeer.openMicrophone()');
  }

  connect(iceServersJson: string, caller: boolean): void {
    this.exec(`callPeer.connect(${JSON.stringify(iceServersJson)}, ${caller ? 'true' : 'false'})`);
  }

  remote(kind: string, data: string): void {
    this.exec(`callPeer.remote(${JSON.stringify(kind)}, ${JSON.stringify(data)})`);
  }

  restartIce(): void {
    this.exec('callPeer.restartIce()');
  }

  setMuted(muted: boolean): void {
    this.exec(`callPeer.setMuted(${muted ? 'true' : 'false'})`);
  }

  ring(mode: CallRingMode): void {
    this.exec(`callPeer.ring(${JSON.stringify(mode)})`);
  }

  close(): void {
    this.exec('callPeer.close()');
  }

  private exec(script: string): void {
    if (!this.ready) {
      this.pending.push(script);
      return;
    }
    try {
      this.controller.runJavaScript(script).catch((error: BusinessError) => {
        Logger.warn('CallWebBridge', `执行通话页指令失败: ${error.code}`);
      });
    } catch (error) {
      // 页面已经销毁。
    }
  }
}
