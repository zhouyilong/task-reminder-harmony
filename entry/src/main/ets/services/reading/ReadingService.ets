import { rcp } from '@kit.RemoteCommunicationKit';
import { isSha256Hex } from '../../common/chatFiles';
import {
  BookCreateRequest, BookPatch, LogCreateRequest, LogPatch, PlanCreateRequest, PlanPatch, ReaderCreateRequest,
  ReaderPatch, ReaderSnapshot, ReadingFileLookupRequest, ReadingInvite, ReadingInviteRequest, ReadingLogPage,
  ReadingMutation, ReadingPlanForRequest, ReadingReader, ReadingReaderList, ReadingUploadedFile, ReadingUser
} from '../../models/readingModels';
import { ApiClient, ApiError, ApiRequestOptions, BinaryHttpResponse } from '../http/ApiClient';
import {
  validateReadingInvite, validateReadingInvites, validateReadingLogPage, validateReadingMutation, validateReadingReader,
  validateReadingReaderList, validateReadingSnapshot, validateReadingUploadedFile, validateReadingUsers, validReadingId
} from './readingResponses';

const ROOT = '/reading';
const READERS = ROOT + '/readers';
const INVITES = ROOT + '/invites';
const FILES = ROOT + '/files';
const SNAPSHOT_REQUEST: ApiRequestOptions = { offloadLargeJson: true };
const COVER_REQUEST: ApiRequestOptions = { timeoutMs: 120000 };

function segment(value: string): string {
  if (!validReadingId(value)) {
    throw new ApiError(0, 'invalid_reading_id', '阅读数据标识无效');
  }
  return value;
}

function readerPath(id: string): string {
  return READERS + '/' + segment(id);
}

function coverHash(value: string): string {
  if (!isSha256Hex(value)) {
    throw new ApiError(0, 'invalid_reading_cover', '封面标识无效');
  }
  return value;
}

export class ReadingService {
  private readonly api: ApiClient;

  constructor(api: ApiClient) {
    this.api = api;
  }

  async listReaders(): Promise<ReadingReaderList> {
    return validateReadingReaderList(await this.api.getJson<ReadingReaderList>(READERS));
  }

  async createReader(request: ReaderCreateRequest): Promise<ReadingReader> {
    return validateReadingReader(await this.api.postJson<ReadingReader>(READERS, request), request.id);
  }

  async updateReader(id: string, patch: ReaderPatch): Promise<ReadingReader> {
    return validateReadingReader(await this.api.patchJson<ReadingReader>(readerPath(id), patch), id);
  }

  async deleteReader(id: string): Promise<null> {
    await this.api.deleteJson<void>(readerPath(id));
    return null;
  }

  async searchUsers(query: string, readerId?: string): Promise<ReadingUser[]> {
    const scope = readerId ? '&readerId=' + segment(readerId) : '';
    return validateReadingUsers(await this.api.getJson<ReadingUser[]>(
      ROOT + '/users?q=' + encodeURIComponent(query.trim()) + scope));
  }

  async inviteManagers(readerId: string, request: ReadingInviteRequest): Promise<ReadingInvite[]> {
    return validateReadingInvites(await this.api.postJson<ReadingInvite[]>(readerPath(readerId) + '/invites', request));
  }

  async requestPlanFor(request: ReadingPlanForRequest): Promise<ReadingInvite> {
    return validateReadingInvite(await this.api.postJson<ReadingInvite>(ROOT + '/plan-requests', request));
  }

  async acceptInvite(id: string): Promise<ReadingReader> {
    return validateReadingReader(await this.api.postJson<ReadingReader>(INVITES + '/' + segment(id) + '/accept'));
  }

  async declineInvite(id: string): Promise<null> {
    await this.api.postJson<void>(INVITES + '/' + segment(id) + '/decline');
    return null;
  }

  async cancelInvite(id: string): Promise<null> {
    await this.api.deleteJson<void>(INVITES + '/' + segment(id));
    return null;
  }

  async removeManager(readerId: string, userId: string): Promise<null> {
    await this.api.deleteJson<void>(readerPath(readerId) + '/managers/' + segment(userId));
    return null;
  }

