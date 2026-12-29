import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { promptAction } from '@kit.ArkUI';
import { ChatFileDownload, chatFileDownload, formatFileSize } from '../common/chatFiles';
import {
  DRIVE_KIND_FILE, DRIVE_KIND_FOLDER, DRIVE_PERSONAL_KEY
} from '../common/constants';
import {
  driveChildrenOf, driveFileBadge, driveFileTone, driveFolderFileCounts, driveFolderPath, driveUsageRatio,
  driveUsageText, formatDriveSize, isDriveImageNode, searchDriveNodes, sortDriveNodes, validateDriveNodeName
} from '../common/driveLogic';
import { ChatAttachment, ChatMessage, ChatSearchPage } from '../models/chatModels';
import {
  DriveChatFileQuery, DriveImportMessageSource, DriveImportSource, DriveNode, DriveSnapshot, DriveSortKey,
  DriveSource, DriveSpace, DriveUploadItem, ParsedShareLink
} from '../models/driveModels';
import { ChatMessageType } from '../models/kinds';
import { AppRuntime } from '../services/AppRuntime';
import { DownloadCancelSignal } from '../services/http/ApiClient';
import { AppStore } from '../stores/AppStore';
import { DownloadStore } from '../stores/DownloadStore';
import { DriveStore } from '../stores/DriveStore';
import { ChatImageBubble } from './ChatAttachmentViews';
import {
  DriveFileThumb, DriveSendToChatSheet, DriveTargetMode, DriveTargetSheet, driveToneColor, formatDriveShortTime
} from './DriveSheets';
import { DriveMySharesSheet, DriveShareCreateSheet, DriveShareOpenSheet } from './DriveShareSheets';
import { ImageViewerItem, ImageViewerModal } from './ImageViewerModal';

export type DriveBrowserMode = 'workbench' | 'conversation';
type DrivePaneTab = 'files' | 'chatFiles';
type DriveViewLayout = 'list' | 'grid';
type DriveSheetKind = 'none' | 'target' | 'send' | 'nameInput' | 'shareCreate' | 'myShares' | 'shareOpen';
type DriveChatFileFilter = '' | 'image' | 'file';

interface DrivePreviewEntry {
  viewerItem: ImageViewerItem;
  driveNode?: DriveNode;
  chatMessage?: ChatMessage;
}

@ObservedV2
class DriveTrashDataSource implements IDataSource {
  @Trace items: DriveNode[] = [];
  private listeners: Set<DataChangeListener> = new Set<DataChangeListener>();

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): DriveNode {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    this.listeners.add(listener);
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners.delete(listener);
  }

  replace(items: DriveNode[]): void {
    this.items = items;
    this.listeners.forEach((listener: DataChangeListener): void => {
      listener.onDataReloaded();
    });
  }
}

@ComponentV2
export struct DriveBrowserView {
  @Require @Param spaceKey: string;
  @Param mode: DriveBrowserMode = 'workbench';
  @Param headerTitle: string = '';
  @Event onClose: () => void = () => {};
  @Event onLocateMessage: (source: DriveSource) => void = () => {};

  @Local store: AppStore = AppStore.obtain();
  @Local drive: DriveStore = DriveStore.obtain();

  @Local activePane: DrivePaneTab = 'files';
  @Local folderId: string | null = null;
  @Local query: string = '';
  @Local sortKey: DriveSortKey = 'time';
  @Local layoutMode: DriveViewLayout = 'list';
  @Local selectMode: boolean = false;
  @Local selectedIds: string[] = [];

  // 回收站状态
  @Local trashOpen: boolean = false;
  @Local trashLoading: boolean = false;
  @Local trashSource: DriveTrashDataSource = new DriveTrashDataSource();
  @Local trashError: string = '';

  // 聊天文件分页状态
  @Local chatFileQuery: string = '';
  @Local chatFileFilter: DriveChatFileFilter = '';
  @Local chatFileItems: ChatMessage[] = [];
  @Local chatFileHasMore: boolean = false;
  @Local chatFileLoading: boolean = false;
  @Local chatFileLoaded: boolean = false;
  @Local chatFileError: string = '';

  // 统一弹窗状态
  @Local activeSheet: DriveSheetKind = 'none';
  @Local sheetOpen: boolean = false;
  @Local targetMode: DriveTargetMode = 'import';
  @Local targetTitle: string = '';
  @Local targetSubtitle: string = '';
  @Local targetMoveIds: string[] = [];
  @Local targetCopyNodes: DriveNode[] = [];
  @Local targetImportSources: DriveImportSource[] = [];
  @Local sendNodes: DriveNode[] = [];
  @Local shareTargetNodes: DriveNode[] = [];
  @Local openShareCode: string = '';
  @Local openSharePassword: string = '';

  // 新建文件夹 / 重命名弹窗
  @Local nameDialogCreate: boolean = true;
  @Local renameTargetNode: DriveNode | null = null;
  @Local nameInputValue: string = '';
  @Local nameInputError: string = '';
  @Local nameSubmitting: boolean = false;

  // 通用图片查看器
  @Local previewEntries: DrivePreviewEntry[] = [];
  @Local previewIndex: number = 0;
  @Local previewOpen: boolean = false;

  aboutToAppear(): void {
    this.syncSpaceChange();
  }

  @Monitor('spaceKey')
  onSpaceKeyChanged(): void {
    this.syncSpaceChange();
  }

  @Monitor('drive.revision')
  onDriveRevisionChanged(): void {
    if (this.trashOpen) {
      this.refreshTrash().catch(() => {});
    }
  }

  private syncSpaceChange(): void {
    this.folderId = null;
    this.query = '';
    this.selectMode = false;
    this.selectedIds = [];
    this.trashOpen = false;
    this.trashSource.replace([]);
    this.trashError = '';
    this.chatFileItems = [];
    this.chatFileHasMore = false;
    this.chatFileLoaded = false;
    this.chatFileError = '';
    if (this.mode === 'conversation' && this.spaceKey.length > 0) {
      this.drive.openSpace(this.spaceKey, true).catch(() => {});
      if (this.activePane === 'chatFiles') {
        this.loadChatFilesPage(false).catch(() => {});
      }
    }
  }

  private getSnapshot(): DriveSnapshot | null {
    const _ver = this.drive.dataVersion;
    if (_ver < 0) {
      return null;
    }
    if (this.drive.currentSpaceKey === this.spaceKey && this.drive.currentSnapshot !== null) {
      return this.drive.currentSnapshot;
    }
    return this.drive.getSnapshotFor(this.spaceKey);
  }

  private getCurrentSpace(): DriveSpace | null {
    const snap = this.getSnapshot();
    if (snap !== null) {
      return snap.space;
    }
    return this.drive.spaces.find((item: DriveSpace): boolean => item.key === this.spaceKey) ?? null;
  }

