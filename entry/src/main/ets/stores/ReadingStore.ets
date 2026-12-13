import { AppStorageV2 } from '@kit.ArkUI';
import { READING_FEATURE_CORE } from '../common/constants';
import { unicodeLength } from '../common/inventoryLogic';
import { parseLargeJson } from '../common/largeJson';
import { Logger } from '../common/logger';
import { readingTimerMinutes } from '../common/readingLogic';
import { sha256Utf8Bytes } from '../common/recurringTodo';
import { now } from '../common/time';
import {
  BookCreateRequest, BookPatch, LogCreateRequest, LogPatch, PlanCreateRequest, PlanPatch, ReaderCreateRequest,
  ReaderPatch, ReaderSnapshot, ReadingActivity, ReadingBook, ReadingCover, ReadingDailyReminderRequest,
  ReadingEventPayload, ReadingInvite, ReadingLog, ReadingManager, ReadingMutation, ReadingPhase, ReadingPlan,
  ReadingReader, ReadingReaderList, ReadingTimerResult, ReadingUser
} from '../models/readingModels';
import { SyncRecurringTaskRow } from '../models/syncModels';
import { AppRuntime } from '../services/AppRuntime';
import { ApiError } from '../services/http/ApiClient';
import { validateReadingReaderList, validateReadingSnapshot } from '../services/reading/readingResponses';
import { ReadingService } from '../services/reading/ReadingService';
import { AppStore } from './AppStore';

const STORE_KEY = 'ReadingStore';
const SELECTED_READER = 'readingSelectedReader';

interface CachedSnapshot {
  snapshot: ReaderSnapshot;
  syncedAt: string;
}

class ReadingSession {
  readonly userId: string;
  readonly serverUrl: string;
  readonly prefsScope: string;
  readonly cachePrefix: string;
  selectedReaderId = '';
  queue: Promise<void> = Promise.resolve();

  constructor(userId: string, serverUrl: string) {
    this.userId = userId;
    this.serverUrl = serverUrl;
    this.prefsScope = JSON.stringify([serverUrl, userId]);
    const digest = sha256Utf8Bytes(serverUrl);
    let hex = '';
    for (let i = 0; i < 16; i++) {
      hex += digest[i].toString(16).padStart(2, '0');
    }
    this.cachePrefix = hex + '-';
  }
}

@ObservedV2
export class ReadingStore {
  @Trace phase: ReadingPhase = 'loading';
  @Trace online: boolean = false;
  @Trace syncing: boolean = false;
  @Trace syncedAt: string = '';
  @Trace error: string = '';
  @Trace readers: ReadingReader[] = [];
  @Trace invites: ReadingInvite[] = [];
  @Trace sent: ReadingInvite[] = [];
  @Trace currentReaderId: string = '';
  @Trace reader: ReadingReader | null = null;
  @Trace managers: ReadingManager[] = [];
  @Trace readerInvites: ReadingInvite[] = [];
  @Trace books: ReadingBook[] = [];
  @Trace plans: ReadingPlan[] = [];
  @Trace logs: ReadingLog[] = [];
  @Trace logsSince: string = '';
  @Trace activities: ReadingActivity[] = [];
  @Trace yearLogsMap: Record<number, ReadingLog[]> = {};
  @Trace yearLogsRevision: number = 0;
  @Trace coverCacheRevision: number = 0;
  @Trace dataVersion: number = 0;
  @Trace timerRunning: boolean = false;
  @Trace timerReaderId: string = '';
  @Trace timerBookId: string = '';
  @Trace timerStartedAtMs: number = 0;
  @Trace timerAccumulatedMs: number = 0;

  private session: ReadingSession | null = null;

  static obtain(): ReadingStore {
    return AppStorageV2.connect(ReadingStore, STORE_KEY, (): ReadingStore => new ReadingStore()) ?? new ReadingStore();
  }

