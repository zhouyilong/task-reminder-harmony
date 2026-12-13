import { describe, expect, it } from '@ohos/hypium';
import { rcp } from '@kit.RemoteCommunicationKit';
import { READING_COVER_MAX_BYTES } from '../main/ets/common/constants';
import { AppPrefs, normalizeSyncFeatures } from '../main/ets/data/prefs/AppPrefs';
import {
  BookPatch, LogPatch, PlanPatch, ReaderPatch, ReaderSnapshot, ReadingBook, ReadingInvite, ReadingLog, ReadingLogPage,
  ReadingMutation, ReadingReader, ReadingReaderList, ReadingUploadedFile, ReadingUser
} from '../main/ets/models/readingModels';
import { ApiClient, ApiError, ApiRequestOptions, BinaryHttpResponse } from '../main/ets/services/http/ApiClient';
import {
  parseReadingEvent, validateReadingInvite, validateReadingInvites, validateReadingLogPage, validateReadingMutation,
  validateReadingReader, validateReadingReaderList, validateReadingSnapshot, validateReadingUploadedFile,
  validateReadingUsers
} from '../main/ets/services/reading/readingResponses';
import { ReadingService } from '../main/ets/services/reading/ReadingService';
import { SseLineParser } from '../main/ets/services/sync/sseParser';

const HASH = 'ab'.repeat(32);
const TIME = '2026-12-12T10:00:00Z';

function reader(): ReadingReader {
  return {
    id: 'reader-1', kind: 'self', name: '小明', color: 'green', birthYear: null, selfUserId: 'u1',
    ownerId: 'u1', myRole: 'owner', version: 2, lastReadOn: null, createdAt: TIME
  };
}

function invite(): ReadingInvite {
  return {
    id: 'i1', kind: 'manage', readerId: 'reader-1', readerName: '小明', fromUserId: 'u1', fromName: '甲',
    toUserId: 'u2', toName: '乙', toUsername: 'user', status: 'pending', createdAt: TIME, expiresAt: TIME
  };
}

function snapshot(): ReaderSnapshot {
  return {
    reader: reader(), managers: [{ userId: 'u1', username: 'user', nickname: '甲', role: 'owner', joinedAt: TIME }],
    invites: [invite()], logsSince: '2025-11-01',
    books: [{
      id: 'b1', title: '书', author: '', totalPages: null, category: 'other', status: 'want', startedOn: null,
      finishedOn: null, rating: null, review: '', cover: { sha256: HASH, thumb: HASH }, createdBy: 'u1',
      createdAt: TIME, updatedAt: TIME
    }],
    plans: [{
      id: 'p1', title: '本月', period: 'month', startDate: '2026-12-01', endDate: '2026-12-31',
      dailyMinutes: 20, weeklyDays: null, books: [{ bookId: 'b1' }], note: '', createdBy: 'u1',
      createdByName: '甲', createdAt: TIME, updatedAt: TIME
    }],
    logs: [{
      id: 'l1', bookId: null, bookTitle: '', readOn: '2026-12-12', minutes: 10, pageTo: null, note: '',
      together: false, recordedBy: 'u1', recordedByName: '甲', createdAt: TIME
    }],
    activities: [{ id: 1, actorId: 'u1', actorName: '甲', summary: '添加图书', createdAt: TIME }]
  };
}

function expectInvalid(check: () => void): void {
  let code = '';
  try {
    check();
  } catch (error) {
    code = error instanceof ApiError ? error.code : 'unexpected';
  }
  expect(code).assertEqual('invalid_reading_response');
}

class ReadingTestApi extends ApiClient {
  path = '';
  body = '';
  offload = false;
  status = 200;
  response: Object = [];
  fields: rcp.MultipartFormFields | undefined = undefined;

  async getJson<T>(path: string, options?: ApiRequestOptions): Promise<T> {
    this.path = path;
    this.offload = options?.offloadLargeJson === true;
    return this.response as T;
  }

  async postJson<T>(path: string, body?: Object): Promise<T> {
    this.path = path;
    this.body = JSON.stringify(body);
    if (this.status !== 200) {
      throw new ApiError(this.status, 'failed', '失败');
    }
    return this.response as T;
  }

