import { deviceInfo } from '@kit.BasicServicesKit';
import { normalizeChatFileLimits } from '../../common/chatFiles';
import { Logger } from '../../common/logger';
import { normalizeServerUrl } from '../../common/normalize';
import { AppPrefs, normalizeInventoryPhotoMaxBytes, normalizeSyncFeatures } from '../../data/prefs/AppPrefs';
import { TokenVault } from '../../data/secret/TokenVault';
import {
  AuthTokenResponse, ChangePasswordRequest, HealthResponse, LoginRequest, LogoutRequest, QrLoginActionResponse,
  QrLoginCodeRequest, QrLoginScanInfo, RefreshRequest, SessionInfo, UpdateProfileRequest, UserInfo
} from '../../models/syncModels';
import { ApiClient, ApiError, ApiRequestOptions } from '../http/ApiClient';

const PUBLIC_REQUEST: ApiRequestOptions = { authenticated: false };
const LOGOUT_REQUEST: ApiRequestOptions = { retryUnauthorized: false };

export class AuthService {
  private user: UserInfo | null = null;
  private epoch = 0;
  private credentialWrites: Promise<void> = Promise.resolve();

  private readonly api: ApiClient;
  private readonly prefs: AppPrefs;
  private readonly vault: TokenVault;
  private readonly onAuthRequired: () => void;

  constructor(api: ApiClient, prefs: AppPrefs, vault: TokenVault,
    onAuthRequired: () => void = () => {}) {
    this.api = api;
    this.prefs = prefs;
    this.vault = vault;
    this.onAuthRequired = onAuthRequired;
    api.setRefreshHandler(() => this.rotateAccessToken());
    api.setAuthFailedHandler(() => this.invalidate());
  }

  async checkHealth(serverUrl: string = this.prefs.getSnapshot().serverUrl): Promise<HealthResponse> {
    const normalized = normalizeServerUrl(serverUrl);
    if (normalized === null) {
      throw new ApiError(0, 'invalid_server_url', '服务器地址无效');
    }
    const probe = new ApiClient();
    probe.setBaseUrl(normalized);
    const result = await probe.getJson<HealthResponse>('/health', PUBLIC_REQUEST);
    if (!result || typeof result.status !== 'string' || typeof result.version !== 'string' ||
      typeof result.schemaVersion !== 'string' ||
      (result.chatEnabled !== undefined && typeof result.chatEnabled !== 'boolean') ||
      (result.chatFeatures !== undefined && (!Array.isArray(result.chatFeatures) ||
        !result.chatFeatures.every((feature: string): boolean => typeof feature === 'string'))) ||
      (result.syncFeatures !== undefined && (!Array.isArray(result.syncFeatures) ||
        !result.syncFeatures.every((feature: string): boolean => typeof feature === 'string'))) ||
      (result.authFeatures !== undefined && (!Array.isArray(result.authFeatures) ||
        !result.authFeatures.every((feature: string): boolean => typeof feature === 'string'))) ||
      (result.workbenchFeatures !== undefined && (!Array.isArray(result.workbenchFeatures) ||
        !result.workbenchFeatures.every((feature: string): boolean => typeof feature === 'string'))) ||
      (result.readingFeatures !== undefined && (!Array.isArray(result.readingFeatures) ||
        !result.readingFeatures.every((feature: string): boolean => typeof feature === 'string'))) ||
      (result.inventoryFeatures !== undefined && (!Array.isArray(result.inventoryFeatures) ||
        !result.inventoryFeatures.every((feature: string): boolean => typeof feature === 'string'))) ||
      (result.familyFeatures !== undefined && (!Array.isArray(result.familyFeatures) ||
        !result.familyFeatures.every((feature: string): boolean => typeof feature === 'string')))) {
      throw this.invalidResponse();
    }
    result.chatEnabled = result.chatEnabled === true;
    result.chatFeatures = normalizeSyncFeatures(result.chatFeatures);
    result.syncFeatures = normalizeSyncFeatures(result.syncFeatures);
    result.authFeatures = normalizeSyncFeatures(result.authFeatures);
    result.workbenchFeatures = normalizeSyncFeatures(result.workbenchFeatures);
    result.readingFeatures = normalizeSyncFeatures(result.readingFeatures);
    result.inventoryFeatures = normalizeSyncFeatures(result.inventoryFeatures);
    result.inventoryPhotoMaxBytes = normalizeInventoryPhotoMaxBytes(result.inventoryPhotoMaxBytes);
    result.familyFeatures = normalizeSyncFeatures(result.familyFeatures);
    result.chatFileLimits = normalizeChatFileLimits(result.chatFileLimits);
    if (normalized === this.prefs.getSnapshot().serverUrl) {
      await this.prefs.setServerCapabilities(normalized, result.chatEnabled, result.syncFeatures,
        result.chatFeatures, result.chatFileLimits, result.authFeatures, result.workbenchFeatures,
        result.inventoryFeatures, result.inventoryPhotoMaxBytes, result.readingFeatures, result.familyFeatures);
    }
    return result;
  }