  private getSpaceTitle(): string {
    if (this.headerTitle.length > 0) {
      return this.headerTitle;
    }
    const space = this.getCurrentSpace();
    if (space !== null) {
      return space.name;
    }
    return this.spaceKey === DRIVE_PERSONAL_KEY ? '我的微盘' : '会话微盘';
  }

  private getAllNodes(): DriveNode[] {
    return this.getSnapshot()?.nodes ?? [];
  }

  private getEffectiveFolderId(): string | null {
    if (this.folderId === null) {
      return null;
    }
    const nodes = this.getAllNodes();
    const exists = nodes.some((node: DriveNode): boolean =>
      node.id === this.folderId && node.kind === DRIVE_KIND_FOLDER);
    return exists ? this.folderId : null;
  }

  private getBreadcrumbs(): DriveNode[] {
    const eff = this.getEffectiveFolderId();
    if (eff === null) {
      return [];
    }
    return driveFolderPath(this.getAllNodes(), eff);
  }

  private getDisplayedNodes(): DriveNode[] {
    const nodes = this.getAllNodes();
    const base = this.query.trim().length > 0 ?
      searchDriveNodes(nodes, this.query) :
      driveChildrenOf(nodes, this.getEffectiveFolderId());
    return sortDriveNodes(base, this.sortKey);
  }

  private getFolderCounts(): Map<string, number> {
    return driveFolderFileCounts(this.getAllNodes());
  }

  private getSpaceUploads(): DriveUploadItem[] {
    return this.drive.uploads.filter((item: DriveUploadItem): boolean => item.key === this.spaceKey);
  }

  private getSortLabel(): string {
    if (this.sortKey === 'name') {
      return '按名称';
    }
    if (this.sortKey === 'size') {
      return '按大小';
    }
    return '最近更新';
  }

  private cycleSort(): void {
    if (this.sortKey === 'time') {
      this.sortKey = 'name';
    } else if (this.sortKey === 'name') {
      this.sortKey = 'size';
    } else {
      this.sortKey = 'time';
    }
  }

  private toggleSelectMode(): void {
    this.selectMode = !this.selectMode;
    this.selectedIds = [];
  }

  private toggleNodeSelected(id: string): void {
    if (this.selectedIds.includes(id)) {
      this.selectedIds = this.selectedIds.filter((item: string): boolean => item !== id);
    } else {
      this.selectedIds = this.selectedIds.concat(id);
    }
  }

  private getSelectedNodes(): DriveNode[] {
    const map = new Map<string, DriveNode>();
    for (const node of this.getAllNodes()) {
      map.set(node.id, node);
    }
    const result: DriveNode[] = [];
    for (const id of this.selectedIds) {
      const hit = map.get(id);
      if (hit !== undefined) {
        result.push(hit);
      }
    }
    return result;
  }

  private getSelectedAvailableFiles(): DriveNode[] {
    return this.getSelectedNodes().filter((node: DriveNode): boolean =>
      node.kind === DRIVE_KIND_FILE && node.file?.available === true);
  }

  private canManageAllSelected(): boolean {
    const selected = this.getSelectedNodes();
    return selected.length > 0 && selected.every((node: DriveNode): boolean => node.canManage);
  }

  private openSheet(kind: DriveSheetKind): void {
    this.activeSheet = kind;
    this.sheetOpen = kind !== 'none';
  }

  private closeSheet(): void {
    this.sheetOpen = false;
  }

  private openCreateFolderDialog(): void {
    this.nameDialogCreate = true;
    this.renameTargetNode = null;
    this.nameInputValue = '';
    this.nameInputError = '';
    this.openSheet('nameInput');
  }

  private openRenameDialog(node: DriveNode): void {
    this.nameDialogCreate = false;
    this.renameTargetNode = node;
    this.nameInputValue = node.name;
    this.nameInputError = '';
    this.openSheet('nameInput');
  }

  private async submitNameDialog(): Promise<void> {
    const err = validateDriveNodeName(this.nameInputValue);
    if (err.length > 0) {
      this.nameInputError = err;
      return;
    }
    if (this.nameSubmitting) {
      return;
    }
    this.nameSubmitting = true;
    this.nameInputError = '';
    try {
      if (this.nameDialogCreate) {
        await this.drive.createFolder(this.spaceKey, this.getEffectiveFolderId(), this.nameInputValue.trim());
        this.store.showToast('文件夹已创建');
      } else if (this.renameTargetNode !== null) {
        await this.drive.renameNode(this.spaceKey, this.renameTargetNode.id, this.nameInputValue.trim());
        this.store.showToast('重命名成功');
      }
      this.closeSheet();
    } catch (error) {
      this.nameInputError = (error as Error).message || '操作失败';
    } finally {
      this.nameSubmitting = false;
    }
  }

  private openMoveSheet(ids: string[]): void {
    if (ids.length === 0) {
      return;
    }
    this.targetMode = 'move';
    this.targetTitle = ids.length > 1 ? `移动 ${ids.length} 项到` : '移动到';
    this.targetSubtitle = '选择当前微盘内的目标文件夹';
    this.targetMoveIds = ids.slice();
    this.targetCopyNodes = [];
    this.targetImportSources = [];
    this.openSheet('target');
  }

  private openCopySheet(nodes: DriveNode[]): void {
    const files = nodes.filter((n: DriveNode): boolean => n.kind === DRIVE_KIND_FILE && n.file?.available === true);
    if (files.length === 0) {
      this.store.showToast('仅支持复制可用文件');
      return;
    }
    this.targetMode = 'copy';
    this.targetTitle = files.length > 1 ? `复制 ${files.length} 个文件到` : '复制到微盘';
    this.targetSubtitle = files.map<string>((n: DriveNode): string => n.name).join('、');
    this.targetCopyNodes = files;
    this.targetMoveIds = [];
    this.targetImportSources = [];
    this.openSheet('target');
  }

  private openImportChatMessageSheet(message: ChatMessage): void {
    const source: DriveImportMessageSource = {
      type: 'message',
      conversationId: this.spaceKey,
      messageId: message.id
    };
    this.targetMode = 'import';
    this.targetTitle = '存入微盘';
    this.targetSubtitle = message.attachment?.name ?? message.content;
    this.targetImportSources = [source];
    this.targetCopyNodes = [];
    this.targetMoveIds = [];
    this.openSheet('target');
  }

  private openSendSheet(nodes: DriveNode[]): void {
    const files = nodes.filter((n: DriveNode): boolean => n.kind === DRIVE_KIND_FILE && n.file?.available === true);
    if (files.length === 0) {
      this.store.showToast('没有可发送的可用文件');
      return;
    }
    this.sendNodes = files;
    this.openSheet('send');
  }

  private openShareCreateSheet(nodes: DriveNode[]): void {
    const shareable = nodes.filter((n: DriveNode): boolean =>
      n.kind === DRIVE_KIND_FOLDER || n.file?.available === true);
    if (shareable.length === 0) {
      this.store.showToast('所选项目暂不可分享');
      return;
    }
    this.shareTargetNodes = shareable;
    this.openSheet('shareCreate');
  }