  async init(forceReload: boolean = false): Promise<void> {
    const session = this.ensureSession();
    if (session === null) {
      this.phase = 'unsupported';
      return;
    }
    await this.enqueue<void>(session, async (): Promise<void> => {
      if (!forceReload && this.phase === 'ready' && this.online) {
        return;
      }
      this.phase = 'loading';
      const runtime = AppRuntime.getInstance();
      if (!runtime.getPrefs().getSnapshot().readingFeatures.includes(READING_FEATURE_CORE)) {
        const health = await runtime.checkHealth(session.serverUrl);
        this.requireCurrent(session);
        if (!health.readingFeatures?.includes(READING_FEATURE_CORE)) {
          this.phase = 'unsupported';
          return;
        }
      }
      await this.restoreSelection(session);
      this.requireCurrent(session);
      try {
        await this.reload(session, true);
      } catch (error) {
        this.requireCurrent(session);
        if (!(error instanceof ApiError) || error.code !== 'network_error') {
          throw error as Error;
        }
        this.recordFailure(session, error as Error);
        if (this.readers.length === 0) {
          await this.restoreList(session);
        }
        if (this.reader === null && this.readers.length > 0) {
          await this.select(session, this.pickReader(session));
        }
        this.requireCurrent(session);
        this.phase = this.reader === null ? 'error' : 'ready';
      }
    }, true).catch(() => {});
  }

  async openReader(readerId: string): Promise<void> {
    const session = this.requireSession();
    return this.enqueue<void>(session, async (): Promise<void> => {
      if (!this.hasReader(readerId)) {
        throw new Error('读者不可用');
      }
      await this.select(session, readerId);
      await this.refreshSnapshot(session);
    }, true);
  }

  async refreshCurrentReader(): Promise<void> {
    const session = this.requireSession();
    if (this.currentReaderId === '') {
      return this.init(true);
    }
    return this.enqueue<void>(session, (): Promise<void> => this.refreshSnapshot(session), true);
  }

  async refreshReaders(): Promise<void> {
    const session = this.requireSession();
    if (this.phase !== 'ready') {
      return this.init(true);
    }
    return this.enqueue<void>(session, (): Promise<void> => this.reload(session, !this.online), true);
  }

  async loadYear(year: number): Promise<void> {
    const session = this.requireSession();
    const id = this.currentReaderId;
    await this.enqueue<void>(session, async (): Promise<void> => {
      this.requireReader(id);
      let logs: ReadingLog[];
      if (this.logsSince !== '' && `${year}-01-01` >= this.logsSince) {
        logs = this.logs.filter((log: ReadingLog): boolean => log.readOn.startsWith(year + '-'));
      } else {
        logs = (await this.service().getLogsByYear(id, year)).logs;
        this.requireCurrent(session);
        this.requireReader(id);
      }
      this.yearLogsMap[year] = logs;
      this.yearLogsRevision++;
    });
  }

  async handleEvent(payload: ReadingEventPayload | null): Promise<void> {
    const runtime = AppRuntime.getInstance();
    if (!runtime.hasActiveAccount() || !runtime.getPrefs().getSnapshot().readingFeatures.includes(READING_FEATURE_CORE)) {
      return;
    }
    const session = this.requireSession();
    if (this.phase !== 'ready') {
      await this.init();
      if (payload === null || !this.isCurrent(session)) {
        return;
      }
    }
    await this.enqueue<void>(session, async (): Promise<void> => {
      if (payload?.kind === 'removed' && payload.readerId !== null) {
        this.forgetReader(session, payload.readerId);
      }
      if (payload?.kind === 'data') {
        if (payload.readerId === this.currentReaderId && (this.reader === null || this.reader.version < payload.version)) {
          await this.refreshSnapshot(session);
        }
        return;
      }
      await this.reload(session, payload === null || payload.kind === 'managers' || !this.online);
    }, true).catch(() => {});
  }

  reset(): void {
    this.session = null;
    this.phase = 'loading';
    this.online = false;
    this.syncing = false;
    this.error = '';
    this.readers = [];
    this.invites = [];
    this.sent = [];
    this.coverCacheRevision++;
    this.cancelTimer();
    this.clearReader();
  }

  isReadonly(): boolean {
    return this.phase !== 'ready' || !this.online || this.reader === null;
  }

  isCurrentOwner(): boolean {
    return this.reader?.myRole === 'owner';
  }

  getMyUserId(): string {
    return this.session?.userId ?? '';
  }

