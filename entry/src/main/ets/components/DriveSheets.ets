import { fileUri } from '@kit.CoreFileKit';
import { formatFileSize } from '../common/chatFiles';
import {
  DRIVE_KIND_FILE, DRIVE_KIND_FOLDER, DRIVE_PERSONAL_KEY
} from '../common/constants';
import {
  driveChildrenOf, driveFileBadge, driveFileTone, driveFolderFileCounts, driveFolderPath, driveWithDescendants,
  formatDriveSize, isDriveImageNode, searchDriveNodes, sortDriveNodes, validateDriveNodeName
} from '../common/driveLogic';
import { ChatConversationSummary } from '../models/chatModels';
import {
  DriveImportNodeSource, DriveImportSource, DriveNode, DriveSnapshot, DriveSpace
} from '../models/driveModels';
import { ChatConversationKind } from '../models/kinds';
import { AppStore } from '../stores/AppStore';
import { DriveStore } from '../stores/DriveStore';
import { WorkbenchAppIcon } from './WorkbenchAppIcon';

export type DriveTargetMode = 'import' | 'move' | 'copy' | 'saveShare';

export function driveToneColor(tone: string): Resource {
  switch (tone) {
    case 'blue':
      return $r('app.color.wb_app_blue_bg');
    case 'violet':
      return $r('app.color.wb_app_violet_bg');
    case 'green':
      return $r('app.color.wb_app_green_bg');
    case 'amber':
      return $r('app.color.wb_app_amber_bg');
    case 'rose':
      return $r('app.color.wb_app_rose_bg');
    case 'cyan':
      return $r('app.color.wb_app_cyan_bg');
    case 'orange':
      return $r('app.color.wb_app_orange_bg');
    default:
      return $r('app.color.wb_app_slate_bg');
  }
}

export function driveSpaceKindLabel(space: DriveSpace): string {
  if (space.key === DRIVE_PERSONAL_KEY || space.conversationKind === ChatConversationKind.TRANSFER) {
    return '仅自己可见';
  }
  if (space.conversationKind === ChatConversationKind.DIRECT) {
    return '私聊共享';
  }
  if (space.conversationKind === ChatConversationKind.CHANNEL) {
    return '大厅共享';
  }
  return '群聊共享';
}

export function driveConversationShortLabel(item: ChatConversationSummary): string {
  if (item.kind === ChatConversationKind.DIRECT) {
    return '私聊';
  }
  if (item.kind === ChatConversationKind.CHANNEL) {
    return '公共';
  }
  return `${item.memberCount} 人`;
}

export function formatDriveShortTime(utcIso: string): string {
  if (!utcIso) {
    return '';
  }
  const date = new Date(utcIso);
  if (Number.isNaN(date.getTime())) {
    return utcIso.slice(0, 16).replace('T', ' ');
  }
  const nowDate = new Date();
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, '0');
  const d = String(date.getDate()).padStart(2, '0');
  const hh = String(date.getHours()).padStart(2, '0');
  const mm = String(date.getMinutes()).padStart(2, '0');
  if (y === nowDate.getFullYear()) {
    return `${m}-${d} ${hh}:${mm}`;
  }
  return `${y}-${m}-${d}`;
}

@ComponentV2
export struct DriveFileThumb {
  @Require @Param spaceKey: string;
  @Require @Param node: DriveNode;
  @Param thumbSize: number = 42;
  @Param radius: number = 10;

  @Local drive: DriveStore = DriveStore.obtain();
  @Local resolvedHash: string = '';
  @Local loading: boolean = false;
  @Local failed: boolean = false;

  aboutToAppear(): void {
    this.ensureThumb();
  }

  @Monitor('spaceKey', 'node')
  onNodeChanged(): void {
    this.resolvedHash = '';
    this.failed = false;
    this.ensureThumb();
  }

  private ensureThumb(): void {
    if (!isDriveImageNode(this.node) || this.loading) {
      return;
    }
    const file = this.node.file;
    if (!file) {
      return;
    }
    const thumbHash = file.thumbnailSha256 ?? '';
    if (thumbHash.length > 0 && this.drive.getCachedFilePath(thumbHash) !== null) {
      this.resolvedHash = thumbHash;
      return;
    }
    if (this.drive.getCachedFilePath(file.sha256) !== null) {
      this.resolvedHash = file.sha256;
      return;
    }
    this.loading = true;
    const key = this.spaceKey;
    const node = this.node;
    this.drive.resolveNodeImageHash(key, node, true)
      .then((hash: string) => {
        if (this.node.id === node.id && this.spaceKey === key) {
          this.resolvedHash = hash;
          this.failed = false;
        }
      })
      .catch(() => {
        if (this.node.id === node.id && this.spaceKey === key) {
          this.failed = true;
        }
      })
      .finally(() => {
        if (this.node.id === node.id && this.spaceKey === key) {
          this.loading = false;
        }
      });
  }