  async getSnapshot(readerId: string): Promise<ReaderSnapshot> {
    return validateReadingSnapshot(await this.api.getJson<ReaderSnapshot>(readerPath(readerId) + '/snapshot',
      SNAPSHOT_REQUEST), readerId);
  }

  async getLogsByYear(readerId: string, year: number): Promise<ReadingLogPage> {
    if (!Number.isSafeInteger(year)) {
      throw new ApiError(0, 'invalid_reading_year', '年份无效');
    }
    return validateReadingLogPage(await this.api.getJson<ReadingLogPage>(readerPath(readerId) + '/logs?year=' + year,
      SNAPSHOT_REQUEST), year);
  }

  async createBook(readerId: string, request: BookCreateRequest): Promise<ReadingMutation> {
    return validateReadingMutation(await this.api.postJson<ReadingMutation>(
      readerPath(readerId) + '/books', request));
  }

  async updateBook(readerId: string, id: string, patch: BookPatch): Promise<ReadingMutation> {
    return validateReadingMutation(await this.api.patchJson<ReadingMutation>(
      readerPath(readerId) + '/books/' + segment(id), patch));
  }

  async deleteBook(readerId: string, id: string): Promise<ReadingMutation> {
    return validateReadingMutation(await this.api.deleteJson<ReadingMutation>(
      readerPath(readerId) + '/books/' + segment(id)));
  }

  async createPlan(readerId: string, request: PlanCreateRequest): Promise<ReadingMutation> {
    return validateReadingMutation(await this.api.postJson<ReadingMutation>(
      readerPath(readerId) + '/plans', request));
  }

  async updatePlan(readerId: string, id: string, patch: PlanPatch): Promise<ReadingMutation> {
    return validateReadingMutation(await this.api.patchJson<ReadingMutation>(
      readerPath(readerId) + '/plans/' + segment(id), patch));
  }

  async deletePlan(readerId: string, id: string): Promise<ReadingMutation> {
    return validateReadingMutation(await this.api.deleteJson<ReadingMutation>(
      readerPath(readerId) + '/plans/' + segment(id)));
  }

  async createLog(readerId: string, request: LogCreateRequest): Promise<ReadingMutation> {
    return validateReadingMutation(await this.api.postJson<ReadingMutation>(
      readerPath(readerId) + '/logs', request));
  }

  async updateLog(readerId: string, id: string, patch: LogPatch): Promise<ReadingMutation> {
    return validateReadingMutation(await this.api.patchJson<ReadingMutation>(
      readerPath(readerId) + '/logs/' + segment(id), patch));
  }

  async deleteLog(readerId: string, id: string): Promise<ReadingMutation> {
    return validateReadingMutation(await this.api.deleteJson<ReadingMutation>(
      readerPath(readerId) + '/logs/' + segment(id)));
  }

  async lookupFile(request: ReadingFileLookupRequest): Promise<ReadingUploadedFile | null> {
    coverHash(request.sha256);
    try {
      return validateReadingUploadedFile(await this.api.postJson<ReadingUploadedFile>(FILES + '/lookup', request));
    } catch (error) {
      if (error instanceof ApiError && error.statusCode === 404) {
        return null;
      }
      throw error as Error;
    }
  }

  async uploadFile(filePath: string, sha256: string, mime: string): Promise<ReadingUploadedFile> {
    const hash = coverHash(sha256);
    const extension = mime === 'image/webp' ? '.webp' : mime === 'image/png' ? '.png' : '.jpg';
    const file: rcp.FormFieldFileValue = { contentOrPath: filePath, remoteFileName: hash + extension, contentType: mime };
    const fields: rcp.MultipartFormFields = { 'sha256': hash, 'file': file };
    return validateReadingUploadedFile(await this.api.postFileMultipartJson<ReadingUploadedFile>(FILES, fields,
      COVER_REQUEST));
  }

  downloadFile(readerId: string, sha256: string): Promise<BinaryHttpResponse> {
    return this.api.getBinary(readerPath(readerId) + '/files/' + coverHash(sha256), COVER_REQUEST);
  }
}