  getReaderLabel(reader: ReadingReader): string {
    return reader.selfUserId && reader.selfUserId === this.getMyUserId() ? '我' : reader.name;
  }

  getBadgeCount(): number {
    return this.invites.length;
  }

  getBookById(bookId: string | null): ReadingBook | null {
    return this.books.find((book: ReadingBook): boolean => book.id === bookId) ?? null;
  }

  canEditLog(log: ReadingLog): boolean {
    return !this.isReadonly() && (this.isCurrentOwner() || log.recordedBy === this.getMyUserId());
  }

  getYearLogs(year: number): ReadingLog[] {
    return this.yearLogsMap[year] ?? [];
  }

  getCachedCoverPath(sha256: string): string | null {
    return this.session === null ? null : AppRuntime.getInstance().getReadingCoverManager().getCachedCoverPath(sha256);
  }

  async ensureCoverPath(readerId: string, sha256: string): Promise<string> {
    const session = this.requireSession();
    if (!this.hasReader(readerId)) {
      throw new Error('读者不可用');
    }
    const cached = this.getCachedCoverPath(sha256);
    if (cached !== null) {
      return cached;
    }
    const path = await AppRuntime.getInstance().getReadingCoverManager().ensureDownloadedCover(readerId, sha256);
    this.requireCurrent(session);
    if (!this.hasReader(readerId)) {
      throw new Error('读者不可用');
    }
    this.coverCacheRevision++;
    return path;
  }

  async uploadCoverFromUri(uri: string): Promise<ReadingCover> {
    const session = this.requireSession();
    this.requireWritable();
    const id = this.currentReaderId;
    try {
      const cover = await AppRuntime.getInstance().getReadingCoverManager().compressAndUploadFromUri(uri);
      this.requireCurrent(session);
      this.requireReader(id);
      this.coverCacheRevision++;
      return cover;
    } catch (error) {
      this.recordFailure(session, error as Error);
      throw error as Error;
    }
  }

  async createDailyReminder(request: ReadingDailyReminderRequest): Promise<SyncRecurringTaskRow> {
    const session = this.requireSession();
    const result = await AppStore.obtain().createReadingDailyReminder(request);
    this.requireCurrent(session);
    return result;
  }

  getTimerElapsedMs(nowMs: number = now().getTime()): number {
    return this.timerAccumulatedMs + (this.timerRunning ? Math.max(0, nowMs - this.timerStartedAtMs) : 0);
  }

  startTimer(bookId: string = ''): void {
    this.requireSession();
    this.requireWritable();
    if (bookId && !this.getBookById(bookId)) {
      throw new Error('书籍不可用');
    }
    this.timerReaderId = this.currentReaderId;
    this.timerBookId = bookId;
    this.timerAccumulatedMs = 0;
    this.timerStartedAtMs = now().getTime();
    this.timerRunning = true;
  }

  pauseTimer(): void {
    if (this.timerRunning) {
      this.timerAccumulatedMs = this.getTimerElapsedMs();
      this.timerStartedAtMs = 0;
      this.timerRunning = false;
    }
  }

  resumeTimer(): void {
    if (!this.timerRunning && this.timerReaderId !== '') {
      this.timerStartedAtMs = now().getTime();
      this.timerRunning = true;
    }
  }

  // 计时可以跨读者切换，打卡时仍使用开始计时的读者和书。
  stopTimer(): ReadingTimerResult | null {
    if (!this.timerReaderId) {
      return null;
    }
    const result: ReadingTimerResult = {
      readerId: this.timerReaderId, bookId: this.timerBookId, minutes: readingTimerMinutes(this.getTimerElapsedMs())
    };
    this.cancelTimer();
    return result;
  }

  cancelTimer(): void {
    this.timerRunning = false;
    this.timerReaderId = '';
    this.timerBookId = '';
    this.timerStartedAtMs = 0;
    this.timerAccumulatedMs = 0;
  }

  createReader(request: ReaderCreateRequest): Promise<ReadingReader> {
    return this.runAccount<ReadingReader>((service: ReadingService): Promise<ReadingReader> => service.createReader(request),
      (session: ReadingSession, reader: ReadingReader): Promise<void> => this.reload(session, true, reader.id));
  }

