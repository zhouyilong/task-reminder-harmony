import { http } from '@kit.NetworkKit';
import { API_PREFIX } from '../../common/constants';
import { Logger } from '../../common/logger';
import { DriveEventPayload } from '../../models/driveModels';
import { FamilyEventPayload } from '../../models/familyModels';
import { parseDriveEvent } from '../drive/driveResponses';
import { ReadingEventPayload } from '../../models/readingModels';
import { parseReadingEvent } from '../reading/readingResponses';
import { InventoryEventPayload } from '../../models/inventoryModels';
import { SyncEventPayload } from '../../models/syncModels';
import { WorkbenchEventPayload } from '../../models/workbenchModels';
import { ApiClient } from '../http/ApiClient';
import { SseFrame, SseLineParser } from './sseParser';

const BACKOFF_MIN_MS = 1000;
const BACKOFF_MAX_MS = 30000;
const HEARTBEAT_TIMEOUT_MS = 45000;

interface StreamHeaders {
  'Accept': string;
  'Authorization': string;
  'Cache-Control': string;
}

export interface SseListeners {
  onSyncEvent?: (event: SyncEventPayload) => void;
  onChatEvent?: (data: string) => void;
  onDriveEvent?: (event: DriveEventPayload) => void;
  onReadingEvent?: (event: ReadingEventPayload) => void;
  onInventoryEvent?: (event: InventoryEventPayload) => void;
  onFamilyEvent?: (event: FamilyEventPayload) => void;
  onWorkbenchEvent?: (catalogVersion: number) => void;
  onStateChange?: (connected: boolean, reason?: string) => void;
  onResync?: () => void;
}

export class SseClient {
  private request: http.HttpRequest | null = null;
  private generation = 0;
  private running = false;
  private connected = false;
  private attempts = 0;
  private retryTimer: number = -1;
  private heartbeatTimer: number = -1;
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
    this.clearHeartbeat();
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
      const stream = http.createHttp();
      request = stream;
      this.request = stream;
      const parser = new SseLineParser(() => this.armHeartbeat(generation, stream));
      this.armHeartbeat(generation, stream);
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
        this.setConnected(false, '实时连接已断开');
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
        case 'workbench': {
          const event = JSON.parse(frame.data) as WorkbenchEventPayload | null;
          if (event !== null && Number.isSafeInteger(event.catalogVersion) && event.catalogVersion >= 0) {
            this.setConnected(true);
            this.listeners.onWorkbenchEvent?.(event.catalogVersion);
          }
          break;
        }
        case 'drive': {
          const event = parseDriveEvent(frame.data);
          if (event !== null) {
            this.setConnected(true);
            this.listeners.onDriveEvent?.(event);
          }
          break;
        }
        case 'reading': {
          const event = parseReadingEvent(frame.data);
          if (event !== null) {
            this.setConnected(true);
            this.listeners.onReadingEvent?.(event);
          }
          break;
        }
        case 'inventory': {
          const event = JSON.parse(frame.data) as InventoryEventPayload | null;
          if (event !== null && (event.spaceId === null || typeof event.spaceId === 'string') &&
            Number.isSafeInteger(event.seq) && event.seq >= 0 && typeof event.kind === 'string' && event.kind !== '') {
            this.setConnected(true);
            this.listeners.onInventoryEvent?.(event);
          }
          break;
        }
        case 'family': {
          const event = JSON.parse(frame.data) as FamilyEventPayload | null;
          if (event !== null && typeof event.spaceId === 'string' && event.spaceId.length > 0 &&
            Number.isSafeInteger(event.seq) && event.seq >= 0) {
            this.setConnected(true);
            this.listeners.onFamilyEvent?.(event);
          }
          break;
        }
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
      this.clearHeartbeat();
      request.destroy();
    }
  }

  private armHeartbeat(generation: number, stream: http.HttpRequest): void {
    this.clearHeartbeat();
    this.heartbeatTimer = setTimeout((): void => {
      if (this.isCurrent(generation) && this.request === stream) {
        const nextGeneration = ++this.generation;
        this.release(stream);
        this.setConnected(false, '实时连接心跳超时');
        this.reconnect(nextGeneration);
      }
    }, HEARTBEAT_TIMEOUT_MS);
  }

  private clearHeartbeat(): void {
    if (this.heartbeatTimer >= 0) {
      clearTimeout(this.heartbeatTimer);
      this.heartbeatTimer = -1;
    }
  }

  private setConnected(connected: boolean, reason?: string): void {
    if (this.connected !== connected || reason !== undefined) {
      this.connected = connected;
      if (connected) {
        this.attempts = 0;
      }
      this.listeners.onStateChange?.(connected, reason);
    }
  }

  private isCurrent(generation: number): boolean {
    return this.running && generation === this.generation;
  }
}
