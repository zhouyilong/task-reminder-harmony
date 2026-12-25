// 家庭日历 REST 接口客户端（v3.2.27）。

import {
  FamilyActivityPage,
  FamilyBoardData,
  FamilyEntryCompleteRequest,
  FamilyEntryCreateRequest,
  FamilyEntryDeleteRequest,
  FamilyEntryPatchRequest,
  FamilyEntryRestoreRequest,
  FamilyEntrySplitRequest,
  FamilyMutation,
  FamilyOccurrencesResponse,
  FamilyPersonCreateRequest,
  FamilyPersonPatchRequest,
  FamilyTrash
} from '../../models/familyModels';
import { ApiClient, ApiError, ApiRequestOptions } from '../http/ApiClient';
import {
  validateFamilyActivityPage,
  validateFamilyBoard,
  validateFamilyMutation,
  validateFamilyOccurrences,
  validateFamilyTrash
} from './familyResponses';

const LARGE_JSON: ApiRequestOptions = { offloadLargeJson: true };

function segment(id: string): string {
  const trimmed = id.trim();
  if (trimmed.length === 0 || trimmed.includes('/') || trimmed.includes('?') || trimmed.includes('#')) {
    throw new ApiError(0, 'invalid_id', '标识无效');
  }
  return encodeURIComponent(trimmed);
}

function spaceBase(spaceId: string): string {
  return '/family/spaces/' + segment(spaceId);
}

export class FamilyService {
  private readonly api: ApiClient;

  constructor(api: ApiClient) {
    this.api = api;
  }

  async getSnapshot(spaceId: string): Promise<FamilyBoardData> {
    return validateFamilyBoard(
      await this.api.getJson<FamilyBoardData>(spaceBase(spaceId) + '/snapshot', LARGE_JSON)
    );
  }

  async getChanges(spaceId: string, afterSeq: number): Promise<FamilyBoardData> {
    const seq = Number.isSafeInteger(afterSeq) && afterSeq >= 0 ? afterSeq : 0;
    return validateFamilyBoard(
      await this.api.getJson<FamilyBoardData>(spaceBase(spaceId) + '/changes?after=' + seq.toString(), LARGE_JSON)
    );
  }

  async getOccurrences(spaceId: string, fromYmd: string, toYmd: string): Promise<FamilyOccurrencesResponse> {
    const query = '?from=' + encodeURIComponent(fromYmd) + '&to=' + encodeURIComponent(toYmd);
    return validateFamilyOccurrences(
      await this.api.getJson<FamilyOccurrencesResponse>(spaceBase(spaceId) + '/occurrences' + query, LARGE_JSON)
    );
  }

  async getTrash(spaceId: string): Promise<FamilyTrash> {
    return validateFamilyTrash(
      await this.api.getJson<FamilyTrash>(spaceBase(spaceId) + '/trash', LARGE_JSON)
    );
  }

  async listActivities(spaceId: string, beforeId?: number): Promise<FamilyActivityPage> {
    const query = beforeId !== undefined && Number.isSafeInteger(beforeId) && beforeId > 0 ?
      '?before=' + beforeId.toString() : '';
    return validateFamilyActivityPage(
      await this.api.getJson<FamilyActivityPage>(spaceBase(spaceId) + '/activities' + query)
    );
  }

  async createPerson(spaceId: string, request: FamilyPersonCreateRequest): Promise<FamilyMutation> {
    return validateFamilyMutation(
      await this.api.postJson<FamilyMutation>(spaceBase(spaceId) + '/people', request)
    );
  }

  async updatePerson(spaceId: string, personId: string, request: FamilyPersonPatchRequest): Promise<FamilyMutation> {
    return validateFamilyMutation(
      await this.api.patchJson<FamilyMutation>(spaceBase(spaceId) + '/people/' + segment(personId), request)
    );
  }

  async deletePerson(spaceId: string, personId: string): Promise<FamilyMutation> {
    return validateFamilyMutation(
      await this.api.deleteJson<FamilyMutation>(spaceBase(spaceId) + '/people/' + segment(personId))
    );
  }

  async createEntry(spaceId: string, request: FamilyEntryCreateRequest): Promise<FamilyMutation> {
    return validateFamilyMutation(
      await this.api.postJson<FamilyMutation>(spaceBase(spaceId) + '/entries', request)
    );
  }

  async updateEntry(spaceId: string, entryId: string, request: FamilyEntryPatchRequest): Promise<FamilyMutation> {
    return validateFamilyMutation(
      await this.api.patchJson<FamilyMutation>(spaceBase(spaceId) + '/entries/' + segment(entryId), request)
    );
  }

  async splitEntry(spaceId: string, entryId: string, request: FamilyEntrySplitRequest): Promise<FamilyMutation> {
    return validateFamilyMutation(
      await this.api.postJson<FamilyMutation>(spaceBase(spaceId) + '/entries/' + segment(entryId) + '/split', request)
    );
  }

  async deleteEntry(spaceId: string, entryId: string, request: FamilyEntryDeleteRequest): Promise<FamilyMutation> {
    return validateFamilyMutation(
      await this.api.postJson<FamilyMutation>(spaceBase(spaceId) + '/entries/' + segment(entryId) + '/delete', request)
    );
  }

  async restoreEntry(spaceId: string, entryId: string, request: FamilyEntryRestoreRequest = {}): Promise<FamilyMutation> {
    return validateFamilyMutation(
      await this.api.postJson<FamilyMutation>(spaceBase(spaceId) + '/entries/' + segment(entryId) + '/restore', request)
    );
  }

  async completeEntry(spaceId: string, entryId: string, request: FamilyEntryCompleteRequest): Promise<FamilyMutation> {
    return validateFamilyMutation(
      await this.api.postJson<FamilyMutation>(spaceBase(spaceId) + '/entries/' + segment(entryId) + '/complete', request)
    );
  }
}