  updateReader(id: string, patch: ReaderPatch): Promise<ReadingReader> {
    return this.runAccount<ReadingReader>((service: ReadingService): Promise<ReadingReader> =>
      service.updateReader(id, patch), (session: ReadingSession): Promise<void> =>
      this.reload(session, this.currentReaderId === id));
  }

  deleteReader(id: string): Promise<null> {
    return this.runAccount<null>((service: ReadingService): Promise<null> => service.deleteReader(id),
      (session: ReadingSession): Promise<void> => {
        this.forgetReader(session, id);
        return this.reload(session);
      });
  }

  async searchUsers(query: string, readerId?: string): Promise<ReadingUser[]> {
    if (unicodeLength(query.trim()) < 2) {
      return [];
    }
    return this.runAccount<ReadingUser[]>((service: ReadingService): Promise<ReadingUser[]> =>
      service.searchUsers(query, readerId));
  }

  inviteManagers(readerId: string, userIds: string[]): Promise<ReadingInvite[]> {
    return this.runAccount<ReadingInvite[]>((service: ReadingService): Promise<ReadingInvite[]> =>
      service.inviteManagers(readerId, { userIds: userIds }), (session: ReadingSession): Promise<void> =>
      this.reload(session, readerId === this.currentReaderId));
  }

  requestPlanFor(userId: string): Promise<ReadingInvite> {
    return this.runAccount<ReadingInvite>((service: ReadingService): Promise<ReadingInvite> =>
      service.requestPlanFor({ userId: userId }), (session: ReadingSession): Promise<void> => this.reload(session));
  }

  acceptInvite(id: string): Promise<ReadingReader> {
    return this.runAccount<ReadingReader>((service: ReadingService): Promise<ReadingReader> => service.acceptInvite(id),
      (session: ReadingSession, reader: ReadingReader): Promise<void> => {
        this.dismissInvite(id);
        return this.reload(session, true, reader.id);
      });
  }

  declineInvite(id: string): Promise<null> {
    return this.runAccount<null>((service: ReadingService): Promise<null> => service.declineInvite(id),
      (session: ReadingSession): Promise<void> => {
        this.dismissInvite(id);
        return this.reload(session);
      });
  }

  cancelInvite(id: string): Promise<null> {
    return this.runAccount<null>((service: ReadingService): Promise<null> => service.cancelInvite(id),
      (session: ReadingSession): Promise<void> => {
        this.sent = this.sent.filter((invite: ReadingInvite): boolean => invite.id !== id);
        this.readerInvites = this.readerInvites.filter((invite: ReadingInvite): boolean => invite.id !== id);
        return this.reload(session, true);
      });
  }

  removeManager(readerId: string, userId: string): Promise<null> {
    return this.runAccount<null>((service: ReadingService): Promise<null> => service.removeManager(readerId, userId),
      (session: ReadingSession): Promise<void> => {
        if (userId === session.userId) {
          this.forgetReader(session, readerId);
        }
        return this.reload(session, readerId === this.currentReaderId);
      });
  }

  createBook(request: BookCreateRequest): Promise<ReadingMutation> {
    return this.mutate((service: ReadingService, readerId: string): Promise<ReadingMutation> =>
      service.createBook(readerId, request));
  }

  updateBook(id: string, patch: BookPatch): Promise<ReadingMutation> {
    return this.mutate((service: ReadingService, readerId: string): Promise<ReadingMutation> =>
      service.updateBook(readerId, id, patch));
  }

  deleteBook(id: string): Promise<ReadingMutation> {
    return this.mutate((service: ReadingService, readerId: string): Promise<ReadingMutation> =>
      service.deleteBook(readerId, id));
  }

  createPlan(request: PlanCreateRequest): Promise<ReadingMutation> {
    return this.mutate((service: ReadingService, readerId: string): Promise<ReadingMutation> =>
      service.createPlan(readerId, request));
  }

  updatePlan(id: string, patch: PlanPatch): Promise<ReadingMutation> {
    return this.mutate((service: ReadingService, readerId: string): Promise<ReadingMutation> =>
      service.updatePlan(readerId, id, patch));
  }

