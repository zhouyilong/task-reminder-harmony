import { http } from '@kit.NetworkKit';
import { API_PREFIX } from '../../common/constants';
import { normalizeServerUrl } from '../../common/normalize';
import { ApiErrorBody } from '../../models/syncModels';

const REQUEST_TIMEOUT_MS = 30000;
const SYNC_TIMEOUT_MS = 60000;

interface RequestHeaders {
  'Accept': string;
  'Content-Type': string;
  'Authorization'?: string;
}

export interface ApiRequestOptions {
  authenticated?: boolean;
  timeoutMs?: number;
  retryUnauthorized?: boolean;
}

export class ApiError extends Error {
  readonly statusCode: number;
  readonly code: string;

  constructor(statusCode: number, code: string, message: string) {
    super(message);
    this.statusCode = statusCode;
    this.code = code;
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

  patchJson<T>(path: string, body: Object, options?: ApiRequestOptions): Promise<T> {
    return this.request<T>(http.RequestMethod.PATCH, path, body, options);
  }

  deleteJson<T>(path: string, options?: ApiRequestOptions): Promise<T> {
    return this.request<T>(http.RequestMethod.DELETE, path, undefined, options);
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

  private async request<T>(method: http.RequestMethod, path: string, body: Object | undefined,
    options: ApiRequestOptions | undefined): Promise<T> {
    const session = this.session;
    const authenticated = options?.authenticated !== false;
    const sentToken = authenticated ? this.token : '';
    try {
      const result = await this.send<T>(method, path, body, sentToken, options);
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
      const result = await this.send<T>(method, path, body, latestToken, options);
      this.requireSession(session);
      return result;
    } catch (error) {
      if (error instanceof ApiError && error.statusCode === 401 && latestToken === this.token) {
        await this.invalidateSession(session);
      }
      throw error as Error;
    }
  }

  private async send<T>(method: http.RequestMethod, path: string, body: Object | undefined,
    token: string, options: ApiRequestOptions | undefined): Promise<T> {
    if (this.baseUrl.length === 0 || !path.startsWith('/') || path.startsWith('//')) {
      throw new ApiError(0, 'invalid_api_url', '接口地址无效');
    }
    const timeout = options?.timeoutMs ?? (path.startsWith('/sync/') ? SYNC_TIMEOUT_MS : REQUEST_TIMEOUT_MS);
    const headers: RequestHeaders = { 'Accept': 'application/json', 'Content-Type': 'application/json' };
    if (token.length > 0) {
      headers.Authorization = 'Bearer ' + token;
    }
    const requestOptions: http.HttpRequestOptions = {
      method: method,
      header: headers,
      usingCache: false,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: timeout,
      readTimeout: timeout,
      extraData: body === undefined ? undefined : JSON.stringify(body)
    };
    const request = http.createHttp();
    let response: http.HttpResponse;
    try {
      response = await request.request(this.baseUrl + API_PREFIX + path, requestOptions);
    } catch (error) {
      throw new ApiError(0, 'network_error', '无法连接服务器，或请求已超时');
    } finally {
      request.destroy();
    }
    const status = response.responseCode;
    if (status < 200 || status >= 300) {
      throw this.responseError(status, response.result);
    }
    if (status === 204 || response.result === '') {
      return undefined as T;
    }
    if (typeof response.result === 'string') {
      try {
        return JSON.parse(response.result) as T;
      } catch (error) {
        throw new ApiError(status, 'invalid_response', '服务器响应不是有效 JSON');
      }
    }
    throw new ApiError(status, 'invalid_response', '服务器响应类型无效');
  }

  private responseError(status: number, content: string | Object | ArrayBuffer): ApiError {
    if (typeof content === 'string') {
      try {
        const body = JSON.parse(content) as ApiErrorBody | null;
        if (body !== null && typeof body.code === 'string' && typeof body.message === 'string') {
          return new ApiError(status, body.code, body.message);
        }
      } catch (error) {
        // Non-JSON errors still carry the original HTTP status.
      }
    }
    return new ApiError(status, status === 401 ? 'auth_required' : 'http_error', `请求失败（HTTP ${status}）`);
  }
}
