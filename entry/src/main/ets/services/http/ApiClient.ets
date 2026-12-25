import { util } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { API_PREFIX } from '../../common/constants';
import { parseLargeJson } from '../../common/largeJson';
import { normalizeServerUrl } from '../../common/normalize';
import { ApiErrorBody } from '../../models/syncModels';

const REQUEST_TIMEOUT_MS = 30000;
const SYNC_TIMEOUT_MS = 60000;

const FILE_TIMEOUT_MS = 600000;
const MAX_BUFFERED_RESPONSE_BYTES = 100 * 1024 * 1024;

export interface BinaryHttpHeaders {
  contentType: string;
  contentSha256: string;
}

export interface BinaryHttpResponse extends BinaryHttpHeaders {
  data: ArrayBuffer;
}

export class DownloadCancelSignal {
  private _cancelled: boolean = false;
  private listeners: Array<() => void> = [];

  get cancelled(): boolean {
    return this._cancelled;
  }

  isCancelled(): boolean {
    return this._cancelled;
  }

  cancel(): void {
    if (this._cancelled) {
      return;
    }
    this._cancelled = true;
    const pending = this.listeners;
    this.listeners = [];
    for (const listener of pending) {
      try {
        listener();
      } catch {
        // Ignore cancellation cleanup failures.
      }
    }
  }

  onCancel(listener: () => void): () => void {
    if (this._cancelled) {
      try {
        listener();
      } catch {
        // Ignore cancellation cleanup failures.
      }
      return (): void => {};
    }
    this.listeners.push(listener);
    return (): void => {
      const index = this.listeners.indexOf(listener);
      if (index >= 0) {
        this.listeners.splice(index, 1);
      }
    };
  }
}

export interface ApiRequestOptions {
  authenticated?: boolean;
  timeoutMs?: number;
  maxResponseBytes?: number;
  retryUnauthorized?: boolean;
  offloadLargeJson?: boolean;
  onUploadProgress?: (transferredBytes: number, totalBytes: number) => void;
  onDownloadProgress?: (transferredBytes: number, totalBytes: number) => void;
  cancelSignal?: DownloadCancelSignal;
}

export class ApiError extends Error {
  readonly statusCode: number;
  readonly code: string;
  readonly rawBody: string;

  constructor(statusCode: number, code: string, message: string, rawBody: string = '') {
    super(message);
    this.statusCode = statusCode;
    this.code = code;
    this.rawBody = rawBody;
    this.name = 'ApiError';
  }
}

export class ApiClient {
  private baseUrl = '';
  private token = '';
  private session = 0;
  private refreshHandler: (() => Promise<string>) | null = null;
  private authFailedHandler: (() => Promise<void>) | null = null;
  private refreshFlight: Promise<string> | null = null;

  setBaseUrl(baseUrl: string): void {
    const normalized = normalizeServerUrl(baseUrl);
    if (normalized === null) {
      throw new ApiError(0, 'invalid_server_url', '服务器地址无效');
    }
    if (this.baseUrl !== normalized) {
      this.resetSession();
      this.baseUrl = normalized;
    }
  }

  getBaseUrl(): string {
    return this.baseUrl;
  }

  setAccessToken(accessToken: string): void {
    this.token = accessToken;
  }

  getAccessToken(): string {
    return this.token;
  }

  getSessionRevision(): number {
    return this.session;
  }

  resetSession(): void {
    this.session++;
    this.token = '';
    this.refreshFlight = null;
  }

  setRefreshHandler(handler: (() => Promise<string>) | null): void {
    this.refreshHandler = handler;
  }

  setAuthFailedHandler(handler: (() => Promise<void>) | null): void {
    this.authFailedHandler = handler;
  }

  getJson<T>(path: string, options?: ApiRequestOptions): Promise<T> {
    return this.request<T>(http.RequestMethod.GET, path, undefined, options);
  }

  postJson<T>(path: string, body?: Object, options?: ApiRequestOptions): Promise<T> {
    return this.request<T>(http.RequestMethod.POST, path, body, options);
  }

  putJson<T>(path: string, body: Object, options?: ApiRequestOptions): Promise<T> {
    return this.request<T>(http.RequestMethod.PUT, path, body, options);
  }