  deletePlan(id: string): Promise<ReadingMutation> {
    return this.mutate((service: ReadingService, readerId: string): Promise<ReadingMutation> =>
      service.deletePlan(readerId, id));
  }

  createLog(request: LogCreateRequest): Promise<ReadingMutation> {
    return this.mutate((service: ReadingService, readerId: string): Promise<ReadingMutation> =>
      service.createLog(readerId, request));
  }

  updateLog(id: string, patch: LogPatch): Promise<ReadingMutation> {
    return this.mutate((service: ReadingService, readerId: string): Promise<ReadingMutation> =>
      service.updateLog(readerId, id, patch));
  }

  deleteLog(id: string): Promise<ReadingMutation> {
    return this.mutate((service: ReadingService, readerId: string): Promise<ReadingMutation> =>
      service.deleteLog(readerId, id));
  }

  private mutate(operation: (service: ReadingService, readerId: string) => Promise<ReadingMutation>):
    Promise<ReadingMutation> {
    const id = this.currentReaderId;
    return this.runAccount<ReadingMutation>((service: ReadingService): Promise<ReadingMutation> => {
      this.requireReader(id);
      return operation(service, id);
    }, async (session: ReadingSession, mutation: ReadingMutation): Promise<void> => {
      if (this.reader === null || this.reader.version < mutation.version) {
        await this.refreshSnapshot(session);
      }
    });
  }

  private async runAccount<T>(operation: (service: ReadingService) => Promise<T>,
    reconcile?: (session: ReadingSession, result: T) => Promise<void>): Promise<T> {
    const session = this.requireSession();
    return this.enqueue<T>(session, async (): Promise<T> => {
      this.requireWritable();
      const result = await operation(this.service());
      this.requireCurrent(session);
      if (reconcile !== undefined) {
        try {
          await reconcile(session, result);
        } catch (error) {
          // 写入已提交。后续刷新失败只提示刷新错误，避免重试已成功的写入。
          this.requireCurrent(session);
          this.recordFailure(session, error as Error);
        }
      }
      return result;
    }, reconcile !== undefined);
  }

  private enqueue<T>(session: ReadingSession, operation: () => Promise<T>, sync: boolean = false): Promise<T> {
    const next = session.queue.then<T>(async (): Promise<T> => {
      this.requireCurrent(session);
      if (sync) {
        this.syncing = true;
      }
      try {
        const result = await operation();
        this.requireCurrent(session);
        return result;
      } catch (error) {
        this.recordFailure(session, error as Error);
        throw error as Error;
      } finally {
        if (sync && this.isCurrent(session)) {
          this.syncing = false;
        }
      }
    });
    session.queue = next.then(() => {}, () => {});
    return next;
  }

  private recordFailure(session: ReadingSession, error: Error): void {
    if (this.isCurrent(session)) {
      if (error instanceof ApiError && error.code === 'network_error') {
        this.online = false;
      }
      this.error = error.message;
      this.phase = this.reader === null ? 'error' : 'ready';
    }
  }

  private async reload(session: ReadingSession, refresh: boolean = false, preferredId: string = '',
    missingId: string = ''): Promise<void> {
    this.requireCurrent(session);
    const list = await this.service().listReaders();
    this.requireCurrent(session);
    if (missingId !== '') {
      list.readers = list.readers.filter((entry: ReadingReader): boolean => entry.id !== missingId);
    }
    const allowed = new Set<string>(list.readers.map<string>((reader: ReadingReader): string => reader.id));
    for (const old of this.readers) {
      if (!allowed.has(old.id)) {
        this.removeSnapshot(session, old.id);
      }
    }
    if (this.timerReaderId && !allowed.has(this.timerReaderId)) {
      this.cancelTimer();
    }
    if (this.currentReaderId && !allowed.has(this.currentReaderId)) {
      this.clearReader();
    }
    this.readers = list.readers;
    this.invites = list.invites;
    this.sent = list.sent;
    this.online = true;
    this.error = '';
    this.saveList(session);
    this.changed();
    const id = allowed.has(preferredId) ? preferredId : this.pickReader(session);
    if (!id) {
      throw new Error('暂无可用的读者');
    }
    const needsSnapshot = refresh || this.reader === null || id !== this.currentReaderId ||
      list.readers.some((entry: ReadingReader): boolean =>
        entry.id === id && entry.version > (this.reader?.version ?? 0));
    if (needsSnapshot) {
      await this.select(session, id);
      await this.refreshSnapshot(session, missingId === '');
    }
  }

