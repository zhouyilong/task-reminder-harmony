import { http } from '@kit.NetworkKit';
import { API_PREFIX } from '../../common/constants';
import { Logger } from '../../common/logger';
import { SyncEventPayload } from '../../models/syncModels';
import { ApiClient } from '../http/ApiClient';
import { SseFrame, SseLineParser } from './sseParser';

const BACKOFF_MIN_MS = 1000;
const BACKOFF_MAX_MS = 30000;

interface StreamHeaders {
  'Accept': string;
  'Authorization': string;
  'Cache-Control': string;
}

export interface SseListeners {
  onSyncEvent?: (event: SyncEventPayload) => void;
  onChatEvent?: (data: string) => void;
  onStateChange?: (connected: boolean) => void;
  onResync?: () => void;
}

export class SseClient {
  private request: http.HttpRequest | null = null;
  private generation = 0;
  private running = false;
  private connected = false;
  private attempts = 0;
  private retryTimer: number = -1;
  private listeners: SseListeners = {};

  private readonly api: ApiClient;

  constructor(api: ApiClient) {
    this.api = api;
  }

  connect(listeners: SseListeners): void {
    this.listeners = listeners;
    if (this.running) {
      return;
    }
    this.running = true;
    this.attempts = 0;
    this.open(++this.generation).catch(() => {});
  }

  disconnect(): void {
    this.running = false;
    this.generation++;
    if (this.retryTimer >= 0) {
      clearTimeout(this.retryTimer);
      this.retryTimer = -1;
    }
    const request = this.request;
    this.request = null;
    request?.destroy();
    this.setConnected(false);
  }

  isConnected(): boolean {
    return this.connected;
  }

  private async open(generation: number): Promise<void> {
    let token = this.api.getAccessToken();
    let request: http.HttpRequest | null = null;
    try {
      if (!token) {
        token = await this.api.refreshAccessToken();
      }
      if (!this.isCurrent(generation)) {
        return;
      }
      const parser = new SseLineParser();
      const stream = http.createHttp();
      request = stream;
      this.request = stream;
      stream.on('dataReceive', (chunk: ArrayBuffer) => {
        if (this.isCurrent(generation) && this.request === stream) {
          for (const frame of parser.pushChunk(chunk)) {
            if (this.isCurrent(generation) && this.request === stream) {
              this.dispatch(frame);
            }
          }
        }
      });
      stream.on('dataEnd', () => {
        if (this.isCurrent(generation) && this.request === stream) {
          this.setConnected(false);
        }
      });
      const headers: StreamHeaders = {
        'Accept': 'text/event-stream', 'Authorization': 'Bearer ' + token, 'Cache-Control': 'no-cache'
      };
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET, header: headers, connectTimeout: 30000, readTimeout: 90000, usingCache: false
      };
      const status = await stream.requestInStream(this.api.getBaseUrl() + API_PREFIX + '/sync/events', options);
      if (status === 401 && this.isCurrent(generation)) {
        this.release(stream);
        await this.api.refreshAccessToken(token);
      }
    } catch (error) {
      if (this.isCurrent(generation)) {
        Logger.debug('SseClient', '事件流连接已断开');
      }
    } finally {
      if (request !== null) {
        this.release(request);
      }
      if (this.isCurrent(generation)) {
        this.setConnected(false);
        this.reconnect(generation);
      }
    }
  }

  private dispatch(frame: SseFrame): void {
    try {
      switch (frame.event) {
        case 'chat':
          this.setConnected(true);
          this.listeners.onChatEvent?.(frame.data);
          break;
        case 'resync':
          this.setConnected(true);
          this.listeners.onResync?.();
          break;
        case 'connected':
        case 'sync':
        case 'message': {
          const event = JSON.parse(frame.data) as SyncEventPayload | null;
          if (event && Number.isSafeInteger(event.serverSeq) && event.serverSeq >= 0 &&
            typeof event.deviceId === 'string') {
            this.setConnected(true);
            this.listeners.onSyncEvent?.(event);
          }
          break;
        }
      }
    } catch (error) {
      Logger.debug('SseClient', '忽略无效事件帧');
    }
  }

  private reconnect(generation: number): void {
    const base = Math.min(BACKOFF_MAX_MS, BACKOFF_MIN_MS * Math.pow(2, Math.min(5, this.attempts++)));
    const jitter = base * (0.8 + Math.random() * 0.4);
    const delay = Math.max(BACKOFF_MIN_MS, Math.min(BACKOFF_MAX_MS, Math.round(jitter)));
    this.retryTimer = setTimeout(() => {
      this.retryTimer = -1;
      if (this.isCurrent(generation)) {
        this.open(generation).catch(() => {});
      }
    }, delay);
  }

  private release(request: http.HttpRequest): void {
    if (this.request === request) {
      this.request = null;
      request.destroy();
    }
  }

  private setConnected(connected: boolean): void {
    if (this.connected !== connected) {
      this.connected = connected;
      if (connected) {
        this.attempts = 0;
      }
      this.listeners.onStateChange?.(connected);
    }
  }

  private isCurrent(generation: number): boolean {
    return this.running && generation === this.generation;
  }
}