  private getImagePath(): string | null {
    const _rev = this.drive.fileCacheRevision;
    if (_rev < 0 || !isDriveImageNode(this.node) || this.failed) {
      return null;
    }
    const file = this.node.file;
    if (!file) {
      return null;
    }
    if (this.resolvedHash.length > 0) {
      const hit = this.drive.getCachedFilePath(this.resolvedHash);
      if (hit !== null) {
        return hit;
      }
    }
    if (file.thumbnailSha256) {
      const hit = this.drive.getCachedFilePath(file.thumbnailSha256);
      if (hit !== null) {
        return hit;
      }
    }
    return this.drive.getCachedFilePath(file.sha256);
  }

  build() {
    if (this.node.kind === DRIVE_KIND_FOLDER) {
      WorkbenchAppIcon({
        icon: 'folder',
        color: 'blue',
        iconSize: this.thumbSize
      })
    } else if (this.node.file && !this.node.file.available) {
      Stack({ alignContent: Alignment.Center }) {
        Text('清理')
          .fontSize(Math.max(10, Math.round(this.thumbSize * 0.26)))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_faint'))
      }
      .width(this.thumbSize)
      .height(this.thumbSize)
      .borderRadius(this.radius)
      .backgroundColor($r('app.color.bg_muted'))
    } else if (this.getImagePath() !== null) {
      Image(fileUri.getUriFromPath(this.getImagePath()!))
        .width(this.thumbSize)
        .height(this.thumbSize)
        .borderRadius(this.radius)
        .objectFit(ImageFit.Cover)
        .backgroundColor($r('app.color.bg_muted'))
    } else {
      Stack({ alignContent: Alignment.Center }) {
        Text(driveFileBadge(this.node.name))
          .fontSize(Math.max(10, Math.round(this.thumbSize * 0.25)))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.wb_app_icon_fg'))
          .maxLines(1)
      }
      .width(this.thumbSize)
      .height(this.thumbSize)
      .borderRadius(this.radius)
      .backgroundColor(driveToneColor(driveFileTone(this.node.name)))
    }
  }
}

@ComponentV2
export struct DriveTargetSheet {
  @Require @Param mode: DriveTargetMode;
  @Param title: string = '选择目标文件夹';
  @Param subtitle: string = '';
  @Param initialSpaceKey: string = '';
  @Param initialFolderId: string | null = null;
  @Param currentConversationId: string | null = null;
  @Param importSources: DriveImportSource[] = [];
  @Param moveNodeIds: string[] = [];
  @Param copyNodes: DriveNode[] = [];
  @Param copySourceSpaceKey: string = '';
  @Param saveShareCode: string = '';
  @Param saveSharePassword: string = '';
  @Param saveShareNodeIds: string[] = [];
  @Event onClose: () => void = () => {};
  @Event onDone: (message: string) => void = () => {};

  @Local store: AppStore = AppStore.obtain();
  @Local drive: DriveStore = DriveStore.obtain();
  @Local targetSpaceKey: string = '';
  @Local folderId: string | null = null;
  @Local snapshot: DriveSnapshot | null = null;
  @Local loading: boolean = false;
  @Local submitting: boolean = false;
  @Local errorText: string = '';
  @Local creatingFolder: boolean = false;
  @Local newFolderName: string = '';
  @Local newFolderError: string = '';

  aboutToAppear(): void {
    this.bootstrap().catch(() => {});
  }

  private allowSwitchSpace(): boolean {
    return this.mode !== 'move';
  }

  private async bootstrap(): Promise<void> {
    this.loading = true;
    this.errorText = '';
    try {
      if (this.drive.spaces.length === 0) {
        await this.drive.refreshSpaces();
      }
      let nextKey = this.initialSpaceKey;
      if (nextKey.length === 0) {
        nextKey = this.drive.getPreferredTargetSpace(this.currentConversationId);
      }
      if (!this.drive.spaces.some((item: DriveSpace): boolean => item.key === nextKey)) {
        nextKey = this.drive.spaces[0]?.key ?? DRIVE_PERSONAL_KEY;
      }
      this.targetSpaceKey = nextKey;
      this.folderId = this.mode === 'move' ? this.initialFolderId : null;
      await this.fetchSnapshot(nextKey);
    } catch (error) {
      this.errorText = (error as Error).message || '加载微盘目录失败';
    } finally {
      this.loading = false;
    }
  }