  private pickReader(session: ReadingSession): string {
    if (this.hasReader(this.currentReaderId)) {
      return this.currentReaderId;
    }
    return this.hasReader(session.selectedReaderId) ? session.selectedReaderId : this.readers[0]?.id ?? '';
  }

  private hasReader(id: string): boolean {
    return this.readers.some((reader: ReadingReader): boolean => reader.id === id);
  }

  private async select(session: ReadingSession, id: string): Promise<void> {
    this.requireCurrent(session);
    if (this.currentReaderId !== id) {
      this.clearReader();
      this.currentReaderId = id;
      session.selectedReaderId = id;
      AppRuntime.getInstance().getPrefs().writeWorkbenchJson(session.prefsScope, SELECTED_READER, JSON.stringify(id))
        .catch(() => Logger.warn(STORE_KEY, '保存读者偏好失败'));
    }
    if (this.reader === null) {
      await this.restoreSnapshot(session, id);
    }
  }

  private async refreshSnapshot(session: ReadingSession, retryMissing: boolean = true): Promise<void> {
    this.requireCurrent(session);
    const id = this.currentReaderId;
    try {
      const snapshot = await this.service().getSnapshot(id);
      this.requireCurrent(session);
      const cached: CachedSnapshot = { snapshot: snapshot, syncedAt: now().toISOString() };
      this.applySnapshot(cached);
      this.online = true;
      this.error = '';
      this.saveCache(session, 'reader-' + id, JSON.stringify(cached));
      this.saveList(session);
    } catch (error) {
      this.requireCurrent(session);
      if (error instanceof ApiError && error.statusCode === 404) {
        this.forgetReader(session, id);
        if (retryMissing) {
          await this.reload(session, true, '', id);
          return;
        }
      }
      this.online = false;
      this.recordFailure(session, error as Error);
    }
  }

  private applySnapshot(cached: CachedSnapshot): void {
    const snapshot = cached.snapshot;
    if (this.reader?.version !== snapshot.reader.version) {
      this.clearYearLogs();
    }
    this.reader = snapshot.reader;
    this.managers = snapshot.managers;
    this.readerInvites = snapshot.invites;
    this.books = snapshot.books;
    this.plans = snapshot.plans;
    this.logs = snapshot.logs;
    this.logsSince = snapshot.logsSince;
    this.activities = snapshot.activities;
    this.syncedAt = cached.syncedAt;
    this.readers = this.readers.map<ReadingReader>((entry: ReadingReader): ReadingReader =>
      entry.id === snapshot.reader.id ? snapshot.reader : entry);
    this.phase = 'ready';
    this.changed();
  }

  private clearYearLogs(): void {
    this.yearLogsMap = {};
    this.yearLogsRevision++;
  }

  private clearReader(): void {
    this.currentReaderId = '';
    this.reader = null;
    this.managers = [];
    this.readerInvites = [];
    this.books = [];
    this.plans = [];
    this.logs = [];
    this.logsSince = '';
    this.activities = [];
    this.syncedAt = '';
    this.clearYearLogs();
    this.changed();
  }

  private dismissInvite(id: string): void {
    this.invites = this.invites.filter((invite: ReadingInvite): boolean => invite.id !== id);
    this.changed();
  }

  private forgetReader(session: ReadingSession, id: string): void {
    this.readers = this.readers.filter((reader: ReadingReader): boolean => reader.id !== id);
    this.invites = this.invites.filter((invite: ReadingInvite): boolean => invite.readerId !== id);
    this.sent = this.sent.filter((invite: ReadingInvite): boolean => invite.readerId !== id);
    if (this.timerReaderId === id) {
      this.cancelTimer();
    }
    if (this.currentReaderId === id) {
      this.clearReader();
    }
    this.removeSnapshot(session, id);
    this.saveList(session);
    this.changed();
  }

