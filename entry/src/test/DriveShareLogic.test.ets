import { describe, expect, it } from '@ohos/hypium';
import {
  buildDriveShareLink, buildDriveShareText, driveShareInvalidReason, driveShareStatusLabel, formatDriveShareExpiry,
  isSharedImageNode, isValidDriveShareCode, normalizeDriveSharePassword, parseDriveShareText, parseDriveShareUrl,
  randomDriveSharePassword, sharedChildrenOf, sharedFolderChildCounts, sharedFolderPath, validateDriveSharePassword
} from '../main/ets/common/driveShareLogic';
import { DriveShare, SharedContent, SharedNode } from '../main/ets/models/driveModels';
import { validateDriveShares, validateSharedContent } from '../main/ets/services/drive/driveResponses';

function sampleShare(password: string | null = 'ab34', url: string | null = null): DriveShare {
  return {
    id: 'share-1',
    code: 'Ab12Cd34Ef',
    url: url,
    spaceKey: 'personal',
    spaceName: '我的微盘',
    title: '合同.pdf 等 2 项',
    itemCount: 2,
    liveCount: 2,
    folder: false,
    password: password,
    expiresAt: '2026-12-28T00:00:00Z',
    createdAt: '2026-12-21T00:00:00Z',
    status: 'active',
    viewCount: 3,
    downloadCount: 1,
    saveCount: 2
  };
}

export default function driveShareLogicTest(): void {
  describe('DriveShareLogic', (): void => {
    it('validatesPasswordAndCodeAndGeneratesSafeRandomCode', 0, (): void => {
      const rand = randomDriveSharePassword(() => 0);
      expect(rand).assertEqual('aaaa');
      expect(normalizeDriveSharePassword(' AbC1 ')).assertEqual('abc1');
      expect(validateDriveSharePassword('Ab12')).assertEqual('');
      expect(validateDriveSharePassword('12345678')).assertEqual('');
      expect(validateDriveSharePassword('abc').length > 0).assertTrue();
      expect(validateDriveSharePassword('123456789').length > 0).assertTrue();
      expect(validateDriveSharePassword('ab-1').length > 0).assertTrue();
      expect(isValidDriveShareCode('Ab12Cd34Ef')).assertTrue();
      expect(isValidDriveShareCode('Ab12Cd34E')).assertFalse();
      expect(isValidDriveShareCode('Ab12Cd34E/')).assertFalse();
    });

    it('buildsLinksAndParsesShareTextAndUrls', 0, (): void => {
      const share = sampleShare('k7m9', null);
      expect(buildDriveShareLink(share, 'https://pan.example.com/', false))
        .assertEqual('https://pan.example.com/s/Ab12Cd34Ef');
      expect(buildDriveShareLink(share, 'https://pan.example.com/', true))
        .assertEqual('https://pan.example.com/s/Ab12Cd34Ef?pwd=k7m9');
      const withCustomUrl = sampleShare('k7m9', 'https://cdn.example.com/s/Ab12Cd34Ef');
      expect(buildDriveShareLink(withCustomUrl, 'http://127.0.0.1:8080', true))
        .assertEqual('https://cdn.example.com/s/Ab12Cd34Ef?pwd=k7m9');

      const text = buildDriveShareText(share, 'https://pan.example.com', false);
      const parsed = parseDriveShareText(text);
      expect(parsed !== null).assertTrue();
      expect(parsed!.code).assertEqual('Ab12Cd34Ef');
      expect(parsed!.password).assertEqual('k7m9');

      const bare = parseDriveShareText('  Ab12Cd34Ef  ');
      expect(bare !== null).assertTrue();
      expect(bare!.code).assertEqual('Ab12Cd34Ef');
      expect(bare!.password).assertEqual('');

      const urlParsed = parseDriveShareUrl('https://pan.example.com/s/Ab12Cd34Ef?pwd=K7M9#top');
      expect(urlParsed !== null).assertTrue();
      expect(urlParsed!.code).assertEqual('Ab12Cd34Ef');
      expect(urlParsed!.password).assertEqual('k7m9');
      expect(parseDriveShareUrl('https://pan.example.com/other/Ab12Cd34Ef')).assertNull();
    });

    it('formatsExpiryStatusAndSharedTreeNavigation', 0, (): void => {
      const nowMs = new Date('2026-12-21T00:00:00Z').getTime();
      expect(formatDriveShareExpiry(null, nowMs)).assertEqual('永久有效');
      expect(formatDriveShareExpiry('2026-12-28T00:00:00Z', nowMs)).assertEqual('7 天后过期');
      expect(formatDriveShareExpiry('2026-12-21T05:30:00Z', nowMs)).assertEqual('6 小时后过期');
      expect(formatDriveShareExpiry('2026-12-20T23:59:59Z', nowMs)).assertEqual('已过期');
      expect(driveShareStatusLabel('active')).assertEqual('有效');
      expect(driveShareStatusLabel('expired')).assertEqual('已过期');
      expect(driveShareStatusLabel('invalid')).assertEqual('已失效');

      const invalid = sampleShare();
      invalid.status = 'invalid';
      invalid.liveCount = 0;
      expect(driveShareInvalidReason(invalid)).assertEqual('分享的文件已被删除');

      const nodes: SharedNode[] = [
        { id: 'f1', parentId: null, kind: 'folder', name: '目录', size: 0, mime: '', sha256: '', updatedAt: '2026-12-21T00:00:00Z' },
        { id: 'n1', parentId: 'f1', kind: 'file', name: '图.png', size: 120, mime: 'image/png', sha256: 'a'.repeat(64), updatedAt: '2026-12-21T00:00:00Z' }
      ];
      expect(sharedChildrenOf(nodes, null).length).assertEqual(1);
      expect(sharedFolderPath(nodes, 'f1').length).assertEqual(1);
      expect(sharedFolderChildCounts(nodes).get('f1')).assertEqual(1);
      expect(isSharedImageNode(nodes[1])).assertTrue();

      const validatedShares = validateDriveShares([sampleShare()]);
      expect(validatedShares.length).assertEqual(1);
      const content: SharedContent = {
        info: {
          code: 'Ab12Cd34Ef', title: '目录', sharerName: '小周',
          createdAt: '2026-12-21T00:00:00Z', expiresAt: null, needsPassword: false, status: 'active'
        },
        nodes: nodes,
        token: 'tok-123',
        own: true
      };
      expect(validateSharedContent(content).nodes.length).assertEqual(2);
    });
  });
}