  async login(username: string, password: string): Promise<UserInfo> {
    const settings = this.prefs.getSnapshot();
    if (settings.activeUserId.length > 0 || this.api.getAccessToken().length > 0) {
      await this.logout();
    }
    const epoch = ++this.epoch;
    this.api.setBaseUrl(settings.serverUrl);
    this.api.resetSession();
    const deviceName = `${deviceInfo.brand ?? ''} ${deviceInfo.marketName || deviceInfo.productModel || ''}`.trim();
    const request: LoginRequest = {
      username: username.trim(),
      password: password,
      deviceId: settings.deviceId,
      deviceName: deviceName || 'HarmonyOS 手机'
    };
    const response = await this.api.postJson<AuthTokenResponse>('/auth/login', request, PUBLIC_REQUEST);
    this.validateTokens(response);
    await this.storeSession(response, epoch, settings.serverUrl);
    this.requireEpoch(epoch);
    this.api.setAccessToken(response.accessToken);
    return response.user;
  }

  async refreshSession(): Promise<UserInfo> {
    await this.api.refreshAccessToken();
    if (this.user === null) {
      throw new ApiError(401, 'auth_required', '请重新登录');
    }
    return this.user;
  }

  async fetchMe(): Promise<UserInfo> {
    const epoch = this.epoch;
    return this.updateUser(await this.api.getJson<UserInfo>('/auth/me'), epoch);
  }

  async updateProfile(nickname: string): Promise<UserInfo> {
    const epoch = this.epoch;
    const request: UpdateProfileRequest = { nickname: nickname.trim() };
    return this.updateUser(await this.api.putJson<UserInfo>('/auth/profile', request), epoch);
  }

  async changePassword(currentPassword: string, newPassword: string): Promise<UserInfo> {
    const epoch = this.epoch;
    const request: ChangePasswordRequest = { currentPassword: currentPassword, newPassword: newPassword };
    return this.updateUser(await this.api.putJson<UserInfo>('/auth/password', request), epoch);
  }

  async scanQrLogin(code: string): Promise<QrLoginScanInfo> {
    const request: QrLoginCodeRequest = { code: code };
    const result = await this.api.postJson<QrLoginScanInfo>('/auth/qr/scan', request);
    if (!result || typeof result.status !== 'string' || typeof result.clientKind !== 'string' ||
      typeof result.deviceName !== 'string' || typeof result.ip !== 'string' || typeof result.userAgent !== 'string' ||
      typeof result.createdAt !== 'string' || typeof result.expiresAt !== 'string') {
      throw this.invalidResponse();
    }
    return result;
  }

  confirmQrLogin(code: string): Promise<QrLoginActionResponse> {
    return this.postQrLoginAction('/auth/qr/confirm', code);
  }

  rejectQrLogin(code: string): Promise<QrLoginActionResponse> {
    return this.postQrLoginAction('/auth/qr/reject', code);
  }

  async listSessions(): Promise<SessionInfo[]> {
    const sessions = await this.api.getJson<SessionInfo[]>('/auth/sessions');
    if (!Array.isArray(sessions)) {
      throw this.invalidResponse();
    }
    for (const session of sessions) {
      if (!session || typeof session.id !== 'string' || typeof session.deviceId !== 'string' ||
        typeof session.deviceName !== 'string' || typeof session.createdAt !== 'string' ||
        typeof session.lastUsedAt !== 'string' || typeof session.expiresAt !== 'string' ||
        typeof session.isCurrent !== 'boolean') {
        throw this.invalidResponse();
      }
    }
    return sessions;
  }

  async revokeSession(sessionId: string): Promise<void> {
    await this.api.deleteJson<void>('/auth/sessions/' + encodeURIComponent(sessionId));
  }

  private async postQrLoginAction(path: string, code: string): Promise<QrLoginActionResponse> {
    const request: QrLoginCodeRequest = { code: code };
    const result = await this.api.postJson<QrLoginActionResponse>(path, request);
    if (!result || typeof result.status !== 'string') {
      throw this.invalidResponse();
    }
    return result;
  }