  private openMySharesSheet(): void {
    this.openSheet('myShares');
  }

  private openShareLinkSheet(link?: ParsedShareLink): void {
    this.openShareCode = link ? link.code : '';
    this.openSharePassword = link ? link.password : '';
    this.openSheet('shareOpen');
  }

  private confirmDeleteNodes(nodes: DriveNode[]): void {
    if (nodes.length === 0) {
      return;
    }
    const label = nodes.length === 1 ? `「${nodes[0].name}」` : `选中的 ${nodes.length} 项`;
    this.getUIContext().getPromptAction().showDialog({
      title: '移入回收站',
      message: `确定将${label}移入回收站吗？删除后将在回收站保留 30 天，可随时恢复。`,
      buttons: [
        { text: '取消', color: $r('app.color.text_muted') },
        { text: '删除', color: $r('app.color.semantic_danger_text') }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 1) {
        const ids = nodes.map<string>((n: DriveNode): string => n.id);
        this.drive.deleteNodes(this.spaceKey, ids).then(() => {
          this.selectMode = false;
          this.selectedIds = [];
          this.store.showToast('已移入回收站');
        }).catch((error: Error) => {
          this.store.showToast(error.message || '删除失败');
        });
      }
    }).catch(() => {});
  }

  private async pickAndUploadImages(): Promise<void> {
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 9;
      const photoPicker = new photoAccessHelper.PhotoViewPicker();
      const result = await photoPicker.select(options);
      if (result.photoUris.length === 0) {
        return;
      }
      this.drive.uploadUris(this.spaceKey, this.getEffectiveFolderId(), result.photoUris).catch(() => {});
    } catch (error) {
      this.store.showToast(`选择图片失败：${(error as Error).message || '请稍后重试'}`);
    }
  }

  private async pickAndUploadFiles(): Promise<void> {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    try {
      const abilityContext = hostContext as common.UIAbilityContext;
      const documentPicker = new picker.DocumentViewPicker(abilityContext);
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 5;
      const uris = await documentPicker.select(options);
      if (uris.length === 0) {
        return;
      }
      this.drive.uploadUris(this.spaceKey, this.getEffectiveFolderId(), uris).catch(() => {});
    } catch (error) {
      this.store.showToast(`选择文件失败：${(error as Error).message || '请稍后重试'}`);
    }
  }

  private async saveDriveNodeFile(node: DriveNode): Promise<void> {
    if (node.kind !== DRIVE_KIND_FILE || !node.file?.available) {
      this.store.showToast('该文件已被清理，无法下载');
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    const downloadId = `drive:${this.spaceKey}:${node.id}`;
    if (DownloadStore.obtain().isDownloading(downloadId)) {
      this.store.showToast('正在下载');
      return;
    }
    try {
      const abilityContext = hostContext as common.UIAbilityContext;
      const documentPicker = new picker.DocumentViewPicker(abilityContext);
      const saveOptions = new picker.DocumentSaveOptions();
      saveOptions.newFileNames = [node.name];
      const uris = await documentPicker.save(saveOptions);
      if (uris.length === 0 || uris[0].length === 0) {
        return;
      }
      const target: ChatFileDownload = {
        sha256: node.file.sha256,
        size: node.size,
        available: true,
        thumbnail: false
      };
      const result = await DownloadStore.obtain().downloadAndSave(
        downloadId,
        node.name,
        target,
        uris[0],
        (onProgress: (received: number, total: number) => void, signal: DownloadCancelSignal): Promise<string> =>
          AppRuntime.getInstance().getChatFileManager().ensureDriveNodeFile(
            this.spaceKey, node.id, target, onProgress, signal)
      );
      if (result === 'saved') {
        this.store.showToast('已保存');
      } else if (result === 'cancelled') {
        this.store.showToast('已取消');
      } else {
        this.store.showToast('正在下载');
      }
    } catch (error) {
      this.store.showToast((error as Error).message || '下载或保存失败');
    }
  }

  private async saveChatMessageFile(message: ChatMessage): Promise<void> {
    const attachment = message.attachment;
    if (!attachment || !attachment.available) {
      this.store.showToast('该文件已被清理');
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    const downloadId = `msg:${this.spaceKey}:${message.id}:${attachment.sha256}`;
    if (DownloadStore.obtain().isDownloading(downloadId)) {
      this.store.showToast('正在下载');
      return;
    }
    try {
      const abilityContext = hostContext as common.UIAbilityContext;
      const documentPicker = new picker.DocumentViewPicker(abilityContext);
      const saveOptions = new picker.DocumentSaveOptions();
      saveOptions.newFileNames = [attachment.name];
      const uris = await documentPicker.save(saveOptions);
      if (uris.length === 0 || uris[0].length === 0) {
        return;
      }
      const target = chatFileDownload(attachment, false);
      const result = await DownloadStore.obtain().downloadAndSave(
        downloadId,
        attachment.name,
        target,
        uris[0],
        (onProgress: (received: number, total: number) => void, signal: DownloadCancelSignal): Promise<string> =>
          AppRuntime.getInstance().getChatFileManager().ensureDownloadedFile(
            this.spaceKey, message.id, target, 0, onProgress, signal)
      );
      if (result === 'saved') {
        this.store.showToast('已保存');
      } else if (result === 'cancelled') {
        this.store.showToast('已取消');
      } else {
        this.store.showToast('正在下载');
      }
    } catch (error) {
      this.store.showToast((error as Error).message || '下载或保存失败');
    }
  }

  private openDriveNodePreview(node: DriveNode): void {
    const nodes = this.getDisplayedNodes().filter((item: DriveNode): boolean => isDriveImageNode(item));
    const entries: DrivePreviewEntry[] = nodes.map<DrivePreviewEntry>((item: DriveNode): DrivePreviewEntry => {
      return {
        viewerItem: {
          id: item.id,
          title: item.name,
          subtitle: `${formatDriveSize(item.size)} · ${item.createdByName}`,
          fileName: item.name,
          mime: item.file?.mime,
          available: item.file?.available === true,
          unavailableText: '图片已被清理'
        },
        driveNode: item
      };
    });
    const idx = entries.findIndex((entry: DrivePreviewEntry): boolean => entry.viewerItem.id === node.id);
    if (idx >= 0) {
      this.previewEntries = entries;
      this.previewIndex = idx;
      this.previewOpen = true;
    }
  }

  private openChatFileImagePreview(target: ChatMessage): void {
    const imageMessages = this.chatFileItems.filter((item: ChatMessage): boolean =>
      item.msgType === ChatMessageType.IMAGE && item.attachment !== null && item.attachment !== undefined);
    const entries: DrivePreviewEntry[] = imageMessages.map<DrivePreviewEntry>((item: ChatMessage): DrivePreviewEntry => {
      const att = item.attachment!;
      return {
        viewerItem: {
          id: `chat_${item.id}`,
          title: att.name,
          subtitle: `${item.senderName} · ${formatDriveShortTime(item.createdAt)}`,
          fileName: att.name,
          mime: att.mime,
          available: att.available,
          unavailableText: '图片已被清理'
        },
        chatMessage: item
      };
    });
    const idx = entries.findIndex((entry: DrivePreviewEntry): boolean => entry.viewerItem.id === `chat_${target.id}`);
    if (idx >= 0) {
      this.previewEntries = entries;
      this.previewIndex = idx;
      this.previewOpen = true;
    }
  }

  private findPreviewEntry(item: ImageViewerItem): DrivePreviewEntry | null {
    return this.previewEntries.find((entry: DrivePreviewEntry): boolean => entry.viewerItem.id === item.id) ?? null;
  }

  private handleNodeTap(node: DriveNode): void {
    if (this.selectMode) {
      this.toggleNodeSelected(node.id);
      return;
    }
    if (node.kind === DRIVE_KIND_FOLDER) {
      this.folderId = node.id;
      this.query = '';
      return;
    }
    if (isDriveImageNode(node)) {
      this.openDriveNodePreview(node);
      return;
    }
    this.saveDriveNodeFile(node).catch(() => {});
  }

  private async openTrashView(): Promise<void> {
    this.trashOpen = true;
    this.selectMode = false;
    this.selectedIds = [];
    await this.refreshTrash();
  }

  private async refreshTrash(): Promise<void> {
    this.trashLoading = true;
    this.trashError = '';
    try {
      this.trashSource.replace(await this.drive.loadTrash(this.spaceKey));
    } catch (error) {
      this.trashError = (error as Error).message || '加载回收站失败';
    } finally {
      this.trashLoading = false;
    }
  }

  private async restoreTrashIds(ids: string[]): Promise<void> {
    if (ids.length === 0) {
      return;
    }
    try {
      await this.drive.restoreNodes(this.spaceKey, ids);
      this.store.showToast('已恢复到微盘');
      await this.refreshTrash();
    } catch (error) {
      this.store.showToast((error as Error).message || '恢复失败');
    }
  }

  private confirmPurgeTrash(ids: string[], label: string): void {
    if (ids.length === 0) {
      return;
    }
    this.getUIContext().getPromptAction().showDialog({
      title: '彻底删除',
      message: `确定彻底删除${label}吗？此操作无法恢复。`,
      buttons: [
        { text: '取消', color: $r('app.color.text_muted') },
        { text: '彻底删除', color: $r('app.color.semantic_danger_text') }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 1) {
        this.drive.purgeNodes(this.spaceKey, ids).then(() => {
          this.store.showToast('已彻底删除');
          this.refreshTrash().catch(() => {});
        }).catch((error: Error) => {
          this.store.showToast(error.message || '彻底删除失败');
        });
      }
    }).catch(() => {});
  }

  private async loadChatFilesPage(loadMore: boolean): Promise<void> {
    if (this.chatFileLoading || this.spaceKey === DRIVE_PERSONAL_KEY) {
      return;
    }
    this.chatFileLoading = true;
    this.chatFileError = '';
    try {
      const beforeId = loadMore && this.chatFileItems.length > 0 ?
        this.chatFileItems[this.chatFileItems.length - 1].id : undefined;
      const query: DriveChatFileQuery = {
        q: this.chatFileQuery.trim(),
        kind: this.chatFileFilter,
        beforeId: beforeId
      };
      const page: ChatSearchPage = await this.drive.loadChatFiles(this.spaceKey, query);
      this.chatFileItems = loadMore ? this.chatFileItems.concat(page.messages) : page.messages;
      this.chatFileHasMore = page.hasMore;
      this.chatFileLoaded = true;
    } catch (error) {
      this.chatFileError = (error as Error).message || '加载聊天文件失败';
    } finally {
      this.chatFileLoading = false;
    }
  }

  @Builder
  private buildNodeMenu(node: DriveNode) {
    Menu() {
      if (node.kind === DRIVE_KIND_FOLDER) {
        MenuItem({ content: '打开文件夹' })
          .onClick(() => {
            this.folderId = node.id;
            this.query = '';
          })
      } else {
        if (isDriveImageNode(node)) {
          MenuItem({ content: '预览图片' })
            .onClick(() => {
              this.openDriveNodePreview(node);
            })
        }
        if (node.file?.available) {
          MenuItem({ content: '下载保存' })
            .onClick(() => {
              this.saveDriveNodeFile(node).catch(() => {});
            })
          MenuItem({ content: '发送到聊天' })
            .onClick(() => {
              this.openSendSheet([node]);
            })
          MenuItem({ content: '复制到微盘…' })
            .onClick(() => {
              this.openCopySheet([node]);
            })
        }
        if (node.source !== undefined && node.source !== null) {
          MenuItem({ content: '定位到原消息' })
            .onClick(() => {
              this.onLocateMessage(node.source!);
            })
        }
      }

      if (this.store.canUseDriveShare && (node.kind === DRIVE_KIND_FOLDER || node.file?.available === true)) {
        MenuItem({ content: '分享…' })
          .onClick(() => {
            this.openShareCreateSheet([node]);
          })
      }

      if (node.canManage) {
        MenuItem({ content: '重命名' })
          .onClick(() => {
            this.openRenameDialog(node);
          })
        MenuItem({ content: '移动到…' })
          .onClick(() => {
            this.openMoveSheet([node.id]);
          })
        MenuItem({ content: '移入回收站' })
          .onClick(() => {
            this.confirmDeleteNodes([node]);
          })
      }
    }
  }

  @Builder
  private buildActiveSheet() {
    if (this.activeSheet === 'target') {
      DriveTargetSheet({
        mode: this.targetMode,
        title: this.targetTitle,
        subtitle: this.targetSubtitle,
        initialSpaceKey: this.targetMode === 'move' ? this.spaceKey : '',
        initialFolderId: this.targetMode === 'move' ? this.getEffectiveFolderId() : null,
        currentConversationId: this.mode === 'conversation' ? this.spaceKey : null,
        importSources: this.targetImportSources,
        moveNodeIds: this.targetMoveIds,
        copyNodes: this.targetCopyNodes,
        copySourceSpaceKey: this.spaceKey,
        onClose: () => {
          this.closeSheet();
        },
        onDone: (message: string) => {
          this.selectMode = false;
          this.selectedIds = [];
          this.store.showToast(message);
        }
      })
    } else if (this.activeSheet === 'send') {
      DriveSendToChatSheet({
        nodes: this.sendNodes,
        initialConversationId: this.mode === 'conversation' ? this.spaceKey : '',
        onClose: () => {
          this.closeSheet();
        },
        onDone: (conversationName: string, count: number) => {
          this.selectMode = false;
          this.selectedIds = [];
          this.store.showToast(`已发送 ${count} 个文件到「${conversationName}」`);
        }
      })
    } else if (this.activeSheet === 'shareCreate') {
      DriveShareCreateSheet({
        spaceKey: this.spaceKey,
        nodes: this.shareTargetNodes,
        onClose: () => {
          this.closeSheet();
        }
      })
    } else if (this.activeSheet === 'myShares') {
      DriveMySharesSheet({
        onClose: () => {
          this.closeSheet();
        },
        onOpenShareLink: (link: ParsedShareLink) => {
          this.openShareCode = link.code;
          this.openSharePassword = link.password;
          this.activeSheet = 'shareOpen';
        }
      })
    } else if (this.activeSheet === 'shareOpen') {
      DriveShareOpenSheet({
        initialCode: this.openShareCode,
        initialPassword: this.openSharePassword,
        onClose: () => {
          this.closeSheet();
        }
      })
    } else if (this.activeSheet === 'nameInput') {
      Column({ space: 14 }) {
        Row() {
          Text(this.nameDialogCreate ? '新建文件夹' : '重命名')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Blank()
          Text('关闭')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
            .onClick(() => {
              this.closeSheet();
            })
        }
        .width('100%')

        TextInput({
          placeholder: this.nameDialogCreate ? '请输入文件夹名称' : '请输入新名称',
          text: this.nameInputValue
        })
          .width('100%')
          .height(44)
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_faint'))
          .backgroundColor($r('app.color.bg_input'))
          .borderRadius(12)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .padding({ left: 14, right: 14 })
          .onChange((val: string) => {
            this.nameInputValue = val;
            this.nameInputError = val.trim().length > 0 ? validateDriveNodeName(val) : '';
          })

        if (this.nameInputError.length > 0) {
          Text(this.nameInputError)
            .fontSize(12)
            .fontColor($r('app.color.semantic_danger_text'))
            .width('100%')
        }

        Row({ space: 10 }) {
          Button('取消')
            .type(ButtonType.Capsule)
            .height(42)
            .layoutWeight(1)
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.bg_muted'))
            .enabled(!this.nameSubmitting)
            .onClick(() => {
              this.closeSheet();
            })

          Button(this.nameSubmitting ? '保存中…' : '确定')
            .type(ButtonType.Capsule)
            .height(42)
            .layoutWeight(2)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .enabled(!this.nameSubmitting && this.nameInputValue.trim().length > 0 && this.nameInputError.length === 0)
            .onClick(() => {
              this.submitNameDialog().catch(() => {});
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 18, bottom: Math.max(20, this.store.bottomAvoidVp + 14) })
      .backgroundColor($r('app.color.bg_base'))
    }
  }

  @Builder
  private buildUploadQueue() {
    if (this.getSpaceUploads().length > 0) {
      Column({ space: 6 }) {
        ForEach(this.getSpaceUploads(), (upload: DriveUploadItem) => {
          Row({ space: 10 }) {
            Column({ space: 3 }) {
              Text(upload.name)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (upload.error.length > 0) {
                Text(upload.error)
                  .fontSize(11)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .maxLines(2)
              } else {
                Text(upload.progress !== null ? `正在上传 ${upload.progress}%` : '等待上传…')
                  .fontSize(11)
                  .fontColor($r('app.color.brand_text'))
              }
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            if (upload.error.length > 0) {
              Text('关闭')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .onClick(() => {
                  this.drive.dismissUpload(upload.id);
                })
            } else {
              Progress({ value: upload.progress ?? 0, total: 100, type: ProgressType.Linear })
                .width(64)
                .color($r('app.color.brand_primary'))
                .backgroundColor($r('app.color.chart_track'))
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .backgroundColor(upload.error.length > 0 ?
            $r('app.color.semantic_danger_soft') : $r('app.color.brand_soft'))
          .borderRadius(10)
        }, (upload: DriveUploadItem): string => `${upload.id}_${upload.progress ?? -1}_${upload.error}`)
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 8 })
    }
  }

  @Builder
  private buildTrashPane() {
    Column() {
      Row({ space: 10 }) {
        Text('‹ 返回文件')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.brand_text'))
          .onClick(() => {
            this.trashOpen = false;
          })

        Text('回收站（保留 30 天）')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .layoutWeight(1)

        if (this.trashSource.items.length > 0) {
          Text('清空')
            .fontSize(12)
            .fontColor($r('app.color.semantic_danger_text'))
            .onClick(() => {
              const manageable = this.trashSource.items.filter((item: DriveNode): boolean => item.canManage);
              if (manageable.length === 0) {
                this.store.showToast('没有可彻底删除的项目');
                return;
              }
              this.confirmPurgeTrash(
                manageable.map<string>((item: DriveNode): string => item.id),
                `回收站中的 ${manageable.length} 项`
              );
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 10 })
      .backgroundColor($r('app.color.bg_base'))
      .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

      if (this.trashLoading) {
        Column({ space: 8 }) {
          LoadingProgress().width(28).height(28).color($r('app.color.brand_primary'))
          Text('正在加载回收站…')
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.trashError.length > 0) {
        Column({ space: 10 }) {
          Text(this.trashError)
            .fontSize(13)
            .fontColor($r('app.color.semantic_danger_text'))
          Button('重试')
            .type(ButtonType.Capsule)
            .height(34)
            .fontSize(12)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .onClick(() => {
              this.refreshTrash().catch(() => {});
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.trashSource.items.length === 0) {
        Column({ space: 6 }) {
          Text('回收站是空的')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
          Text('删除的文件和文件夹会在此保留 30 天')
            .fontSize(12)
            .fontColor($r('app.color.text_faint'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List({ space: 8 }) {
          LazyForEach(this.trashSource, (item: DriveNode) => {
            ListItem() {
              Row({ space: 10 }) {
                DriveFileThumb({
                  spaceKey: this.spaceKey,
                  node: item,
                  thumbSize: 40,
                  radius: 10
                })

                Column({ space: 3 }) {
                  Text(item.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_title'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(`${formatDriveSize(item.size)} · ${item.deletedByName ?? item.createdByName} 删于 ${formatDriveShortTime(item.deletedAt ?? item.updatedAt)}`)
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (item.canManage) {
                  Row({ space: 6 }) {
                    Button('恢复')
                      .type(ButtonType.Capsule)
                      .height(30)
                      .fontSize(11)
                      .fontColor($r('app.color.brand_text'))
                      .backgroundColor($r('app.color.brand_soft'))
                      .onClick(() => {
                        this.restoreTrashIds([item.id]).catch(() => {});
                      })
                    Button('删除')
                      .type(ButtonType.Capsule)
                      .height(30)
                      .fontSize(11)
                      .fontColor($r('app.color.semantic_danger_text'))
                      .backgroundColor($r('app.color.semantic_danger_soft'))
                      .onClick(() => {
                        this.confirmPurgeTrash([item.id], `「${item.name}」`);
                      })
                  }
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_subtle') })
            }
          }, (item: DriveNode): string => `${item.id}_${item.deletedAt ?? ''}`)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, top: 12, bottom: 16 })
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private buildChatFilesPane() {
    Column() {
      // 搜索 + 类型筛选
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          TextInput({ placeholder: '搜索会话中发过的图片或文件名', text: this.chatFileQuery })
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
              this.chatFileQuery = val;
            })
            .onSubmit(() => {
              this.loadChatFilesPage(false).catch(() => {});
            })

          Button('搜索')
            .type(ButtonType.Capsule)
            .height(36)
            .fontSize(12)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .onClick(() => {
              this.loadChatFilesPage(false).catch(() => {});
            })
        }

        Row({ space: 8 }) {
          ForEach(['', 'image', 'file'], (filterKey: string) => {
            Text(filterKey === '' ? '全部' : (filterKey === 'image' ? '图片' : '文件'))
              .fontSize(12)
              .fontWeight(this.chatFileFilter === filterKey ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.chatFileFilter === filterKey ? $r('app.color.brand_text') : $r('app.color.text_muted'))
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(999)
              .backgroundColor(this.chatFileFilter === filterKey ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
              .onClick(() => {
                const next = filterKey as DriveChatFileFilter;
                if (this.chatFileFilter !== next) {
                  this.chatFileFilter = next;
                  this.loadChatFilesPage(false).catch(() => {});
                }
              })
          }, (filterKey: string): string => filterKey || 'all')
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 10 })

      if (this.chatFileLoading && !this.chatFileLoaded) {
        Column({ space: 8 }) {
          LoadingProgress().width(28).height(28).color($r('app.color.brand_primary'))
          Text('正在加载聊天文件…')
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.chatFileError.length > 0 && this.chatFileItems.length === 0) {
        Column({ space: 10 }) {
          Text(this.chatFileError)
            .fontSize(13)
            .fontColor($r('app.color.semantic_danger_text'))
          Button('重试')
            .type(ButtonType.Capsule)
            .height(34)
            .fontSize(12)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .onClick(() => {
              this.loadChatFilesPage(false).catch(() => {});
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.chatFileItems.length === 0) {
        Column({ space: 6 }) {
          Text('暂无聊天文件')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
          Text('会话里发送的图片和文件会自动汇总在这里')
            .fontSize(12)
            .fontColor($r('app.color.text_faint'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List({ space: 8 }) {
          ForEach(this.chatFileItems, (msg: ChatMessage) => {
            ListItem() {
              Row({ space: 10 }) {
                if (msg.msgType === ChatMessageType.IMAGE && msg.attachment !== null && msg.attachment !== undefined) {
                  Stack() {
                    ChatImageBubble({
                      conversationId: this.spaceKey,
                      messageId: msg.id,
                      attachment: msg.attachment,
                      onPreview: () => {
                        this.openChatFileImagePreview(msg);
                      }
                    })
                  }
                  .width(48)
                  .height(48)
                  .clip(true)
                  .borderRadius(10)
                } else {
                  Stack({ alignContent: Alignment.Center }) {
                    Text(driveFileBadge(msg.attachment?.name ?? msg.content))
                      .fontSize(11)
                      .fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.wb_app_icon_fg'))
                  }
                  .width(44)
                  .height(44)
                  .borderRadius(10)
                  .backgroundColor(msg.attachment?.available === false ?
                    $r('app.color.bg_muted') : driveToneColor(driveFileTone(msg.attachment?.name ?? msg.content)))
                  .onClick(() => {
                    this.saveChatMessageFile(msg).catch(() => {});
                  })
                }

                Column({ space: 3 }) {
                  Text(msg.attachment?.name ?? msg.content)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(msg.attachment?.available === false ?
                      $r('app.color.text_faint') : $r('app.color.text_title'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(`${msg.attachment ? formatFileSize(msg.attachment.size) + ' · ' : ''}${msg.senderName} · ${formatDriveShortTime(msg.createdAt)}`)
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                .onClick(() => {
                  if (msg.msgType === ChatMessageType.IMAGE) {
                    this.openChatFileImagePreview(msg);
                  } else {
                    this.saveChatMessageFile(msg).catch(() => {});
                  }
                })

                Row({ space: 6 }) {
                  if (msg.attachment?.available) {
                    Text('存入')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.brand_text'))
                      .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                      .backgroundColor($r('app.color.brand_soft'))
                      .borderRadius(999)
                      .onClick(() => {
                        this.openImportChatMessageSheet(msg);
                      })
                  }
                  Text('定位')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                    .padding({ left: 8, right: 8, top: 5, bottom: 5 })
                    .backgroundColor($r('app.color.bg_muted'))
                    .borderRadius(999)
                    .onClick(() => {
                      const src: DriveSource = { conversationId: this.spaceKey, messageId: msg.id };
                      this.onLocateMessage(src);
                    })
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_subtle') })
            }
          }, (msg: ChatMessage): string => `cf_${msg.id}_${msg.attachment?.available ?? false}`)

          if (this.chatFileHasMore) {
            ListItem() {
              Row() {
                Button(this.chatFileLoading ? '加载中…' : '加载更多')
                  .type(ButtonType.Capsule)
                  .height(34)
                  .fontSize(12)
                  .fontColor($r('app.color.brand_text'))
                  .backgroundColor($r('app.color.brand_soft'))
                  .enabled(!this.chatFileLoading)
                  .onClick(() => {
                    this.loadChatFilesPage(true).catch(() => {});
                  })
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .padding({ top: 6, bottom: 12 })
            }
          }
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 16 })
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private buildFilesPane() {
    Column() {
      // 容量与状态条
      if (this.getCurrentSpace() !== null) {
        Column({ space: 5 }) {
          Row({ space: 8 }) {
            Text(driveUsageText(this.getCurrentSpace()!))
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
            Blank()
            Text(`${this.getCurrentSpace()!.fileCount} 个文件`)
              .fontSize(12)
              .fontColor($r('app.color.text_faint'))
          }
          .width('100%')

          if (this.getCurrentSpace()!.quotaBytes > 0) {
            Progress({ value: Math.round(driveUsageRatio(this.getCurrentSpace()!) * 100), total: 100, type: ProgressType.Linear })
              .width('100%')
              .height(4)
              .color(driveUsageRatio(this.getCurrentSpace()!) >= 0.9 ?
                $r('app.color.semantic_danger') : $r('app.color.brand_primary'))
              .backgroundColor($r('app.color.chart_track'))
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 6 })
      }

      // 搜索栏 + 快捷工具
      Row({ space: 8 }) {
        TextInput({ placeholder: '搜索本微盘文件或文件夹', text: this.query })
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

      // 动作按钮行（横向滚动，兼容小屏）
      Scroll() {
        Row({ space: 8 }) {
          Button('+ 文件夹')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.brand_text'))
            .backgroundColor($r('app.color.brand_soft'))
            .onClick(() => {
              this.openCreateFolderDialog();
            })

          Button('传图片')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .onClick(() => {
              this.pickAndUploadImages().catch(() => {});
            })

          Button('传文件')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.bg_surface'))
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .onClick(() => {
              this.pickAndUploadFiles().catch(() => {});
            })

          Button(this.getSortLabel())
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .backgroundColor($r('app.color.bg_muted'))
            .onClick(() => {
              this.cycleSort();
            })

          Button(this.layoutMode === 'list' ? '网格' : '列表')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .backgroundColor($r('app.color.bg_muted'))
            .onClick(() => {
              this.layoutMode = this.layoutMode === 'list' ? 'grid' : 'list';
            })

          Button(this.selectMode ? '退出多选' : '多选')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontColor(this.selectMode ? $r('app.color.brand_text') : $r('app.color.text_muted'))
            .backgroundColor(this.selectMode ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
            .onClick(() => {
              this.toggleSelectMode();
            })

          Button('回收站')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .backgroundColor($r('app.color.bg_muted'))
            .onClick(() => {
              this.openTrashView().catch(() => {});
            })

          if (this.store.canUseDriveShare) {
            Button('打开分享')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(12)
              .fontColor($r('app.color.brand_text'))
              .backgroundColor($r('app.color.brand_soft'))
              .onClick(() => {
                this.openShareLinkSheet();
              })

            Button('我的分享')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .backgroundColor($r('app.color.bg_muted'))
              .onClick(() => {
                this.openMySharesSheet();
              })
          }
        }
        .padding({ left: 16, right: 16 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .margin({ bottom: 8 })

      // 上传队列条
      this.buildUploadQueue()

      // 面包屑导航
      if (this.query.trim().length === 0) {
        Row({ space: 6 }) {
          Scroll() {
            Row({ space: 4 }) {
              Text(this.getSpaceTitle())
                .fontSize(12)
                .fontWeight(this.getEffectiveFolderId() === null ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(this.getEffectiveFolderId() === null ? $r('app.color.text_title') : $r('app.color.brand_text'))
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

          Text('刷新')
            .fontSize(12)
            .fontColor($r('app.color.brand_text'))
            .onClick(() => {
              this.drive.openSpace(this.spaceKey, true).catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 6, bottom: 6 })
        .backgroundColor($r('app.color.bg_muted'))
      }

      // 主内容区
      if (this.drive.loadingSnapshot && this.getSnapshot() === null) {
        Column({ space: 8 }) {
          LoadingProgress().width(28).height(28).color($r('app.color.brand_primary'))
          Text('正在加载微盘文件…')
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.drive.snapshotError.length > 0 && this.getSnapshot() === null) {
        Column({ space: 10 }) {
          Text(this.drive.snapshotError)
            .fontSize(13)
            .fontColor($r('app.color.semantic_danger_text'))
            .textAlign(TextAlign.Center)
          Button('重试')
            .type(ButtonType.Capsule)
            .height(34)
            .fontSize(12)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .onClick(() => {
              this.drive.openSpace(this.spaceKey, true).catch(() => {});
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding(24)
      } else if (this.getDisplayedNodes().length === 0) {
        Column({ space: 8 }) {
          Text(this.query.trim().length > 0 ? '没有匹配的文件或文件夹' : '这里还没有文件')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_muted'))
          Text(this.query.trim().length > 0 ? '换个关键词试试' : '可以新建文件夹、上传图片/文件，或从聊天消息存入')
            .fontSize(12)
            .fontColor($r('app.color.text_faint'))
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding(24)
      } else if (this.layoutMode === 'list') {
        List({ space: 8 }) {
          ForEach(this.getDisplayedNodes(), (node: DriveNode) => {
            ListItem() {
              Row({ space: 12 }) {
                if (this.selectMode) {
                  Stack({ alignContent: Alignment.Center }) {
                    if (this.selectedIds.includes(node.id)) {
                      Text('✓')
                        .fontSize(12)
                        .fontWeight(FontWeight.Bold)
                        .fontColor($r('app.color.text_on_brand'))
                    }
                  }
                  .width(20)
                  .height(20)
                  .borderRadius(10)
                  .backgroundColor(this.selectedIds.includes(node.id) ?
                    $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                  .border({
                    width: 1,
                    color: this.selectedIds.includes(node.id) ?
                      $r('app.color.brand_primary') : $r('app.color.border_strong')
                  })
                }

                DriveFileThumb({
                  spaceKey: this.spaceKey,
                  node: node,
                  thumbSize: 42,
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
                    Text(`${this.getFolderCounts().get(node.id) ?? 0} 个文件 · ${node.createdByName} · ${formatDriveShortTime(node.updatedAt)}`)
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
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

                if (!this.selectMode) {
                  Text('⋯')
                    .fontSize(18)
                    .fontColor($r('app.color.text_muted'))
                    .padding({ left: 6, right: 4, top: 4, bottom: 4 })
                    .bindMenu(this.buildNodeMenu(node))
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .backgroundColor(this.selectMode && this.selectedIds.includes(node.id) ?
                $r('app.color.brand_soft') : $r('app.color.bg_surface'))
              .borderRadius(12)
              .border({
                width: 1,
                color: this.selectMode && this.selectedIds.includes(node.id) ?
                  $r('app.color.brand_border') : $r('app.color.border_subtle')
              })
              .onClick(() => {
                this.handleNodeTap(node);
              })
            }
          }, (node: DriveNode): string => `${node.id}_${node.updatedAt}_${this.selectMode}_${this.selectedIds.includes(node.id)}`)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, top: 10, bottom: 16 })
      } else {
        Scroll() {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.getDisplayedNodes(), (node: DriveNode) => {
              Column({ space: 8 }) {
                Stack({ alignContent: Alignment.TopEnd }) {
                  Column() {
                    DriveFileThumb({
                      spaceKey: this.spaceKey,
                      node: node,
                      thumbSize: 64,
                      radius: 14
                    })
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Center)
                  .padding({ top: 8, bottom: 4 })

                  if (this.selectMode) {
                    Stack({ alignContent: Alignment.Center }) {
                      if (this.selectedIds.includes(node.id)) {
                        Text('✓')
                          .fontSize(10)
                          .fontWeight(FontWeight.Bold)
                          .fontColor($r('app.color.text_on_brand'))
                      }
                    }
                    .width(18)
                    .height(18)
                    .borderRadius(9)
                    .backgroundColor(this.selectedIds.includes(node.id) ?
                      $r('app.color.brand_primary') : $r('app.color.bg_muted'))
                    .border({
                      width: 1,
                      color: this.selectedIds.includes(node.id) ?
                        $r('app.color.brand_primary') : $r('app.color.border_strong')
                    })
                  } else {
                    Text('⋯')
                      .fontSize(16)
                      .fontColor($r('app.color.text_muted'))
                      .padding({ left: 6, right: 2 })
                      .bindMenu(this.buildNodeMenu(node))
                  }
                }
                .width('100%')

                Text(node.name)
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_title'))
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .textAlign(TextAlign.Center)
                  .width('100%')

                Text(node.kind === DRIVE_KIND_FOLDER ?
                  `${this.getFolderCounts().get(node.id) ?? 0} 个文件` : formatDriveSize(node.size))
                  .fontSize(10)
                  .fontColor($r('app.color.text_faint'))
              }
              .width('31%')
              .margin({ right: '2%', bottom: 10 })
              .padding({ left: 8, right: 8, top: 8, bottom: 10 })
              .backgroundColor(this.selectMode && this.selectedIds.includes(node.id) ?
                $r('app.color.brand_soft') : $r('app.color.bg_surface'))
              .borderRadius(12)
              .border({
                width: 1,
                color: this.selectMode && this.selectedIds.includes(node.id) ?
                  $r('app.color.brand_border') : $r('app.color.border_subtle')
              })
              .onClick(() => {
                this.handleNodeTap(node);
              })
            }, (node: DriveNode): string => `g_${node.id}_${node.updatedAt}_${this.selectMode}_${this.selectedIds.includes(node.id)}`)
          }
          .width('100%')
          .padding({ left: 16, right: 10, top: 10, bottom: 20 })
        }
        .width('100%')
        .layoutWeight(1)
      }

      // 多选底部工具栏
      if (this.selectMode) {
        Row({ space: 8 }) {
          Text(`已选 ${this.selectedIds.length}`)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_title'))

          Blank()

          if (this.getSelectedAvailableFiles().length > 0) {
            Button('发聊天')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(11)
              .fontColor($r('app.color.brand_text'))
              .backgroundColor($r('app.color.brand_soft'))
              .onClick(() => {
                this.openSendSheet(this.getSelectedAvailableFiles());
              })

            Button('复制')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(11)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .onClick(() => {
                this.openCopySheet(this.getSelectedAvailableFiles());
              })
          }

          if (this.store.canUseDriveShare && this.selectedIds.length > 0) {
            Button('分享')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(11)
              .fontColor($r('app.color.brand_text'))
              .backgroundColor($r('app.color.brand_soft'))
              .onClick(() => {
                this.openShareCreateSheet(this.getSelectedNodes());
              })
          }

          if (this.canManageAllSelected()) {
            Button('移动')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(11)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .onClick(() => {
                this.openMoveSheet(this.selectedIds);
              })

            Button('删除')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(11)
              .fontColor($r('app.color.semantic_danger_text'))
              .backgroundColor($r('app.color.semantic_danger_soft'))
              .onClick(() => {
                this.confirmDeleteNodes(this.getSelectedNodes());
              })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: Math.max(12, this.store.bottomAvoidVp + 6) })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  build() {
    Stack() {
      Column() {
        // 会话微盘模式的头部（标题 + 微盘文件/聊天文件双页签 + 关闭）
        if (this.mode === 'conversation') {
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(this.getSpaceTitle())
                .fontSize(17)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text('本会话共享微盘')
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            Text('关闭')
              .fontSize(14)
              .fontColor($r('app.color.brand_text'))
              .padding({ left: 8, right: 4, top: 4, bottom: 4 })
              .onClick(() => {
                this.onClose();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14, bottom: 10 })
          .backgroundColor($r('app.color.bg_base'))

          Row({ space: 8 }) {
            Button('微盘文件')
              .type(ButtonType.Capsule)
              .height(32)
              .layoutWeight(1)
              .fontSize(13)
              .fontWeight(this.activePane === 'files' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.activePane === 'files' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
              .backgroundColor(this.activePane === 'files' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
              .onClick(() => {
                this.activePane = 'files';
              })

            Button('聊天文件')
              .type(ButtonType.Capsule)
              .height(32)
              .layoutWeight(1)
              .fontSize(13)
              .fontWeight(this.activePane === 'chatFiles' ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.activePane === 'chatFiles' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
              .backgroundColor(this.activePane === 'chatFiles' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
              .onClick(() => {
                this.activePane = 'chatFiles';
                this.trashOpen = false;
                if (!this.chatFileLoaded) {
                  this.loadChatFilesPage(false).catch(() => {});
                }
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 10 })
          .backgroundColor($r('app.color.bg_base'))
          .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })
        }

        if (this.mode === 'conversation' && this.activePane === 'chatFiles') {
          this.buildChatFilesPane()
        } else if (this.trashOpen) {
          this.buildTrashPane()
        } else {
          this.buildFilesPane()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
      .bindSheet(this.sheetOpen!!, this.buildActiveSheet(), {
        detents: this.activeSheet === 'nameInput' ? [SheetSize.FIT_CONTENT] : [SheetSize.LARGE, SheetSize.MEDIUM],
        showClose: false,
        dragBar: true,
        backgroundColor: $r('app.color.bg_canvas'),
        onDisappear: () => {
          this.sheetOpen = false;
          this.activeSheet = 'none';
        }
      })

      if (this.previewOpen && this.previewEntries.length > 0) {
        ImageViewerModal({
          items: this.previewEntries.map<ImageViewerItem>((entry: DrivePreviewEntry): ImageViewerItem => entry.viewerItem),
          initialIndex: this.previewIndex,
          revision: this.drive.fileCacheRevision + this.store.chatFileCacheRevision,
          resolveLocalPath: (item: ImageViewerItem): string | null => {
            const entry = this.findPreviewEntry(item);
            if (entry === null) {
              return null;
            }
            const file: ChatAttachment | null | undefined = entry.driveNode ? entry.driveNode.file : entry.chatMessage?.attachment;
            return file ? this.drive.getCachedFilePath(file.sha256) : null;
          },
          resolvePlaceholderPath: (item: ImageViewerItem): string | null => {
            const entry = this.findPreviewEntry(item);
            if (entry === null) {
              return null;
            }
            const file: ChatAttachment | null | undefined = entry.driveNode ? entry.driveNode.file : entry.chatMessage?.attachment;
            return file && file.thumbnailSha256 ? this.drive.getCachedFilePath(file.thumbnailSha256) : null;
          },
          ensureLoaded: async (item: ImageViewerItem): Promise<void> => {
            const entry = this.findPreviewEntry(item);
            if (entry === null) {
              return;
            }
            if (entry.driveNode !== undefined) {
              await this.drive.ensureNodeFile(this.spaceKey, entry.driveNode);
            } else if (entry.chatMessage !== undefined && entry.chatMessage.attachment !== null &&
              entry.chatMessage.attachment !== undefined) {
              await this.store.ensureChatAttachmentFile(this.spaceKey, entry.chatMessage.id, entry.chatMessage.attachment);
            }
          },
          saveToUri: (localPath: string, destUri: string): Promise<void> => {
            return this.store.saveChatFileToUri(localPath, destUri);
          },
          onClose: () => {
            this.previewOpen = false;
          },
          onToast: (message: string) => {
            this.store.showToast(message);
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