  putBinaryJson<T>(path: string, data: ArrayBuffer, contentType: string, options?: ApiRequestOptions): Promise<T> {
    return this.authorizedRequest<T>(async (token: string): Promise<T> => {
      const request = this.requestOptions(http.RequestMethod.PUT, token, contentType,
        options?.timeoutMs ?? REQUEST_TIMEOUT_MS);
      request.extraData = data;
      return this.parseJson<T>(await this.send(path, request, options));
    }, options);
  }

  patchJson<T>(path: string, body: Object, options?: ApiRequestOptions): Promise<T> {
    return this.request<T>(http.RequestMethod.PATCH, path, body, options);
  }

  deleteJson<T>(path: string, options?: ApiRequestOptions): Promise<T> {
    return this.request<T>(http.RequestMethod.DELETE, path, undefined, options);
  }

  deleteJsonWithBody<T>(path: string, body: Object, options?: ApiRequestOptions): Promise<T> {
    return this.request<T>(http.RequestMethod.DELETE, path, body, options);
  }

  postMultipartJson<T>(path: string, formDataList: http.MultiFormData[], options?: ApiRequestOptions): Promise<T> {
    return this.authorizedRequest<T>(async (token: string): Promise<T> => {
      const requestOptions = this.requestOptions(http.RequestMethod.POST, token, 'multipart/form-data',
        options?.timeoutMs ?? FILE_TIMEOUT_MS);
      requestOptions.multiFormDataList = formDataList;
      return this.parseJson<T>(await this.send(path, requestOptions, options));
    }, options);
  }

  getBinary(path: string, options?: ApiRequestOptions): Promise<BinaryHttpResponse> {
    return this.authorizedRequest<BinaryHttpResponse>(async (token: string): Promise<BinaryHttpResponse> => {
      const requestOptions = this.requestOptions(http.RequestMethod.GET, token, 'application/json',
        options?.timeoutMs ?? FILE_TIMEOUT_MS);
      requestOptions.expectDataType = http.HttpDataType.ARRAY_BUFFER;
      requestOptions.maxLimit = options?.maxResponseBytes ?? MAX_BUFFERED_RESPONSE_BYTES;
      const response = await this.send(path, requestOptions);
      if (!(response.result instanceof ArrayBuffer)) {
        throw new ApiError(response.responseCode, 'invalid_response', '服务器响应类型无效');
      }
      return {
        data: response.result,
        contentType: this.readHeader(response.header, 'content-type'),
        contentSha256: this.readHeader(response.header, 'x-content-sha256')
      };
    }, options);
  }

  postFileMultipartJson<T>(path: string, fields: rcp.MultipartFormFields, options?: ApiRequestOptions): Promise<T> {
    return this.authorizedRequest<T>(async (token: string): Promise<T> => {
      const request = this.fileRequest(path, 'POST', token, options);
      request.content = new rcp.MultipartForm(fields);
      const response = await this.sendFileRequest(request);
      return this.decodeJson<T>(response.statusCode, response.body === undefined ? '' : util.TextDecoder.create('utf-8')
        .decodeToString(new Uint8Array(response.body)));
    }, options);
  }

  getBinaryToFile(path: string, localPath: string, options?: ApiRequestOptions): Promise<BinaryHttpHeaders> {
    return this.authorizedRequest<BinaryHttpHeaders>(async (token: string): Promise<BinaryHttpHeaders> => {
      if (options?.cancelSignal?.isCancelled() === true) {
        throw new ApiError(0, 'download_cancelled', '已取消');
      }
      const request = this.fileRequest(path, 'GET', token, options);
      const destination: rcp.DownloadToFile = { kind: 'file', file: localPath, keepLocal: false };
      request.destination = destination;
      const response = await this.sendFileRequest(request, options?.cancelSignal);
      return {
        contentType: this.readHeader(response.headers, 'content-type'),
        contentSha256: this.readHeader(response.headers, 'x-content-sha256')
      };
    }, options);
  }

  async refreshAccessToken(rejectedToken: string = this.token): Promise<string> {
    if (this.token.length > 0 && this.token !== rejectedToken) {
      return this.token;
    }
    const existing = this.refreshFlight;
    if (existing !== null) {
      return existing;
    }
    const session = this.session;
    const flight = this.performRefresh(session);
    this.refreshFlight = flight;
    try {
      return await flight;
    } finally {
      if (this.refreshFlight === flight) {
        this.refreshFlight = null;
      }
    }
  }

