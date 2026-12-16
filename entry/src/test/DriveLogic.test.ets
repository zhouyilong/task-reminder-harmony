import { describe, expect, it } from '@ohos/hypium';
import {
  driveChildrenOf, driveFileBadge, driveFileTone, driveFolderFileCounts, driveFolderPath, driveUsageRatio,
  driveUsageText, driveWithDescendants, formatDriveSize, isDriveImageNode, normalizeDriveNodeFileName,
  resolveDriveSendKind, searchDriveNodes, sortDriveNodes, splitDriveBatches, validateDriveNodeName
} from '../main/ets/common/driveLogic';
import { DriveNode, DriveSpace } from '../main/ets/models/driveModels';

function node(id: string, parent: string | null, size: number = 0, day: string = '01'): DriveNode {
  return {
    id: id, name: id, parentId: parent, kind: size > 0 ? 'file' : 'folder', size: size, createdByName: '我',
    createdAt: '2026-12-01T00:00:00Z', updatedAt: '2026-12-' + day + 'T00:00:00Z', canManage: true
  };
}

function names(nodes: DriveNode[]): string {
  return nodes.map<string>((item: DriveNode): string => item.name).join(',');
}

export default function driveLogicTest(): void {
  describe('DriveLogic', (): void => {
    const tree = [
      node('合同', null), node('2026', '合同'), node('a.pdf', '2026', 30),
      node('b10.txt', null, 10, '03'), node('b2.txt', null, 20, '02')
    ];

    it('sortsFoldersFirstAndKeepsOriginalOrderIntact', 0, (): void => {
      const roots = driveChildrenOf(tree, null);
      expect(names(sortDriveNodes(roots, 'name'))).assertEqual('合同,b2.txt,b10.txt');
      expect(names(sortDriveNodes(roots, 'size'))).assertEqual('合同,b2.txt,b10.txt');
      expect(names(sortDriveNodes(roots, 'time'))).assertEqual('合同,b10.txt,b2.txt');
      expect(names(roots)).assertEqual('合同,b10.txt,b2.txt');
      const ties = [node('x10', null, 5), node('x2', null, 5)];
      expect(names(sortDriveNodes(ties, 'time'))).assertEqual('x2,x10');
      expect(names(sortDriveNodes(ties, 'size'))).assertEqual('x2,x10');
    });

    it('walksAncestorsDescendantsAndCountsNestedFiles', 0, (): void => {
      expect(names(driveFolderPath(tree, '2026'))).assertEqual('合同,2026');
      expect(driveFolderPath(tree, '不存在').length).assertEqual(0);
      expect(driveFolderPath(tree, null).length).assertEqual(0);
      const found = driveWithDescendants(tree.slice().reverse(), ['合同']);
      expect(found.size).assertEqual(3);
      expect(found.has('a.pdf')).assertTrue();
      expect(driveFolderFileCounts(tree).get('合同')).assertEqual(1);
      expect(driveFolderFileCounts(tree).get('2026')).assertEqual(1);
      const loop = [node('x', 'y'), node('y', 'x'), node('f', 'x', 1)];
      expect(driveFolderPath(loop, 'x').length).assertEqual(2);
      expect(driveWithDescendants(loop, ['x']).size).assertEqual(3);
      expect(driveFolderFileCounts(loop).get('y')).assertEqual(1);
    });

    it('requiresEverySearchTermAcrossTheWholeSpace', 0, (): void => {
      expect(names(searchDriveNodes(tree, ' B  TXT '))).assertEqual('b10.txt,b2.txt');
      expect(names(searchDriveNodes(tree, 'PDF'))).assertEqual('a.pdf');
      expect(searchDriveNodes(tree, 'b pdf').length).assertEqual(0);
      expect(searchDriveNodes(tree, '   ').length).assertEqual(0);
    });

    it('validatesTypedNamesAndClipsUploadedNamesByCodePoint', 0, (): void => {
      expect(validateDriveNodeName('  合同 ')).assertEqual('');
      expect(validateDriveNodeName('🌿'.repeat(120))).assertEqual('');
      expect(validateDriveNodeName('🌿'.repeat(121))).assertEqual('名称不能超过 120 个字');
      for (const bad of ['', ' .. ', 'a/b', 'a\\b', 'a:b', 'a?b', 'a\nb', 'a\u0085b']) {
        expect(validateDriveNodeName(bad).length > 0).assertTrue();
      }
      expect(normalizeDriveNodeFileName('C:\\文档\\b.txt')).assertEqual('b.txt');
      expect(normalizeDriveNodeFileName('/a/...')).assertEqual('未命名文件');
      expect(normalizeDriveNodeFileName('🌿'.repeat(300) + '.docx')).assertEqual('🌿'.repeat(115) + '.docx');
      expect(normalizeDriveNodeFileName('长'.repeat(122) + '.' + 'a'.repeat(17))).assertEqual('长'.repeat(120));
    });

    it('usesExtensionForBadgeButServerMimeForPreviewAndSend', 0, (): void => {
      expect(driveFileTone('a.PDF')).assertEqual('rose');
      expect(driveFileTone('图.png')).assertEqual('cyan');
      expect(driveFileTone('表.xlsx')).assertEqual('green');
      expect(driveFileTone('无扩展名')).assertEqual('slate');
      expect(driveFileBadge('.hidden')).assertEqual('文件');
      expect(driveFileBadge('a.abcdef')).assertEqual('ABCD');
      const image = node('图片.txt', null, 10);
      image.file = {
        id: 'f', name: image.name, mime: 'image/png', size: 10, sha256: 'a'.repeat(64), available: true
      };
      expect(isDriveImageNode(image)).assertTrue();
      expect(resolveDriveSendKind(image, 10)).assertEqual('image');
      expect(resolveDriveSendKind(image, 9)).assertEqual('file');
      image.file.available = false;
      expect(isDriveImageNode(image)).assertFalse();
      expect(resolveDriveSendKind(image, 10)).assertEqual('file');
    });

    it('formatsCapacityAndLimitsRatio', 0, (): void => {
      const space: DriveSpace = {
        key: 'personal', name: '我的微盘', usedBytes: 1536, quotaBytes: 2147483648, fileCount: 1, version: 0
      };
      expect(driveUsageText(space)).assertEqual('已用 1.5 KB / 2 GB');
      expect(formatDriveSize(1610612736)).assertEqual('1.5 GB');
      space.quotaBytes = 1;
      expect(driveUsageRatio(space)).assertEqual(1);
      space.quotaBytes = 0;
      expect(driveUsageText(space)).assertEqual('已用 1.5 KB');
      expect(driveUsageRatio(space)).assertEqual(0);
    });

    it('splitsBatchesWithoutDroppingOrReorderingItems', 0, (): void => {
      const items: number[] = [];
      for (let i = 0; i < 205; i++) {
        items.push(i);
      }
      const batches = splitDriveBatches<number>(items);
      expect(batches.map<number>((batch: number[]): number => batch.length).join(',')).assertEqual('100,100,5');
      expect(batches[2][4]).assertEqual(204);
      expect(splitDriveBatches<number>(items, 0).length).assertEqual(3);
      expect(splitDriveBatches<number>(items, 50).length).assertEqual(5);
      expect(splitDriveBatches<string>([]).length).assertEqual(0);
    });
  });
}