  async logout(): Promise<void> {
    const userId = this.prefs.getSnapshot().activeUserId;
    const epoch = ++this.epoch;
    try {
      if (userId.length > 0 && this.api.getAccessToken().length > 0) {
        const request: LogoutRequest = { refreshToken: await this.vault.getRefreshToken(userId) };
        this.requireEpoch(epoch);
        await this.api.postJson<void>('/auth/logout', request, LOGOUT_REQUEST);
      }
    } catch (error) {
      Logger.warn('AuthService', '服务器会话撤销未成功');
    } finally {
      if (epoch === this.epoch) {
        this.api.resetSession();
        await this.clearSession(userId, epoch);
      }
    }
  }

  private async rotateAccessToken(): Promise<string> {
    const epoch = this.epoch;
    const settings = this.prefs.getSnapshot();
    if (settings.activeUserId.length === 0 || settings.serverUrl !== this.api.getBaseUrl()) {
      throw new ApiError(401, 'auth_required', '请重新登录');
    }
    const refreshToken = await this.vault.getRefreshToken(settings.activeUserId);
    this.requireEpoch(epoch);
    if (!refreshToken) {
      throw new ApiError(401, 'auth_required', '请重新登录');
    }
    const request: RefreshRequest = { refreshToken: refreshToken };
    const response = await this.api.postJson<AuthTokenResponse>('/auth/refresh', request, PUBLIC_REQUEST);
    this.validateTokens(response);
    if (response.user.id !== settings.activeUserId) {
      throw new ApiError(401, 'auth_required', '服务器返回的会话账号不一致');
    }
    await this.storeSession(response, epoch, settings.serverUrl);
    this.requireEpoch(epoch);
    return response.accessToken;
  }

  private async invalidate(): Promise<void> {
    const userId = this.prefs.getSnapshot().activeUserId;
    const epoch = ++this.epoch;
    try {
      await this.clearSession(userId, epoch);
    } catch (error) {
      Logger.error('AuthService', '清理本地会话失败');
    } finally {
      if (epoch === this.epoch) {
        this.onAuthRequired();
      }
    }
  }

  private storeSession(response: AuthTokenResponse, epoch: number, serverUrl: string): Promise<void> {
    return this.writeCredentials(async () => {
      this.requireEpoch(epoch);
      await this.vault.saveRefreshToken(response.user.id, response.refreshToken);
      try {
        this.requireEpoch(epoch);
        await this.prefs.setActiveUser(response.user, serverUrl);
      } catch (error) {
        await this.vault.deleteRefreshToken(response.user.id);
        throw error as Error;
      }
      this.user = response.user;
    });
  }

  private async updateUser(user: UserInfo, epoch: number): Promise<UserInfo> {
    this.validateUser(user);
    const serverUrl = this.api.getBaseUrl();
    await this.writeCredentials(async () => {
      this.requireEpoch(epoch);
      if (user.id !== this.prefs.getSnapshot().activeUserId) {
        throw this.invalidResponse();
      }
      await this.prefs.setActiveUser(user, serverUrl);
      this.user = user;
    });
    return user;
  }

  private clearSession(userId: string, epoch: number): Promise<void> {
    return this.writeCredentials(async () => {
      this.requireEpoch(epoch);
      this.user = null;
      try {
        if (userId.length > 0) {
          await this.vault.deleteRefreshToken(userId);
        }
      } finally {
        await this.prefs.setActiveUser(null);
      }
    });
  }

  private writeCredentials(operation: () => Promise<void>): Promise<void> {
    const write = this.credentialWrites.then(operation);
    this.credentialWrites = write.catch(() => {});
    return write;
  }

  private requireEpoch(epoch: number): void {
    if (epoch !== this.epoch) {
      throw new ApiError(0, 'session_changed', '会话已切换');
    }
  }

  private validateTokens(response: AuthTokenResponse): void {
    if (!response || typeof response.accessToken !== 'string' || response.accessToken.length === 0 ||
      typeof response.refreshToken !== 'string' || response.refreshToken.length === 0 ||
      !Number.isFinite(response.expiresInSeconds)) {
      throw this.invalidResponse();
    }
    this.validateUser(response.user);
  }

  private validateUser(user: UserInfo): void {
    if (!user || typeof user.id !== 'string' || user.id.length === 0 || typeof user.username !== 'string' ||
      typeof user.nickname !== 'string' || typeof user.role !== 'string' || typeof user.enabled !== 'boolean' ||
      typeof user.mustChangePassword !== 'boolean' || (user.lastLoginAt !== null && typeof user.lastLoginAt !== 'string') ||
      typeof user.createdAt !== 'string' || (user.roleKey !== undefined && typeof user.roleKey !== 'string') ||
      (user.roleName !== undefined && typeof user.roleName !== 'string') ||
      (user.permissions !== undefined && !Array.isArray(user.permissions))) {
      throw this.invalidResponse();
    }
  }

  private invalidResponse(): ApiError {
    return new ApiError(0, 'invalid_response', '认证接口返回了无效数据');
  }
}