  async patchJson<T>(path: string, body: Object): Promise<T> {
    this.path = path;
    this.body = JSON.stringify(body);
    return this.response as T;
  }

  async deleteJson<T>(path: string): Promise<T> {
    this.path = path;
    return this.response as T;
  }

  async postFileMultipartJson<T>(path: string, fields: rcp.MultipartFormFields): Promise<T> {
    this.path = path;
    this.fields = fields;
    return this.response as T;
  }

  async getBinary(path: string): Promise<BinaryHttpResponse> {
    this.path = path;
    return { data: new ArrayBuffer(1), contentType: 'image/webp', contentSha256: HASH };
  }
}

export default function readingServiceTest(): void {
  describe('ReadingService', (): void => {
    it('defaultsAndNormalizesReadingCapabilities', 0, (): void => {
      expect(new AppPrefs().getSnapshot().readingFeatures.length).assertEqual(0);
      expect(normalizeSyncFeatures(undefined).length).assertEqual(0);
      expect(normalizeSyncFeatures([' reading.core ', '', 'reading.core']).join(',')).assertEqual('reading.core');
    });

    it('checksReaderListsInvitationsAndSearchResults', 0, (): void => {
      const list: ReadingReaderList = { readers: [reader()], invites: [invite()], sent: [] };
      expect(validateReadingReaderList(list).invites.length).assertEqual(1);
      expect(validateReadingReader(reader()).version).assertEqual(2);
      expect(validateReadingInvite(invite()).toUserId).assertEqual('u2');
      expect(validateReadingInvites([invite()]).length).assertEqual(1);
      const user: ReadingUser = { id: 'u1', username: 'name', nickname: '', manager: false, invited: true };
      expect(validateReadingUsers([user])[0].invited).assertTrue();
      list.readers[0].version = -1;
      expectInvalid(() => { validateReadingReaderList(list); });
      expectInvalid(() => { validateReadingReader(reader(), 'other'); });
      expectInvalid(() => { validateReadingInvites(JSON.parse('[null]') as ReadingInvite[]); });
      expectInvalid(() => { validateReadingUsers(JSON.parse('[{}]') as ReadingUser[]); });
      expectInvalid(() => { validateReadingReaderList(JSON.parse('{"readers":[],"invites":[]}') as ReadingReaderList); });
    });

    it('validatesNestedSnapshotsAndPreservesNewBookEnums', 0, (): void => {
      const data = snapshot();
      expect(validateReadingSnapshot(data, 'reader-1').logs.length).assertEqual(1);
      data.logsSince = '';
      expect(validateReadingSnapshot(data, 'reader-1').logsSince).assertEqual('');
      const future = JSON.parse(JSON.stringify(data.books[0]).replace('"want"', '"paused"')) as ReadingBook;
      data.books = [future];
      expect(String(validateReadingSnapshot(data, 'reader-1').books[0].status)).assertEqual('paused');
      expectInvalid(() => { validateReadingSnapshot(data, 'wrong'); });
      data.books[0].cover = { sha256: HASH, thumb: '../bad' };
      expectInvalid(() => { validateReadingSnapshot(data, 'reader-1'); });
      data.books = [];
      data.plans[0].books[0].due = '2026-02-29';
      expectInvalid(() => { validateReadingSnapshot(data, 'reader-1'); });
      data.plans = [];
      data.logs[0].minutes = 0;
      expectInvalid(() => { validateReadingSnapshot(data, 'reader-1'); });
      data.logs = [];
      data.activities[0].id = -1;
      expectInvalid(() => { validateReadingSnapshot(data, 'reader-1'); });
    });

    it('checksYearVersionsAndUploadedFiles', 0, (): void => {
      const page: ReadingLogPage = { year: 2026, logs: snapshot().logs };
      expect(validateReadingLogPage(page, 2026).logs.length).assertEqual(1);
      expectInvalid(() => { validateReadingLogPage(page, 2025); });
      page.logs = JSON.parse('[null]') as ReadingLog[];
      expectInvalid(() => { validateReadingLogPage(page, 2026); });
      expect(validateReadingMutation({ version: 0 }).version).assertEqual(0);
      expectInvalid(() => { validateReadingMutation({ version: 1.5 }); });
      expectInvalid(() => { validateReadingMutation(JSON.parse('{"version":"2"}') as ReadingMutation); });
      const file: ReadingUploadedFile = { sha256: HASH, size: 12, mime: 'image/png', deduplicated: false };
      expect(validateReadingUploadedFile(file).size).assertEqual(12);
      file.size = READING_COVER_MAX_BYTES + 1;
      expectInvalid(() => { validateReadingUploadedFile(file); });
      file.size = 1;
      file.sha256 = 'x';
      expectInvalid(() => { validateReadingUploadedFile(file); });
    });

    it('routesReaderManagerAndInvitationActions', 0, async (): Promise<void> => {
      const api = new ReadingTestApi();
      const service = new ReadingService(api);
      const list: ReadingReaderList = { readers: [reader()], invites: [], sent: [] };
      api.response = list;
      expect((await service.listReaders()).readers.length).assertEqual(1);
      expect(api.path).assertEqual('/reading/readers');
      api.response = reader();
      await service.createReader({ id: 'reader-1', name: '小明' });
      expect(api.path).assertEqual('/reading/readers');
      await service.acceptInvite('i1');
      expect(api.path).assertEqual('/reading/invites/i1/accept');
      api.response = [invite()];
      await service.inviteManagers('reader-1', { userIds: ['u2'] });
      expect(api.path).assertEqual('/reading/readers/reader-1/invites');
      expect(api.body).assertEqual('{"userIds":["u2"]}');
      api.response = invite();
      await service.requestPlanFor({ userId: 'u2' });
      expect(api.path).assertEqual('/reading/plan-requests');
      expect(api.body).assertEqual('{"userId":"u2"}');
      await service.declineInvite('i1');
      expect(api.path).assertEqual('/reading/invites/i1/decline');
      await service.cancelInvite('i1');
      expect(api.path).assertEqual('/reading/invites/i1');
      await service.removeManager('reader-1', 'u2');
      expect(api.path).assertEqual('/reading/readers/reader-1/managers/u2');
      await service.deleteReader('reader-1');
      expect(api.path).assertEqual('/reading/readers/reader-1');
    });

    it('omitsUndefinedAndKeepsExplicitNullInEveryPatch', 0, async (): Promise<void> => {
      const api = new ReadingTestApi();
      const service = new ReadingService(api);
      api.response = reader();
      const readerPatch: ReaderPatch = { birthYear: null, color: undefined };
      await service.updateReader('reader-1', readerPatch);
      expect(api.path).assertEqual('/reading/readers/reader-1');
      expect(api.body).assertEqual('{"birthYear":null}');
      const mutation: ReadingMutation = { version: 3 };
      api.response = mutation;
      const bookPatch: BookPatch = { title: undefined, cover: null, rating: null, totalPages: null, startedOn: null,
        finishedOn: null };
      await service.updateBook('reader-1', 'b1', bookPatch);
      expect(api.path).assertEqual('/reading/readers/reader-1/books/b1');
      expect(api.body).assertEqual('{"cover":null,"rating":null,"totalPages":null,"startedOn":null,"finishedOn":null}');
      const planPatch: PlanPatch = { dailyMinutes: null, weeklyDays: null, books: [], note: undefined };
      await service.updatePlan('reader-1', 'p1', planPatch);
      expect(api.body).assertEqual('{"dailyMinutes":null,"weeklyDays":null,"books":[]}');
      const logPatch: LogPatch = { bookId: null, pageTo: null, together: false, note: undefined };
      await service.updateLog('reader-1', 'l1', logPatch);
      expect(api.body).assertEqual('{"bookId":null,"pageTo":null,"together":false}');
    });

    it('usesScopedRoutesAndOffloadsBothLargeResponses', 0, async (): Promise<void> => {
      const api = new ReadingTestApi();
      const service = new ReadingService(api);
      await service.searchUsers(' A&B ', 'reader-1');
      expect(api.path).assertEqual('/reading/users?q=A%26B&readerId=reader-1');
      api.response = snapshot();
      await service.getSnapshot('reader-1');
      expect(api.path).assertEqual('/reading/readers/reader-1/snapshot');
      expect(api.offload).assertTrue();
      const page: ReadingLogPage = { year: 2026, logs: snapshot().logs };
      api.response = page;
      api.offload = false;
      await service.getLogsByYear('reader-1', 2026);
      expect(api.path).assertEqual('/reading/readers/reader-1/logs?year=2026');
      expect(api.offload).assertTrue();
      const mutation: ReadingMutation = { version: 4 };
      api.response = mutation;
      await service.createBook('reader-1', { id: 'b1', title: '小王子' });
      expect(api.path).assertEqual('/reading/readers/reader-1/books');
      await service.createPlan('reader-1', {
        id: 'p1', title: '计划', startDate: '2026-12-01', endDate: '2026-12-31', period: 'month'
      });
      expect(api.path).assertEqual('/reading/readers/reader-1/plans');
      await service.deleteBook('reader-1', 'b1');
      expect(api.path).assertEqual('/reading/readers/reader-1/books/b1');
      await service.deleteLog('reader-1', 'l1');
      expect(api.path).assertEqual('/reading/readers/reader-1/logs/l1');
      await service.createLog('reader-1', { id: 'l1', readOn: '2026-12-12', minutes: 30, finishBook: true });
      expect(api.path).assertEqual('/reading/readers/reader-1/logs');
      expect(api.body.includes('"finishBook":true')).assertTrue();
      expect((await service.deletePlan('reader-1', 'p1')).version).assertEqual(4);
      expect(api.path).assertEqual('/reading/readers/reader-1/plans/p1');
      let code = '';
      try {
        await service.deleteBook('../invalid', 'b1');
      } catch (error) {
        code = (error as ApiError).code;
      }
      expect(code).assertEqual('invalid_reading_id');
    });

    it('onlyTreatsLookup404AsMissAndUploadsBothFields', 0, async (): Promise<void> => {
      const api = new ReadingTestApi();
      const service = new ReadingService(api);
      api.status = 404;
      expect(await service.lookupFile({ sha256: HASH, size: 10 })).assertNull();
      expect(api.path).assertEqual('/reading/files/lookup');
      api.status = 403;
      let status = 0;
      try {
        await service.lookupFile({ sha256: HASH, size: 10 });
      } catch (error) {
        status = (error as ApiError).statusCode;
      }
      expect(status).assertEqual(403);
      const file: ReadingUploadedFile = { sha256: HASH, size: 10, mime: 'image/webp', deduplicated: false };
      api.response = file;
      await service.uploadFile('/cache/file', HASH, file.mime);
      expect(api.path).assertEqual('/reading/files');
      expect(api.fields?.['sha256']).assertEqual(HASH);
      expect((api.fields?.['file'] as rcp.FormFieldFileValue).remoteFileName).assertEqual(HASH + '.webp');
      await service.downloadFile('reader-1', HASH);
      expect(api.path).assertEqual('/reading/readers/reader-1/files/' + HASH);
    });

    it('parsesReadingFramesAndSkipsMalformedEvents', 0, (): void => {
      const parser = new SseLineParser();
      parser.pushText('event: reading\r\ndata: {"readerId":"r1",');
      const frames = parser.pushText('"version":4,"kind":"data"}\r\n\r\n');
      expect(frames[0].event).assertEqual('reading');
      expect(parseReadingEvent(frames[0].data)?.version).assertEqual(4);
      expect(parseReadingEvent('{"readerId":null,"version":0,"kind":"invite"}')?.kind).assertEqual('invite');
      expect(parseReadingEvent('{"readerId":"r1","version":0,"kind":"managers"}')?.kind).assertEqual('managers');
      expect(parseReadingEvent('{"readerId":"r1","version":3,"kind":"removed"}')?.readerId).assertEqual('r1');
      for (const data of ['{', 'null', '{}', '{"readerId":"r1","version":-1,"kind":"data"}',
        '{"readerId":"r1","version":1.1,"kind":"data"}', '{"readerId":"r1","version":1,"kind":"future"}',
        '{"readerId":null,"version":1,"kind":"data"}', '{"readerId":"../bad","version":0,"kind":"removed"}',
        '{"readerId":false,"version":0,"kind":"invite"}', '{"version":0,"kind":"invite"}']) {
        expect(parseReadingEvent(data)).assertNull();
      }
    });
  });
}