  private changed(): void {
    this.dataVersion++;
    AppStore.obtain().setWorkbenchAppBadge('reading', this.invites.length);
  }

  private async restoreSelection(session: ReadingSession): Promise<void> {
    try {
      const raw = await AppRuntime.getInstance().getPrefs().readWorkbenchJson(session.prefsScope, SELECTED_READER);
      this.requireCurrent(session);
      const id = raw === '' ? '' : JSON.parse(raw) as string;
      session.selectedReaderId = typeof id === 'string' ? id : '';
    } catch (error) {
      this.requireCurrent(session);
    }
  }

  private async restoreList(session: ReadingSession): Promise<void> {
    try {
      const raw = await AppRuntime.getInstance().getReadingCacheManager().load(session.userId, session.cachePrefix + 'readers');
      this.requireCurrent(session);
      if (raw !== null) {
        this.readers = validateReadingReaderList(JSON.parse(raw) as ReadingReaderList).readers;
        this.changed();
      }
    } catch (error) {
      this.requireCurrent(session);
    }
  }

  private async restoreSnapshot(session: ReadingSession, id: string): Promise<void> {
    try {
      const raw = await AppRuntime.getInstance().getReadingCacheManager().load(session.userId,
        session.cachePrefix + 'reader-' + id);
      this.requireCurrent(session);
      if (raw !== null) {
        const cached = await parseLargeJson<CachedSnapshot | null>(raw);
        this.requireCurrent(session);
        if (cached !== null && typeof cached.syncedAt === 'string') {
          validateReadingSnapshot(cached.snapshot, id);
          this.applySnapshot(cached);
        }
      }
    } catch (error) {
      this.requireCurrent(session);
    }
  }

  private saveList(session: ReadingSession): void {
    // 邀请有时效，离线时不从缓存恢复待处理角标。
    const list: ReadingReaderList = { readers: this.readers, invites: [], sent: [] };
    this.saveCache(session, 'readers', JSON.stringify(list));
  }

  private saveCache(session: ReadingSession, key: string, json: string): void {
    AppRuntime.getInstance().getReadingCacheManager().save(session.userId, session.cachePrefix + key, json)
      .catch(() => Logger.warn(STORE_KEY, '保存阅读离线缓存失败'));
  }

  private removeSnapshot(session: ReadingSession, id: string): void {
    AppRuntime.getInstance().getReadingCacheManager().remove(session.userId, session.cachePrefix + 'reader-' + id)
      .catch(() => Logger.warn(STORE_KEY, '删除阅读离线缓存失败'));
  }

  private ensureSession(): ReadingSession | null {
    const runtime = AppRuntime.getInstance();
    const settings = runtime.getPrefs().getSnapshot();
    const current = this.session;
    if (current !== null) {
      if (runtime.hasActiveAccount() && current.userId === settings.activeUserId && current.serverUrl === settings.serverUrl) {
        return current;
      }
      this.reset();
    }
    if (!runtime.hasActiveAccount() || settings.activeUserId === '') {
      return null;
    }
    const session = new ReadingSession(settings.activeUserId, settings.serverUrl);
    this.session = session;
    return session;
  }

  private requireSession(): ReadingSession {
    const session = this.ensureSession();
    if (session === null) {
      throw new ApiError(401, 'auth_required', '请先登录云端账号');
    }
    return session;
  }

  private isCurrent(session: ReadingSession): boolean {
    return this.session === session && AppRuntime.getInstance().hasActiveAccount();
  }

  private requireCurrent(session: ReadingSession): void {
    if (!this.isCurrent(session)) {
      throw new ApiError(0, 'session_changed', '会话已切换');
    }
  }

  private requireReader(id: string): void {
    if (!id || this.currentReaderId !== id || this.reader === null) {
      throw new Error('当前读者已切换或尚未加载');
    }
  }

  private requireWritable(): void {
    if (this.isReadonly()) {
      throw new Error('当前阅读数据为只读');
    }
  }

  private service(): ReadingService {
    return AppRuntime.getInstance().getReadingService();
  }
}