  private async performRefresh(session: number): Promise<string> {
    try {
      const accessToken = await this.refreshHandler?.();
      this.requireSession(session);
      if (!accessToken) {
        throw new ApiError(401, 'auth_required', '请重新登录');
      }
      this.token = accessToken;
      return accessToken;
    } catch (error) {
      this.requireSession(session);
      if (error instanceof ApiError && error.statusCode === 401) {
        await this.invalidateSession(session);
      }
      throw error as Error;
    }
  }

  private async invalidateSession(session: number): Promise<void> {
    if (session === this.session) {
      this.resetSession();
      await this.authFailedHandler?.();
    }
  }

  private requireSession(session: number): void {
    if (session !== this.session) {
      throw new ApiError(0, 'session_changed', '会话已切换');
    }
  }

  private request<T>(method: http.RequestMethod, path: string, body: Object | undefined,
    options: ApiRequestOptions | undefined): Promise<T> {
    return this.authorizedRequest<T>(async (token: string): Promise<T> => {
      const timeout = options?.timeoutMs ?? (path.startsWith('/sync/') ? SYNC_TIMEOUT_MS : REQUEST_TIMEOUT_MS);
      const requestOptions = this.requestOptions(method, token, 'application/json', timeout);
      requestOptions.extraData = body === undefined ? undefined : JSON.stringify(body);
      const response = await this.send(path, requestOptions);
      if (options?.offloadLargeJson === true && typeof response.result === 'string' && response.result !== '') {
        try {
          return await parseLargeJson<T>(response.result);
        } catch (error) {
          throw new ApiError(response.responseCode, 'invalid_response', '服务器响应不是有效 JSON');
        }
      }
      return this.parseJson<T>(response);
    }, options);
  }

  private async authorizedRequest<T>(operation: (token: string) => Promise<T>,
    options?: ApiRequestOptions): Promise<T> {
    const session = this.session;
    const authenticated = options?.authenticated !== false;
    const sentToken = authenticated ? this.token : '';
    try {
      const result = await operation(sentToken);
      this.requireSession(session);
      return result;
    } catch (error) {
      this.requireSession(session);
      if (!authenticated || options?.retryUnauthorized === false || !(error instanceof ApiError) || error.statusCode !== 401) {
        throw error as Error;
      }
    }
    const latestToken = await this.refreshAccessToken(sentToken);
    this.requireSession(session);
    try {
      const result = await operation(latestToken);
      this.requireSession(session);
      return result;
    } catch (error) {
      this.requireSession(session);
      if (error instanceof ApiError && error.statusCode === 401 && latestToken === this.token) {
        await this.invalidateSession(session);
      }
      throw error as Error;
    }
  }

  private requestOptions(method: http.RequestMethod, token: string, contentType: string,
    timeout: number): http.HttpRequestOptions {
    const headers: Record<string, string> = { 'Accept': 'application/json', 'Content-Type': contentType };
    if (token.length > 0) {
      headers['Authorization'] = 'Bearer ' + token;
    }
    return {
      method: method,
      header: headers,
      usingCache: false,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: timeout,
      readTimeout: timeout
    };
  }

  private requestUrl(path: string): string {
    if (this.baseUrl.length === 0 || !path.startsWith('/') || path.startsWith('//')) {
      throw new ApiError(0, 'invalid_api_url', '接口地址无效');
    }
    return this.baseUrl + API_PREFIX + path;
  }

  private fileRequest(path: string, method: rcp.HttpMethod, token: string,
    options?: ApiRequestOptions): rcp.Request {
    const headers: rcp.RequestHeaders = { 'accept': method === 'GET' ? '*/*' : 'application/json' };
    if (token.length > 0) {
      headers['authorization'] = 'Bearer ' + token;
    }
    const timeoutMs = options?.timeoutMs ?? FILE_TIMEOUT_MS;
    const configuration: rcp.Configuration = {
      transfer: { autoRedirect: false, timeout: { connectMs: timeoutMs, transferMs: timeoutMs } }
    };
    const onUploadProgress = options?.onUploadProgress;
    const onDownloadProgress = options?.onDownloadProgress;
    if (method === 'POST' && onUploadProgress !== undefined) {
      const handler: rcp.HttpEventsHandler = {
        onUploadProgress: (totalSize: number, transferredSize: number): void => {
          onUploadProgress(transferredSize, totalSize);
        }
      };
      configuration.tracing = { httpEventsHandler: handler };
    } else if (method === 'GET' && onDownloadProgress !== undefined) {
      const handler: rcp.HttpEventsHandler = {
        onDownloadProgress: (totalSize: number, transferredSize: number): void => {
          onDownloadProgress(transferredSize, totalSize);
        }
      };
      configuration.tracing = { httpEventsHandler: handler };
    }
    return new rcp.Request(this.requestUrl(path), method, headers, undefined, undefined, undefined, configuration);
  }