  private async fetchSnapshot(key: string): Promise<void> {
    this.loading = true;
    this.errorText = '';
    try {
      const snap = await this.drive.loadSnapshot(key);
      if (this.targetSpaceKey === key) {
        this.snapshot = snap;
        if (this.folderId !== null && !snap.nodes.some((n: DriveNode): boolean =>
          n.id === this.folderId && n.kind === DRIVE_KIND_FOLDER)) {
          this.folderId = null;
        }
      }
    } catch (error) {
      if (this.targetSpaceKey === key) {
        this.snapshot = this.drive.getSnapshotFor(key);
        this.errorText = (error as Error).message || '加载微盘目录失败';
      }
    } finally {
      if (this.targetSpaceKey === key) {
        this.loading = false;
      }
    }
  }

  private switchSpace(key: string): void {
    if (key === this.targetSpaceKey || this.submitting) {
      return;
    }
    this.targetSpaceKey = key;
    this.folderId = null;
    this.creatingFolder = false;
    this.newFolderName = '';
    this.newFolderError = '';
    this.fetchSnapshot(key).catch(() => {});
  }

  private getExcludedFolderIds(): Set<string> {
    if (this.mode !== 'move' || this.snapshot === null) {
      return new Set<string>();
    }
    return driveWithDescendants(this.snapshot.nodes, this.moveNodeIds);
  }

  private getCurrentFolders(): DriveNode[] {
    if (this.snapshot === null) {
      return [];
    }
    const excluded = this.getExcludedFolderIds();
    const children = driveChildrenOf(this.snapshot.nodes, this.folderId)
      .filter((item: DriveNode): boolean => item.kind === DRIVE_KIND_FOLDER && !excluded.has(item.id));
    return sortDriveNodes(children, 'name');
  }

  private getBreadcrumbs(): DriveNode[] {
    if (this.snapshot === null || this.folderId === null) {
      return [];
    }
    return driveFolderPath(this.snapshot.nodes, this.folderId);
  }

  private getCurrentSpaceName(): string {
    const found = this.drive.spaces.find((item: DriveSpace): boolean => item.key === this.targetSpaceKey);
    return found ? found.name : (this.targetSpaceKey === DRIVE_PERSONAL_KEY ? '我的微盘' : '当前微盘');
  }

  private getConfirmLabel(): string {
    if (this.submitting) {
      return '正在处理…';
    }
    if (this.mode === 'move') {
      return '移动到此处';
    }
    if (this.mode === 'copy') {
      return '复制到此处';
    }
    if (this.mode === 'saveShare') {
      return '保存到此处';
    }
    return '存入此处';
  }

  private async submitCreateFolder(): Promise<void> {
    const err = validateDriveNodeName(this.newFolderName);
    if (err.length > 0) {
      this.newFolderError = err;
      return;
    }
    this.submitting = true;
    this.newFolderError = '';
    try {
      const mutation = await this.drive.createFolder(this.targetSpaceKey, this.folderId, this.newFolderName.trim());
      this.creatingFolder = false;
      this.newFolderName = '';
      await this.fetchSnapshot(this.targetSpaceKey);
      if (mutation.ids.length > 0) {
        this.folderId = mutation.ids[0];
      }
    } catch (error) {
      this.newFolderError = (error as Error).message || '新建文件夹失败';
    } finally {
      this.submitting = false;
    }
  }