  private async sendFileRequest(request: rcp.Request, cancelSignal?: DownloadCancelSignal): Promise<rcp.Response> {
    if (cancelSignal?.isCancelled() === true) {
      throw new ApiError(0, 'download_cancelled', '已取消');
    }
    const session = rcp.createSession();
    const unbind = cancelSignal === undefined ? null : cancelSignal.onCancel((): void => {
      try {
        session.cancel(request);
      } catch {
        // Session may already be closed.
      }
    });
    let response: rcp.Response;
    try {
      response = await session.fetch(request);
    } catch (error) {
      if (cancelSignal?.isCancelled() === true) {
        throw new ApiError(0, 'download_cancelled', '已取消');
      }
      throw new ApiError(0, 'network_error', '无法连接服务器，或文件传输失败');
    } finally {
      unbind?.();
      session.close();
    }
    if (cancelSignal?.isCancelled() === true) {
      throw new ApiError(0, 'download_cancelled', '已取消');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw this.responseError(response.statusCode, response.body ?? '');
    }
    return response;
  }

  private async send(path: string, requestOptions: http.HttpRequestOptions,
    options?: ApiRequestOptions): Promise<http.HttpResponse> {
    const url = this.requestUrl(path);
    const request = http.createHttp();
    const onUploadProgress = options?.onUploadProgress;
    let response: http.HttpResponse;
    try {
      if (onUploadProgress !== undefined) {
        request.on('dataSendProgress', (info: http.DataSendProgressInfo): void => {
          onUploadProgress(info.sendSize, info.totalSize);
        });
      }
      response = await request.request(url, requestOptions);
    } catch (error) {
      throw new ApiError(0, 'network_error', '无法连接服务器，或请求已超时');
    } finally {
      if (onUploadProgress !== undefined) {
        request.off('dataSendProgress');
      }
      request.destroy();
    }
    const status = response.responseCode;
    if (status < 200 || status >= 300) {
      throw this.responseError(status, response.result);
    }
    return response;
  }

  private readHeader(header: Object, name: string): string {
    if (!header || typeof header !== 'object') {
      return '';
    }
    const values = header as Record<string, string | string[] | undefined>;
    const key = Object.keys(values).find((key: string): boolean => key.toLowerCase() === name);
    const value = key === undefined ? undefined : values[key];
    if (typeof value === 'string') {
      return value.trim();
    }
    if (Array.isArray(value) && typeof value[0] === 'string') {
      return value[0].trim();
    }
    return '';
  }

  private parseJson<T>(response: http.HttpResponse): T {
    const status = response.responseCode;
    if (status === 204 || response.result === '') {
      return undefined as T;
    }
    if (typeof response.result === 'string') {
      return this.decodeJson<T>(status, response.result);
    }
    throw new ApiError(status, 'invalid_response', '服务器响应类型无效');
  }

  private decodeJson<T>(status: number, content: string): T {
    try {
      return JSON.parse(content) as T;
    } catch (error) {
      throw new ApiError(status, 'invalid_response', '服务器响应不是有效 JSON');
    }
  }

  private responseError(status: number, content: string | Object | ArrayBuffer): ApiError {
    const text = content instanceof ArrayBuffer && content.byteLength <= 64 * 1024 ?
      util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(content)) : content;
    if (typeof text === 'string') {
      try {
        const body = JSON.parse(text) as ApiErrorBody | null;
        if (body !== null && typeof body.code === 'string' && typeof body.message === 'string') {
          return new ApiError(status, body.code, body.message, text);
        }
      } catch (error) {
        // Non-JSON errors still carry the original HTTP status.
      }
      return new ApiError(status, status === 401 ? 'auth_required' : 'http_error', `请求失败（HTTP ${status}）`, text);
    }
    return new ApiError(status, status === 401 ? 'auth_required' : 'http_error', `请求失败（HTTP ${status}）`);
  }
}