  private async submit(): Promise<void> {
    if (this.submitting || this.targetSpaceKey.length === 0) {
      return;
    }
    this.submitting = true;
    this.errorText = '';
    try {
      if (this.mode === 'move') {
        await this.drive.moveNodes(this.targetSpaceKey, this.moveNodeIds, this.folderId);
        this.onDone('已移动到目标文件夹');
      } else if (this.mode === 'copy') {
        const sources: DriveImportSource[] = [];
        for (const node of this.copyNodes) {
          if (node.kind === DRIVE_KIND_FILE) {
            const source: DriveImportNodeSource = {
              type: 'node',
              spaceKey: this.copySourceSpaceKey,
              nodeId: node.id
            };
            sources.push(source);
          }
        }
        if (sources.length === 0) {
          this.errorText = '仅支持复制文件项';
          return;
        }
        await this.drive.importFiles(this.targetSpaceKey, this.folderId, sources);
        this.onDone(`已复制到「${this.getCurrentSpaceName()}」`);
      } else if (this.mode === 'saveShare') {
        if (this.saveShareCode.length === 0) {
          this.errorText = '分享信息无效';
          return;
        }
        await this.drive.saveShared(this.targetSpaceKey, this.folderId, this.saveShareCode, this.saveSharePassword,
          this.saveShareNodeIds);
        this.drive.rememberTargetSpace(this.targetSpaceKey);
        this.onDone(`已保存到「${this.getCurrentSpaceName()}」`);
      } else {
        if (this.importSources.length === 0) {
          this.errorText = '没有可存入的文件';
          return;
        }
        await this.drive.importFiles(this.targetSpaceKey, this.folderId, this.importSources);
        this.drive.rememberTargetSpace(this.targetSpaceKey);
        this.onDone(`已存入「${this.getCurrentSpaceName()}」`);
      }
      this.onClose();
    } catch (error) {
      this.errorText = (error as Error).message || '操作失败，请重试';
    } finally {
      this.submitting = false;
    }
  }

  build() {
    Column() {
      // 标题栏
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(this.title)
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          if (this.subtitle.length > 0) {
            Text(this.subtitle)
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text('关闭')
          .fontSize(14)
          .fontColor($r('app.color.text_muted'))
          .padding({ left: 8, right: 4, top: 4, bottom: 4 })
          .onClick(() => {
            if (!this.submitting) {
              this.onClose();
            }
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 10 })

      // 空间切换条
      if (this.allowSwitchSpace() && this.drive.spaces.length > 0) {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.drive.spaces, (space: DriveSpace) => {
              Text(space.name)
                .fontSize(12)
                .fontWeight(this.targetSpaceKey === space.key ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.targetSpaceKey === space.key ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .borderRadius(999)
                .backgroundColor(this.targetSpaceKey === space.key ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                .border({
                  width: 1,
                  color: this.targetSpaceKey === space.key ? $r('app.color.brand_border') : Color.Transparent
                })
                .onClick(() => {
                  this.switchSpace(space.key);
                })
            }, (space: DriveSpace): string => space.key)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .margin({ bottom: 8 })
      }

      // 面包屑 + 新建文件夹按钮
      Row({ space: 8 }) {
        Scroll() {
          Row({ space: 4 }) {
            Text(this.getCurrentSpaceName())
              .fontSize(12)
              .fontWeight(this.folderId === null ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(this.folderId === null ? $r('app.color.text_title') : $r('app.color.brand_text'))
              .onClick(() => {
                this.folderId = null;
              })

            ForEach(this.getBreadcrumbs(), (crumb: DriveNode, index: number) => {
              Row({ space: 4 }) {
                Text('/')
                  .fontSize(12)
                  .fontColor($r('app.color.text_faint'))
                Text(crumb.name)
                  .fontSize(12)
                  .fontWeight(index === this.getBreadcrumbs().length - 1 ? FontWeight.Bold : FontWeight.Normal)
                  .fontColor(index === this.getBreadcrumbs().length - 1 ? $r('app.color.text_title') : $r('app.color.brand_text'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 120 })
                  .onClick(() => {
                    this.folderId = crumb.id;
                  })
              }
            }, (crumb: DriveNode): string => crumb.id)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .layoutWeight(1)

        Text(this.creatingFolder ? '取消新建' : '+ 新建文件夹')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.brand_text'))
          .onClick(() => {
            this.creatingFolder = !this.creatingFolder;
            this.newFolderName = '';
            this.newFolderError = '';
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 6, bottom: 8 })
      .backgroundColor($r('app.color.bg_muted'))

      // 内联新建文件夹输入区
      if (this.creatingFolder) {
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            TextInput({ placeholder: '输入新文件夹名称', text: this.newFolderName })
              .layoutWeight(1)
              .height(38)
              .fontSize(13)
              .fontColor($r('app.color.text_primary'))
              .placeholderColor($r('app.color.text_faint'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(10)
              .padding({ left: 12, right: 12 })
              .onChange((val: string) => {
                this.newFolderName = val;
                this.newFolderError = val.trim().length > 0 ? validateDriveNodeName(val) : '';
              })

            Button('创建')
              .type(ButtonType.Capsule)
              .height(34)
              .fontSize(12)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .enabled(!this.submitting && this.newFolderName.trim().length > 0 && this.newFolderError.length === 0)
              .onClick(() => {
                this.submitCreateFolder().catch(() => {});
              })
          }
          if (this.newFolderError.length > 0) {
            Text(this.newFolderError)
              .fontSize(11)
              .fontColor($r('app.color.semantic_danger_text'))
              .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 10 })
        .backgroundColor($r('app.color.bg_surface'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })
      }

      // 文件夹列表
      if (this.loading) {
        Column({ space: 8 }) {
          LoadingProgress().width(28).height(28).color($r('app.color.brand_primary'))
          Text('正在加载目录…')
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.getCurrentFolders().length === 0) {
        Column({ space: 6 }) {
          Text('当前目录下没有子文件夹')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
          Text('可直接保存到当前目录，或点击右上角新建文件夹')
            .fontSize(12)
            .fontColor($r('app.color.text_faint'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding(24)
      } else {
        List({ space: 8 }) {
          ForEach(this.getCurrentFolders(), (folder: DriveNode) => {
            ListItem() {
              Row({ space: 12 }) {
                WorkbenchAppIcon({ icon: 'folder', color: 'blue', iconSize: 36 })
                Column({ space: 2 }) {
                  Text(folder.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_title'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(`更新于 ${formatDriveShortTime(folder.updatedAt)}`)
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Text('进入 ›')
                  .fontSize(12)
                  .fontColor($r('app.color.brand_text'))
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .onClick(() => {
                this.folderId = folder.id;
              })
            }
          }, (folder: DriveNode): string => folder.id)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
      }

      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize(12)
          .fontColor($r('app.color.semantic_danger_text'))
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 6 })
      }

      // 底部确认区
      Row({ space: 10 }) {
        Button('取消')
          .type(ButtonType.Capsule)
          .height(42)
          .layoutWeight(1)
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_muted'))
          .enabled(!this.submitting)
          .onClick(() => {
            this.onClose();
          })

        Button(this.getConfirmLabel())
          .type(ButtonType.Capsule)
          .height(42)
          .layoutWeight(2)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .enabled(!this.submitting && !this.loading && this.targetSpaceKey.length > 0)
          .onClick(() => {
            this.submit().catch(() => {});
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: Math.max(16, this.store.bottomAvoidVp + 10) })
      .backgroundColor($r('app.color.bg_base'))
      .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
  }
}

@ComponentV2
export struct DriveSendToChatSheet {
  @Require @Param nodes: DriveNode[];
  @Param initialConversationId: string = '';
  @Event onClose: () => void = () => {};
  @Event onDone: (conversationName: string, count: number) => void = () => {};

  @Local store: AppStore = AppStore.obtain();
  @Local keyword: string = '';
  @Local targetId: string = '';
  @Local sending: boolean = false;
  @Local errorText: string = '';

  aboutToAppear(): void {
    this.targetId = this.initialConversationId;
    if (this.store.conversations.length === 0) {
      this.store.refreshConversations().catch(() => {});
    }
  }

  private getUsableConversations(): ChatConversationSummary[] {
    const kw = this.keyword.trim().toLowerCase();
    return this.store.conversations.filter((item: ChatConversationSummary): boolean => {
      if (item.kind === ChatConversationKind.DIRECT && (item.peer === undefined || item.peer === null)) {
        return false;
      }
      if (kw.length === 0) {
        return true;
      }
      const peerName = item.peer?.username?.toLowerCase() ?? '';
      return item.name.toLowerCase().includes(kw) || peerName.includes(kw);
    });
  }

  private getSelectedConversation(): ChatConversationSummary | null {
    return this.getUsableConversations().find((item: ChatConversationSummary): boolean =>
      item.id === this.targetId) ?? null;
  }

  private getSummaryNames(): string {
    return this.nodes.map<string>((n: DriveNode): string => n.name).join('、');
  }

  private async submit(): Promise<void> {
    const target = this.getSelectedConversation();
    if (target === null || this.sending) {
      return;
    }
    this.sending = true;
    this.errorText = '';
    try {
      const queued = await this.store.sendDriveNodesToConversation(target.id, this.nodes);
      if (queued === 0) {
        this.errorText = '选中的文件当前不可用';
        return;
      }
      this.onDone(target.name, queued);
      this.onClose();
    } catch (error) {
      this.errorText = (error as Error).message || '发送到聊天失败';
    } finally {
      this.sending = false;
    }
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(this.nodes.length > 1 ? `发送 ${this.nodes.length} 个文件到聊天` : '发送到聊天')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Text(this.getSummaryNames())
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text('关闭')
          .fontSize(14)
          .fontColor($r('app.color.text_muted'))
          .onClick(() => {
            if (!this.sending) {
              this.onClose();
            }
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 10 })

      TextInput({ placeholder: '搜索会话名称或用户名', text: this.keyword })
        .width('100%')
        .height(40)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_faint'))
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(999)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .padding({ left: 14, right: 14 })
        .margin({ left: 16, right: 16, bottom: 10 })
        .onChange((val: string) => {
          this.keyword = val;
        })

      if (this.getUsableConversations().length === 0) {
        Column() {
          Text('没有匹配的会话')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List({ space: 8 }) {
          ForEach(this.getUsableConversations(), (item: ChatConversationSummary) => {
            ListItem() {
              Row({ space: 10 }) {
                Column({ space: 2 }) {
                  Text(item.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_title'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(driveConversationShortLabel(item))
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (this.targetId === item.id) {
                  Text('已选')
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.brand_text'))
                }
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 12, bottom: 12 })
              .backgroundColor(this.targetId === item.id ? $r('app.color.brand_soft') : $r('app.color.bg_surface'))
              .borderRadius(12)
              .border({
                width: 1,
                color: this.targetId === item.id ? $r('app.color.brand_border') : $r('app.color.border_subtle')
              })
              .onClick(() => {
                if (!this.sending) {
                  this.targetId = item.id;
                }
              })
            }
          }, (item: ChatConversationSummary): string => item.id)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 12 })
      }

      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize(12)
          .fontColor($r('app.color.semantic_danger_text'))
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 6 })
      }

      Row({ space: 10 }) {
        Button('取消')
          .type(ButtonType.Capsule)
          .height(42)
          .layoutWeight(1)
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_muted'))
          .enabled(!this.sending)
          .onClick(() => {
            this.onClose();
          })

        Button(this.sending ? '发送中…' : (this.getSelectedConversation() !== null ?
          `发送给 ${this.getSelectedConversation()!.name}` : '请选择会话'))
          .type(ButtonType.Capsule)
          .height(42)
          .layoutWeight(2)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .enabled(!this.sending && this.getSelectedConversation() !== null)
          .onClick(() => {
            this.submit().catch(() => {});
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: Math.max(16, this.store.bottomAvoidVp + 10) })
      .backgroundColor($r('app.color.bg_base'))
      .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
  }
}

@ComponentV2
export struct DrivePickerSheet {
  @Require @Param initialSpaceKey: string;
  @Event onClose: () => void = () => {};
  @Event onConfirm: (nodes: DriveNode[]) => void = () => {};

  @Local store: AppStore = AppStore.obtain();
  @Local drive: DriveStore = DriveStore.obtain();
  @Local spaceKey: string = '';
  @Local folderId: string | null = null;
  @Local snapshot: DriveSnapshot | null = null;
  @Local query: string = '';
  @Local selectedIds: string[] = [];
  @Local loading: boolean = false;
  @Local errorText: string = '';

  aboutToAppear(): void {
    this.bootstrap().catch(() => {});
  }

  private async bootstrap(): Promise<void> {
    this.loading = true;
    this.errorText = '';
    try {
      if (this.drive.spaces.length === 0) {
        await this.drive.refreshSpaces();
      }
      let nextKey = this.initialSpaceKey;
      if (!this.drive.spaces.some((item: DriveSpace): boolean => item.key === nextKey)) {
        nextKey = this.drive.spaces[0]?.key ?? DRIVE_PERSONAL_KEY;
      }
      this.spaceKey = nextKey;
      await this.fetchSnapshot(nextKey);
    } catch (error) {
      this.errorText = (error as Error).message || '加载微盘失败';
    } finally {
      this.loading = false;
    }
  }

  private async fetchSnapshot(key: string): Promise<void> {
    this.loading = true;
    this.errorText = '';
    try {
      const snap = await this.drive.loadSnapshot(key);
      if (this.spaceKey === key) {
        this.snapshot = snap;
      }
    } catch (error) {
      if (this.spaceKey === key) {
        this.snapshot = this.drive.getSnapshotFor(key);
        this.errorText = (error as Error).message || '加载微盘失败';
      }
    } finally {
      if (this.spaceKey === key) {
        this.loading = false;
      }
    }
  }

  private switchSpace(key: string): void {
    if (key === this.spaceKey) {
      return;
    }
    this.spaceKey = key;
    this.folderId = null;
    this.query = '';
    this.selectedIds = [];
    this.fetchSnapshot(key).catch(() => {});
  }

  private getVisibleNodes(): DriveNode[] {
    if (this.snapshot === null) {
      return [];
    }
    const list = this.query.trim().length > 0 ?
      searchDriveNodes(this.snapshot.nodes, this.query) :
      driveChildrenOf(this.snapshot.nodes, this.folderId);
    return sortDriveNodes(list, 'time');
  }

  private getBreadcrumbs(): DriveNode[] {
    if (this.snapshot === null || this.folderId === null) {
      return [];
    }
    return driveFolderPath(this.snapshot.nodes, this.folderId);
  }

  private getFolderCount(id: string): number {
    if (this.snapshot === null) {
      return 0;
    }
    return driveFolderFileCounts(this.snapshot.nodes).get(id) ?? 0;
  }

  private isSelectable(node: DriveNode): boolean {
    return node.kind === DRIVE_KIND_FILE && node.file?.available === true;
  }

  private toggleNode(node: DriveNode): void {
    if (node.kind === DRIVE_KIND_FOLDER) {
      this.folderId = node.id;
      this.query = '';
      return;
    }
    if (!this.isSelectable(node)) {
      this.store.showToast('该文件已被清理，无法发送');
      return;
    }
    if (this.selectedIds.includes(node.id)) {
      this.selectedIds = this.selectedIds.filter((id: string): boolean => id !== node.id);
    } else {
      if (this.selectedIds.length >= 9) {
        this.store.showToast('单次最多选择 9 个文件');
        return;
      }
      this.selectedIds = this.selectedIds.concat(node.id);
    }
  }

  private submit(): void {
    if (this.snapshot === null || this.selectedIds.length === 0) {
      return;
    }
    const chosen: DriveNode[] = [];
    for (const id of this.selectedIds) {
      const found = this.snapshot.nodes.find((node: DriveNode): boolean => node.id === id);
      if (found && this.isSelectable(found)) {
        chosen.push(found);
      }
    }
    if (chosen.length === 0) {
      return;
    }
    this.onConfirm(chosen);
    this.onClose();
  }

  private getCurrentSpaceName(): string {
    const found = this.drive.spaces.find((item: DriveSpace): boolean => item.key === this.spaceKey);
    return found ? found.name : '微盘';
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('从微盘选择文件')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Text('直接引用云端文件，无需重新上传')
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text('关闭')
          .fontSize(14)
          .fontColor($r('app.color.text_muted'))
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 10 })

      // 空间切换
      if (this.drive.spaces.length > 0) {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.drive.spaces, (space: DriveSpace) => {
              Text(space.name)
                .fontSize(12)
                .fontWeight(this.spaceKey === space.key ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.spaceKey === space.key ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .borderRadius(999)
                .backgroundColor(this.spaceKey === space.key ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                .border({
                  width: 1,
                  color: this.spaceKey === space.key ? $r('app.color.brand_border') : Color.Transparent
                })
                .onClick(() => {
                  this.switchSpace(space.key);
                })
            }, (space: DriveSpace): string => space.key)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .margin({ bottom: 8 })
      }

      // 搜索框
      Row({ space: 8 }) {
        TextInput({ placeholder: '搜索当前微盘中的文件', text: this.query })
          .layoutWeight(1)
          .height(38)
          .fontSize(13)
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_faint'))
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(999)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .padding({ left: 14, right: 14 })
          .onChange((val: string) => {
            this.query = val;
          })

        if (this.query.length > 0) {
          Text('清除')
            .fontSize(12)
            .fontColor($r('app.color.brand_text'))
            .onClick(() => {
              this.query = '';
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 8 })

      // 面包屑
      if (this.query.trim().length === 0) {
        Scroll() {
          Row({ space: 4 }) {
            Text(this.getCurrentSpaceName())
              .fontSize(12)
              .fontWeight(this.folderId === null ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(this.folderId === null ? $r('app.color.text_title') : $r('app.color.brand_text'))
              .onClick(() => {
                this.folderId = null;
              })

            ForEach(this.getBreadcrumbs(), (crumb: DriveNode, index: number) => {
              Row({ space: 4 }) {
                Text('/')
                  .fontSize(12)
                  .fontColor($r('app.color.text_faint'))
                Text(crumb.name)
                  .fontSize(12)
                  .fontWeight(index === this.getBreadcrumbs().length - 1 ? FontWeight.Bold : FontWeight.Normal)
                  .fontColor(index === this.getBreadcrumbs().length - 1 ? $r('app.color.text_title') : $r('app.color.brand_text'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 120 })
                  .onClick(() => {
                    this.folderId = crumb.id;
                  })
              }
            }, (crumb: DriveNode): string => crumb.id)
          }
          .padding({ left: 16, right: 16, top: 6, bottom: 6 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .backgroundColor($r('app.color.bg_muted'))
      }

      if (this.loading) {
        Column({ space: 8 }) {
          LoadingProgress().width(28).height(28).color($r('app.color.brand_primary'))
          Text('正在加载微盘文件…')
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.errorText.length > 0) {
        Column({ space: 10 }) {
          Text(this.errorText)
            .fontSize(13)
            .fontColor($r('app.color.semantic_danger_text'))
          Button('重试')
            .type(ButtonType.Capsule)
            .height(34)
            .fontSize(12)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .onClick(() => {
              this.fetchSnapshot(this.spaceKey).catch(() => {});
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding(24)
      } else if (this.getVisibleNodes().length === 0) {
        Column() {
          Text(this.query.trim().length > 0 ? '没有找到匹配的文件' : '这个目录里还没有文件')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List({ space: 8 }) {
          ForEach(this.getVisibleNodes(), (node: DriveNode) => {
            ListItem() {
              Row({ space: 12 }) {
                DriveFileThumb({
                  spaceKey: this.spaceKey,
                  node: node,
                  thumbSize: 40,
                  radius: 10
                })

                Column({ space: 3 }) {
                  Text(node.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(node.kind === DRIVE_KIND_FILE && !node.file?.available ?
                      $r('app.color.text_faint') : $r('app.color.text_title'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (node.kind === DRIVE_KIND_FOLDER) {
                    Text(`${this.getFolderCount(node.id)} 个文件 · ${formatDriveShortTime(node.updatedAt)}`)
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                  } else {
                    Text(`${formatDriveSize(node.size)} · ${node.createdByName} · ${formatDriveShortTime(node.updatedAt)}`)
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (node.kind === DRIVE_KIND_FOLDER) {
                  Text('›')
                    .fontSize(18)
                    .fontColor($r('app.color.text_faint'))
                } else if (this.isSelectable(node)) {
                  Stack({ alignContent: Alignment.Center }) {
                    if (this.selectedIds.includes(node.id)) {
                      Text('✓')
                        .fontSize(12)
                        .fontWeight(FontWeight.Bold)
                        .fontColor($r('app.color.text_on_brand'))
                    }
                  }
                  .width(22)
                  .height(22)
                  .borderRadius(11)
                  .backgroundColor(this.selectedIds.includes(node.id) ?
                    $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                  .border({
                    width: 1,
                    color: this.selectedIds.includes(node.id) ?
                      $r('app.color.brand_primary') : $r('app.color.border_strong')
                  })
                } else {
                  Text('已清理')
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .backgroundColor(this.selectedIds.includes(node.id) ?
                $r('app.color.brand_soft') : $r('app.color.bg_surface'))
              .borderRadius(12)
              .border({
                width: 1,
                color: this.selectedIds.includes(node.id) ?
                  $r('app.color.brand_border') : $r('app.color.border_subtle')
              })
              .onClick(() => {
                this.toggleNode(node);
              })
            }
          }, (node: DriveNode): string => `${node.id}_${node.updatedAt}_${this.selectedIds.includes(node.id)}`)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, top: 10, bottom: 10 })
      }

      Row({ space: 10 }) {
        Button('取消')
          .type(ButtonType.Capsule)
          .height(42)
          .layoutWeight(1)
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_muted'))
          .onClick(() => {
            this.onClose();
          })

        Button(this.selectedIds.length > 0 ? `发送 (${this.selectedIds.length})` : '请选择文件')
          .type(ButtonType.Capsule)
          .height(42)
          .layoutWeight(2)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.brand_primary'))
          .enabled(this.selectedIds.length > 0)
          .onClick(() => {
            this.submit();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: Math.max(16, this.store.bottomAvoidVp + 10) })
      .backgroundColor($r('app.color.bg_base'))
      .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
  }
}

export function formatDriveFileMeta(node: DriveNode): string {
  return `${formatFileSize(node.size)} · ${node.createdByName}`;
}
