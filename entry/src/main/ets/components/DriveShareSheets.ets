import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { fileUri, picker } from '@kit.CoreFileKit';
import { promptAction } from '@kit.ArkUI';
import { ChatFileDownload } from '../common/chatFiles';
import { DRIVE_KIND_FILE, DRIVE_KIND_FOLDER, DRIVE_SHARE_DEFAULT_EXPIRES_DAYS } from '../common/constants';
import { driveFileBadge, driveFileTone, formatDriveSize } from '../common/driveLogic';
import {
  buildDriveShareLink, buildDriveShareText, DRIVE_SHARE_EXPIRY_OPTIONS, DriveShareExpiryOption,
  driveShareInvalidReason, driveShareStatusLabel, formatDriveShareExpiry, isSharedImageNode,
  isValidDriveShareCode, normalizeDriveSharePassword, parseDriveShareText, randomDriveSharePassword,
  sharedChildrenOf, sharedFolderChildCounts, sharedFolderPath, validateDriveSharePassword
} from '../common/driveShareLogic';
import { ChatConversationSummary } from '../models/chatModels';
import {
  DriveNode, DriveShare, ParsedShareLink, SharedContent, SharedNode, UpdateDriveShareRequest
} from '../models/driveModels';
import { AppRuntime } from '../services/AppRuntime';
import { ApiError, DownloadCancelSignal } from '../services/http/ApiClient';
import { AppStore } from '../stores/AppStore';
import { DownloadStore } from '../stores/DownloadStore';
import { DriveStore } from '../stores/DriveStore';
import {
  driveConversationShortLabel, DriveTargetSheet, driveToneColor, formatDriveShortTime
} from './DriveSheets';
import { ImageViewerItem, ImageViewerModal } from './ImageViewerModal';
import { WorkbenchAppIcon } from './WorkbenchAppIcon';

type SharePasswordMode = 'random' | 'custom' | 'none';

function copyPlainText(text: string, onSuccess: () => void, onFailure: () => void): void {
  try {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    pasteboard.getSystemPasteboard().setData(data).then(() => {
      onSuccess();
    }).catch(() => {
      onFailure();
    });
  } catch (error) {
    onFailure();
  }
}

@ComponentV2
struct SharedNodeThumb {
  @Require @Param shareCode: string;
  @Require @Param shareToken: string;
  @Require @Param node: SharedNode;
  @Param thumbSize: number = 40;
  @Param radius: number = 10;

  @Local drive: DriveStore = DriveStore.obtain();
  @Local resolvedHash: string = '';
  @Local loading: boolean = false;
  @Local failed: boolean = false;

  aboutToAppear(): void {
    this.ensureThumb();
  }

  @Monitor('shareCode', 'shareToken', 'node')
  onNodeChanged(): void {
    this.resolvedHash = '';
    this.failed = false;
    this.ensureThumb();
  }

  private ensureThumb(): void {
    if (!isSharedImageNode(this.node) || this.loading) {
      return;
    }
    const thumbHash = this.node.thumbnailSha256 ?? '';
    if (thumbHash.length > 0 && this.drive.getCachedFilePath(thumbHash) !== null) {
      this.resolvedHash = thumbHash;
      return;
    }
    if (this.drive.getCachedFilePath(this.node.sha256) !== null) {
      this.resolvedHash = this.node.sha256;
      return;
    }
    this.loading = true;
    const code = this.shareCode;
    const node = this.node;
    this.drive.resolveSharedImageHash(code, this.shareToken, node, true)
      .then((hash: string) => {
        if (this.node.id === node.id && this.shareCode === code) {
          this.resolvedHash = hash;
          this.failed = false;
        }
      })
      .catch(() => {
        if (this.node.id === node.id && this.shareCode === code) {
          this.failed = true;
        }
      })
      .finally(() => {
        if (this.node.id === node.id && this.shareCode === code) {
          this.loading = false;
        }
      });
  }

  private getImagePath(): string | null {
    const _rev = this.drive.fileCacheRevision;
    if (_rev < 0 || !isSharedImageNode(this.node) || this.failed) {
      return null;
    }
    if (this.resolvedHash.length > 0) {
      const hit = this.drive.getCachedFilePath(this.resolvedHash);
      if (hit !== null) {
        return hit;
      }
    }
    if (this.node.thumbnailSha256) {
      const hit = this.drive.getCachedFilePath(this.node.thumbnailSha256);
      if (hit !== null) {
        return hit;
      }
    }
    return this.drive.getCachedFilePath(this.node.sha256);
  }

  build() {
    if (this.node.kind === DRIVE_KIND_FOLDER) {
      WorkbenchAppIcon({
        icon: 'folder',
        color: 'blue',
        iconSize: this.thumbSize
      })
    } else if (this.node.sha256.length === 0) {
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
export struct DriveShareCreateSheet {
  @Require @Param spaceKey: string;
  @Require @Param nodes: DriveNode[];
  @Event onClose: () => void = () => {};

  @Local store: AppStore = AppStore.obtain();
  @Local drive: DriveStore = DriveStore.obtain();
  @Local expiresInDays: number | null = DRIVE_SHARE_DEFAULT_EXPIRES_DAYS;
  @Local passwordMode: SharePasswordMode = 'random';
  @Local randomPwd: string = randomDriveSharePassword();
  @Local customPwd: string = '';
  @Local withPasswordInLink: boolean = true;
  @Local submitting: boolean = false;
  @Local errorText: string = '';
  @Local createdShare: DriveShare | null = null;
  @Local pickingChat: boolean = false;
  @Local chatKeyword: string = '';
  @Local sendingChatId: string = '';

  private getTargetSummary(): string {
    if (this.nodes.length === 0) {
      return '';
    }
    if (this.nodes.length === 1) {
      return this.nodes[0].name;
    }
    return `${this.nodes[0].name} 等 ${this.nodes.length} 项`;
  }

  private getEffectivePassword(): string | null {
    if (this.passwordMode === 'none') {
      return null;
    }
    if (this.passwordMode === 'random') {
      return this.randomPwd;
    }
    return normalizeDriveSharePassword(this.customPwd);
  }

  private async submitCreate(): Promise<void> {
    if (this.submitting || this.nodes.length === 0) {
      return;
    }
    const pwd = this.getEffectivePassword();
    if (this.passwordMode === 'custom') {
      const err = validateDriveSharePassword(this.customPwd);
      if (err.length > 0) {
        this.errorText = err;
        return;
      }
    }
    this.submitting = true;
    this.errorText = '';
    try {
      const ids = this.nodes.map<string>((n: DriveNode): string => n.id);
      this.createdShare = await this.drive.createShare(this.spaceKey, ids, this.expiresInDays, pwd);
    } catch (error) {
      this.errorText = (error as Error).message || '创建分享失败';
    } finally {
      this.submitting = false;
    }
  }

  private getFilteredConversations(): ChatConversationSummary[] {
    const kw = this.chatKeyword.trim().toLowerCase();
    if (kw.length === 0) {
      return this.store.conversations;
    }
    return this.store.conversations.filter((conv: ChatConversationSummary): boolean =>
      conv.name.toLowerCase().includes(kw));
  }

  private async sendToConversation(conv: ChatConversationSummary): Promise<void> {
    if (this.createdShare === null || this.sendingChatId.length > 0) {
      return;
    }
    this.sendingChatId = conv.id;
    try {
      const text = buildDriveShareText(this.createdShare, this.drive.getServerUrl(), this.withPasswordInLink);
      await this.store.sendChatMessage(conv.id, text, null);
      this.store.showToast(`已发送分享到「${conv.name}」`);
      this.pickingChat = false;
    } catch (error) {
      this.store.showToast((error as Error).message || '发送失败');
    } finally {
      this.sendingChatId = '';
    }
  }

  build() {
    Column() {
      // 头部
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(this.pickingChat ? '发送分享到聊天' : (this.createdShare !== null ? '分享已创建' : '创建分享'))
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Text(this.getTargetSummary())
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(this.pickingChat ? '返回' : '关闭')
          .fontSize(14)
          .fontColor($r('app.color.brand_text'))
          .padding({ left: 8, right: 4, top: 4, bottom: 4 })
          .onClick(() => {
            if (this.pickingChat) {
              this.pickingChat = false;
            } else {
              this.onClose();
            }
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 12 })
      .backgroundColor($r('app.color.bg_base'))
      .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

      if (this.pickingChat && this.createdShare !== null) {
        Column({ space: 10 }) {
          TextInput({ placeholder: '搜索会话名称', text: this.chatKeyword })
            .width('100%')
            .height(38)
            .fontSize(13)
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_faint'))
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(999)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .padding({ left: 14, right: 14 })
            .onChange((val: string) => {
              this.chatKeyword = val;
            })

          List({ space: 8 }) {
            ForEach(this.getFilteredConversations(), (conv: ChatConversationSummary) => {
              ListItem() {
                Row({ space: 10 }) {
                  Column({ space: 2 }) {
                    Text(conv.name)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(driveConversationShortLabel(conv))
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Button(this.sendingChatId === conv.id ? '发送中…' : '发送')
                    .type(ButtonType.Capsule)
                    .height(30)
                    .fontSize(12)
                    .fontColor($r('app.color.text_on_brand'))
                    .backgroundColor($r('app.color.brand_primary'))
                    .enabled(this.sendingChatId.length === 0)
                    .onClick(() => {
                      this.sendToConversation(conv).catch(() => {});
                    })
                }
                .width('100%')
                .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.border_subtle') })
              }
            }, (conv: ChatConversationSummary): string => `${conv.id}_${this.sendingChatId === conv.id}`)
          }
          .width('100%')
          .layoutWeight(1)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, top: 12, bottom: Math.max(16, this.store.bottomAvoidVp + 10) })
      } else if (this.createdShare !== null) {
        Scroll() {
          Column({ space: 14 }) {
            Column({ space: 8 }) {
              Text('分享链接')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .width('100%')
              Text(buildDriveShareLink(this.createdShare, this.drive.getServerUrl(), this.withPasswordInLink))
                .fontSize(13)
                .fontColor($r('app.color.brand_text'))
                .width('100%')
                .padding(12)
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(10)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .copyOption(CopyOptions.LocalDevice)

              Row({ space: 12 }) {
                if (this.createdShare.password) {
                  Text(`提取码：${this.createdShare.password}`)
                    .fontSize(13)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_title'))
                } else {
                  Text('无提取码')
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                }
                Blank()
                Text(formatDriveShareExpiry(this.createdShare.expiresAt))
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
              }
              .width('100%')

              if (this.createdShare.password) {
                Row({ space: 8 }) {
                  Checkbox()
                    .select(this.withPasswordInLink)
                    .selectedColor($r('app.color.brand_primary'))
                    .onChange((checked: boolean) => {
                      this.withPasswordInLink = checked;
                    })
                  Text('链接里带上提取码（打开时自动填写）')
                    .fontSize(12)
                    .fontColor($r('app.color.text_primary'))
                }
                .width('100%')
                .onClick(() => {
                  this.withPasswordInLink = !this.withPasswordInLink;
                })
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.bg_base'))
            .borderRadius(14)
            .border({ width: 1, color: $r('app.color.border_subtle') })

            Row({ space: 10 }) {
              Button('复制链接')
                .type(ButtonType.Capsule)
                .layoutWeight(1)
                .height(40)
                .fontSize(13)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .onClick(() => {
                  const url = buildDriveShareLink(this.createdShare!, this.drive.getServerUrl(), this.withPasswordInLink);
                  copyPlainText(url, () => {
                    this.store.showToast('已复制分享链接');
                  }, () => {
                    this.store.showToast('复制失败');
                  });
                })

              Button('复制分享文案')
                .type(ButtonType.Capsule)
                .layoutWeight(1)
                .height(40)
                .fontSize(13)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.brand_primary'))
                .onClick(() => {
                  const text = buildDriveShareText(this.createdShare!, this.drive.getServerUrl(), this.withPasswordInLink);
                  copyPlainText(text, () => {
                    this.store.showToast('已复制链接与提取码');
                  }, () => {
                    this.store.showToast('复制失败');
                  });
                })
            }
            .width('100%')

            if (this.store.chatEnabled && this.store.conversations.length > 0) {
              Button('发送到聊天…')
                .type(ButtonType.Capsule)
                .width('100%')
                .height(40)
                .fontSize(13)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_surface'))
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .onClick(() => {
                  this.chatKeyword = '';
                  this.pickingChat = true;
                })
            }
          }
          .padding({ left: 16, right: 16, top: 14, bottom: Math.max(20, this.store.bottomAvoidVp + 12) })
        }
        .layoutWeight(1)
      } else {
        Scroll() {
          Column({ space: 16 }) {
            // 有效期
            Column({ space: 8 }) {
              Text('有效期')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title'))
                .width('100%')

              Row({ space: 8 }) {
                ForEach(DRIVE_SHARE_EXPIRY_OPTIONS, (opt: DriveShareExpiryOption) => {
                  Button(opt.label)
                    .type(ButtonType.Capsule)
                    .layoutWeight(1)
                    .height(34)
                    .fontSize(12)
                    .fontColor(this.expiresInDays === opt.days ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                    .backgroundColor(this.expiresInDays === opt.days ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
                    .border({
                      width: 1,
                      color: this.expiresInDays === opt.days ? $r('app.color.brand_primary') : $r('app.color.border_subtle')
                    })
                    .onClick(() => {
                      this.expiresInDays = opt.days;
                    })
                }, (opt: DriveShareExpiryOption): string => `${opt.days ?? 'forever'}_${this.expiresInDays === opt.days}`)
              }
              .width('100%')
            }
            .width('100%')

            // 提取码
            Column({ space: 8 }) {
              Text('提取码')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title'))
                .width('100%')

              Row({ space: 8 }) {
                Button('随机提取码')
                  .type(ButtonType.Capsule)
                  .layoutWeight(1)
                  .height(34)
                  .fontSize(12)
                  .fontColor(this.passwordMode === 'random' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                  .backgroundColor(this.passwordMode === 'random' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                  .onClick(() => {
                    this.passwordMode = 'random';
                    this.errorText = '';
                  })

                Button('自定义')
                  .type(ButtonType.Capsule)
                  .layoutWeight(1)
                  .height(34)
                  .fontSize(12)
                  .fontColor(this.passwordMode === 'custom' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                  .backgroundColor(this.passwordMode === 'custom' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                  .onClick(() => {
                    this.passwordMode = 'custom';
                    this.errorText = '';
                  })

                Button('不设提取码')
                  .type(ButtonType.Capsule)
                  .layoutWeight(1)
                  .height(34)
                  .fontSize(12)
                  .fontColor(this.passwordMode === 'none' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                  .backgroundColor(this.passwordMode === 'none' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                  .onClick(() => {
                    this.passwordMode = 'none';
                    this.errorText = '';
                  })
              }
              .width('100%')

              if (this.passwordMode === 'random') {
                Row({ space: 10 }) {
                  Text(this.randomPwd)
                    .fontSize(18)
                    .fontWeight(FontWeight.Bold)
                    .letterSpacing(3)
                    .fontColor($r('app.color.text_title'))
                  Blank()
                  Button('换一个')
                    .type(ButtonType.Capsule)
                    .height(30)
                    .fontSize(12)
                    .fontColor($r('app.color.brand_text'))
                    .backgroundColor($r('app.color.brand_soft'))
                    .onClick(() => {
                      this.randomPwd = randomDriveSharePassword();
                    })
                }
                .width('100%')
                .padding({ left: 14, right: 12, top: 10, bottom: 10 })
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.border_subtle') })
              } else if (this.passwordMode === 'custom') {
                TextInput({ placeholder: '输入 4–8 位字母或数字（不区分大小写）', text: this.customPwd })
                  .width('100%')
                  .height(42)
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                  .placeholderColor($r('app.color.text_faint'))
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(12)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .padding({ left: 14, right: 14 })
                  .onChange((val: string) => {
                    this.customPwd = val;
                    this.errorText = '';
                  })
              } else {
                Text('任何拿到链接的人都可以直接浏览和下载，请谨慎分享。')
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')
              }
            }
            .width('100%')

            if (this.errorText.length > 0) {
              Text(this.errorText)
                .fontSize(12)
                .fontColor($r('app.color.semantic_danger_text'))
                .width('100%')
            }

            Button(this.submitting ? '正在创建…' : '创建分享链接')
              .type(ButtonType.Capsule)
              .width('100%')
              .height(42)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .enabled(!this.submitting && this.nodes.length > 0)
              .onClick(() => {
                this.submitCreate().catch(() => {});
              })
          }
          .padding({ left: 16, right: 16, top: 14, bottom: Math.max(20, this.store.bottomAvoidVp + 12) })
        }
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
  }
}

@ComponentV2
export struct DriveMySharesSheet {
  @Event onClose: () => void = () => {};
  @Event onOpenShareLink: (link: ParsedShareLink) => void = () => {};

  @Local store: AppStore = AppStore.obtain();
  @Local drive: DriveStore = DriveStore.obtain();
  @Local shares: DriveShare[] = [];
  @Local loading: boolean = false;
  @Local errorText: string = '';

  // 编辑单条分享状态
  @Local editingShare: DriveShare | null = null;
  @Local editChangeExpiry: boolean = false;
  @Local editExpiresInDays: number | null = DRIVE_SHARE_DEFAULT_EXPIRES_DAYS;
  @Local editPasswordMode: 'keep' | 'random' | 'custom' | 'none' = 'keep';
  @Local editRandomPwd: string = randomDriveSharePassword();
  @Local editCustomPwd: string = '';
  @Local editSubmitting: boolean = false;
  @Local editError: string = '';

  aboutToAppear(): void {
    this.reload().catch(() => {});
  }

  private async reload(): Promise<void> {
    this.loading = true;
    this.errorText = '';
    try {
      this.shares = await this.drive.listShares();
    } catch (error) {
      this.errorText = (error as Error).message || '加载我的分享失败';
    } finally {
      this.loading = false;
    }
  }

  private startEdit(share: DriveShare): void {
    this.editingShare = share;
    this.editChangeExpiry = false;
    this.editExpiresInDays = DRIVE_SHARE_DEFAULT_EXPIRES_DAYS;
    this.editPasswordMode = 'keep';
    this.editRandomPwd = randomDriveSharePassword();
    this.editCustomPwd = share.password ?? '';
    this.editError = '';
  }

  private async submitEdit(): Promise<void> {
    if (this.editingShare === null || this.editSubmitting) {
      return;
    }
    const patch: UpdateDriveShareRequest = {};
    if (this.editChangeExpiry) {
      patch.expiresInDays = this.editExpiresInDays;
    }
    if (this.editPasswordMode === 'random') {
      patch.password = this.editRandomPwd;
    } else if (this.editPasswordMode === 'none') {
      patch.password = null;
    } else if (this.editPasswordMode === 'custom') {
      const err = validateDriveSharePassword(this.editCustomPwd);
      if (err.length > 0) {
        this.editError = err;
        return;
      }
      patch.password = normalizeDriveSharePassword(this.editCustomPwd);
    }
    if (patch.expiresInDays === undefined && patch.password === undefined) {
      this.editingShare = null;
      return;
    }
    this.editSubmitting = true;
    this.editError = '';
    try {
      const updated = await this.drive.updateShare(this.editingShare.id, patch);
      this.shares = this.shares.map<DriveShare>((s: DriveShare): DriveShare => s.id === updated.id ? updated : s);
      this.editingShare = null;
      this.store.showToast('已更新分享设置');
    } catch (error) {
      this.editError = (error as Error).message || '更新失败';
    } finally {
      this.editSubmitting = false;
    }
  }

  private confirmCancel(share: DriveShare): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '取消分享',
      message: `取消「${share.title}」后，分享链接将立即失效。`,
      buttons: [
        { text: '再想想', color: $r('app.color.text_muted') },
        { text: '取消分享', color: $r('app.color.semantic_danger_text') }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse) => {
      if (res.index === 1) {
        this.drive.cancelShares([share.id]).then(() => {
          this.shares = this.shares.filter((s: DriveShare): boolean => s.id !== share.id);
          this.store.showToast('已取消分享');
        }).catch((error: Error) => {
          this.store.showToast(error.message || '取消分享失败');
        });
      }
    }).catch(() => {});
  }

  private statusColor(status: string): Resource {
    if (status === 'active') {
      return $r('app.color.semantic_success_text');
    }
    if (status === 'expired') {
      return $r('app.color.semantic_warning_text');
    }
    return $r('app.color.semantic_danger_text');
  }

  private statusBg(status: string): Resource {
    if (status === 'active') {
      return $r('app.color.semantic_success_soft');
    }
    if (status === 'expired') {
      return $r('app.color.semantic_warning_soft');
    }
    return $r('app.color.semantic_danger_soft');
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(this.editingShare !== null ? '修改分享设置' : '我的分享')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
          Text(this.editingShare !== null ? this.editingShare.title : `共 ${this.shares.length} 条分享记录`)
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.editingShare !== null) {
          Text('返回')
            .fontSize(14)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 8, right: 4, top: 4, bottom: 4 })
            .onClick(() => {
              this.editingShare = null;
            })
        } else {
          Text('刷新')
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .onClick(() => {
              this.reload().catch(() => {});
            })
          Text('关闭')
            .fontSize(14)
            .fontColor($r('app.color.brand_text'))
            .padding({ left: 4, right: 4, top: 4, bottom: 4 })
            .onClick(() => {
              this.onClose();
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 12 })
      .backgroundColor($r('app.color.bg_base'))
      .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

      if (this.editingShare !== null) {
        Scroll() {
          Column({ space: 14 }) {
            Row({ space: 8 }) {
              Checkbox()
                .select(this.editChangeExpiry)
                .selectedColor($r('app.color.brand_primary'))
                .onChange((checked: boolean) => {
                  this.editChangeExpiry = checked;
                })
              Text('重设有效期（从现在起计算）')
                .fontSize(13)
                .fontColor($r('app.color.text_title'))
            }
            .width('100%')
            .onClick(() => {
              this.editChangeExpiry = !this.editChangeExpiry;
            })

            if (this.editChangeExpiry) {
              Row({ space: 8 }) {
                ForEach(DRIVE_SHARE_EXPIRY_OPTIONS, (opt: DriveShareExpiryOption) => {
                  Button(opt.label)
                    .type(ButtonType.Capsule)
                    .layoutWeight(1)
                    .height(34)
                    .fontSize(12)
                    .fontColor(this.editExpiresInDays === opt.days ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
                    .backgroundColor(this.editExpiresInDays === opt.days ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
                    .onClick(() => {
                      this.editExpiresInDays = opt.days;
                    })
                }, (opt: DriveShareExpiryOption): string => `edit_${opt.days ?? 'forever'}_${this.editExpiresInDays === opt.days}`)
              }
              .width('100%')
            }

            Text('提取码')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_title'))
              .width('100%')

            Row({ space: 6 }) {
              Button('保持不变')
                .type(ButtonType.Capsule)
                .layoutWeight(1)
                .height(32)
                .fontSize(11)
                .fontColor(this.editPasswordMode === 'keep' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                .backgroundColor(this.editPasswordMode === 'keep' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                .onClick(() => {
                  this.editPasswordMode = 'keep';
                  this.editError = '';
                })
              Button('换随机码')
                .type(ButtonType.Capsule)
                .layoutWeight(1)
                .height(32)
                .fontSize(11)
                .fontColor(this.editPasswordMode === 'random' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                .backgroundColor(this.editPasswordMode === 'random' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                .onClick(() => {
                  this.editPasswordMode = 'random';
                  this.editError = '';
                })
              Button('自定义')
                .type(ButtonType.Capsule)
                .layoutWeight(1)
                .height(32)
                .fontSize(11)
                .fontColor(this.editPasswordMode === 'custom' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                .backgroundColor(this.editPasswordMode === 'custom' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                .onClick(() => {
                  this.editPasswordMode = 'custom';
                  this.editError = '';
                })
              Button('不设')
                .type(ButtonType.Capsule)
                .layoutWeight(1)
                .height(32)
                .fontSize(11)
                .fontColor(this.editPasswordMode === 'none' ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                .backgroundColor(this.editPasswordMode === 'none' ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
                .onClick(() => {
                  this.editPasswordMode = 'none';
                  this.editError = '';
                })
            }
            .width('100%')

            if (this.editPasswordMode === 'random') {
              Row({ space: 10 }) {
                Text(this.editRandomPwd)
                  .fontSize(18)
                  .fontWeight(FontWeight.Bold)
                  .letterSpacing(3)
                  .fontColor($r('app.color.text_title'))
                Blank()
                Button('换一个')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .fontColor($r('app.color.brand_text'))
                  .backgroundColor($r('app.color.brand_soft'))
                  .onClick(() => {
                    this.editRandomPwd = randomDriveSharePassword();
                  })
              }
              .width('100%')
              .padding({ left: 14, right: 12, top: 10, bottom: 10 })
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(12)
            } else if (this.editPasswordMode === 'custom') {
              TextInput({ placeholder: '4–8 位字母或数字', text: this.editCustomPwd })
                .width('100%')
                .height(42)
                .fontSize(14)
                .fontColor($r('app.color.text_primary'))
                .placeholderColor($r('app.color.text_faint'))
                .backgroundColor($r('app.color.bg_surface'))
                .borderRadius(12)
                .border({ width: 1, color: $r('app.color.border_subtle') })
                .padding({ left: 14, right: 14 })
                .onChange((val: string) => {
                  this.editCustomPwd = val;
                  this.editError = '';
                })
            }

            if (this.editError.length > 0) {
              Text(this.editError)
                .fontSize(12)
                .fontColor($r('app.color.semantic_danger_text'))
                .width('100%')
            }

            Button(this.editSubmitting ? '正在保存…' : '保存修改')
              .type(ButtonType.Capsule)
              .width('100%')
              .height(40)
              .fontSize(14)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .enabled(!this.editSubmitting)
              .onClick(() => {
                this.submitEdit().catch(() => {});
              })
          }
          .padding({ left: 16, right: 16, top: 14, bottom: Math.max(20, this.store.bottomAvoidVp + 12) })
        }
        .layoutWeight(1)
      } else if (this.loading && this.shares.length === 0) {
        Column({ space: 8 }) {
          LoadingProgress().width(28).height(28).color($r('app.color.brand_primary'))
          Text('正在加载我的分享…')
            .fontSize(13)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.errorText.length > 0 && this.shares.length === 0) {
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
              this.reload().catch(() => {});
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.shares.length === 0) {
        Column({ space: 6 }) {
          Text('还没有分享记录')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
          Text('在微盘里对文件或文件夹点击“分享…”即可生成链接')
            .fontSize(12)
            .fontColor($r('app.color.text_faint'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        List({ space: 10 }) {
          ForEach(this.shares, (share: DriveShare) => {
            ListItem() {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Text(share.title)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_title'))
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })

                  Text(driveShareStatusLabel(share.status))
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.statusColor(share.status))
                    .backgroundColor(this.statusBg(share.status))
                    .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                    .borderRadius(999)
                }
                .width('100%')

                Text(`${share.spaceName} · ${formatDriveShareExpiry(share.expiresAt)} · ${share.password ? `提取码 ${share.password}` : '无提取码'}`)
                  .fontSize(11)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')

                if (share.status === 'invalid' && driveShareInvalidReason(share).length > 0) {
                  Text(driveShareInvalidReason(share))
                    .fontSize(11)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .width('100%')
                }

                Text(`浏览 ${share.viewCount} · 下载 ${share.downloadCount} · 保存 ${share.saveCount} · 建于 ${formatDriveShortTime(share.createdAt)}`)
                  .fontSize(11)
                  .fontColor($r('app.color.text_faint'))
                  .width('100%')

                Row({ space: 8 }) {
                  if (share.status === 'active') {
                    Button('复制文案')
                      .type(ButtonType.Capsule)
                      .height(28)
                      .fontSize(11)
                      .fontColor($r('app.color.brand_text'))
                      .backgroundColor($r('app.color.brand_soft'))
                      .onClick(() => {
                        const txt = buildDriveShareText(share, this.drive.getServerUrl(), true);
                        copyPlainText(txt, () => {
                          this.store.showToast('已复制分享链接与提取码');
                        }, () => {
                          this.store.showToast('复制失败');
                        });
                      })

                    Button('打开')
                      .type(ButtonType.Capsule)
                      .height(28)
                      .fontSize(11)
                      .fontColor($r('app.color.text_primary'))
                      .backgroundColor($r('app.color.bg_muted'))
                      .onClick(() => {
                        this.onOpenShareLink({
                          code: share.code,
                          password: share.password ?? ''
                        });
                      })
                  }

                  Button('修改')
                    .type(ButtonType.Capsule)
                    .height(28)
                    .fontSize(11)
                    .fontColor($r('app.color.text_primary'))
                    .backgroundColor($r('app.color.bg_muted'))
                    .onClick(() => {
                      this.startEdit(share);
                    })

                  Blank()

                  Button('取消分享')
                    .type(ButtonType.Capsule)
                    .height(28)
                    .fontSize(11)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .backgroundColor($r('app.color.semantic_danger_soft'))
                    .onClick(() => {
                      this.confirmCancel(share);
                    })
                }
                .width('100%')
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_subtle') })
            }
          }, (share: DriveShare): string => `${share.id}_${share.status}_${share.password ?? ''}_${share.expiresAt ?? ''}_${share.viewCount}_${share.downloadCount}_${share.saveCount}`)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, top: 12, bottom: Math.max(16, this.store.bottomAvoidVp + 10) })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
  }
}

interface SharedPreviewEntry {
  viewerItem: ImageViewerItem;
  node: SharedNode;
}

@ComponentV2
export struct DriveShareOpenSheet {
  @Param initialCode: string = '';
  @Param initialPassword: string = '';
  @Param fallbackUrl: string = '';
  @Event onClose: () => void = () => {};
  @Event onFallbackBrowser: (url: string) => void = () => {};

  @Local store: AppStore = AppStore.obtain();
  @Local drive: DriveStore = DriveStore.obtain();

  @Local inputText: string = '';
  @Local code: string = '';
  @Local password: string = '';
  @Local loading: boolean = false;
  @Local errorText: string = '';
  @Local needsPasswordPrompt: boolean = false;
  @Local canFallbackExternal: boolean = false;

  @Local content: SharedContent | null = null;
  @Local folderId: string | null = null;
  @Local selectMode: boolean = false;
  @Local selectedIds: string[] = [];

  @Local saveSheetOpen: boolean = false;
  @Local saveIds: string[] = [];

  @Local previewEntries: SharedPreviewEntry[] = [];
  @Local previewIndex: number = 0;
  @Local previewOpen: boolean = false;

  aboutToAppear(): void {
    if (this.initialCode.length > 0) {
      this.code = this.initialCode;
      this.password = this.initialPassword;
      this.tryOpen(this.initialCode, this.initialPassword).catch(() => {});
    }
  }

  private async tryOpen(targetCode: string, targetPwd: string): Promise<void> {
    const cleanCode = targetCode.trim();
    if (!isValidDriveShareCode(cleanCode)) {
      this.errorText = '未识别到有效的微盘分享链接或分享码';
      return;
    }
    this.code = cleanCode;
    this.password = normalizeDriveSharePassword(targetPwd);
    this.loading = true;
    this.errorText = '';
    this.needsPasswordPrompt = false;
    this.canFallbackExternal = false;
    try {
      this.content = await this.drive.openShared(cleanCode, this.password);
      this.folderId = null;
      this.selectMode = false;
      this.selectedIds = [];
    } catch (error) {
      if (error instanceof ApiError) {
        if (error.statusCode === 403 || error.statusCode === 401) {
          this.needsPasswordPrompt = true;
          this.errorText = this.password.length > 0 ? (error.message || '提取码不正确，请重新输入') : '该分享需要提取码';
        } else {
          this.errorText = error.message || '无法打开分享';
          if (error.statusCode === 404 && this.fallbackUrl.length > 0) {
            this.canFallbackExternal = true;
          }
        }
      } else {
        this.errorText = (error as Error).message || '无法打开分享';
      }
    } finally {
      this.loading = false;
    }
  }

  private handleParseAndOpen(): void {
    const parsed = parseDriveShareText(this.inputText);
    if (parsed === null) {
      this.errorText = '请粘贴微盘分享链接、分享文案或 10 位分享码';
      return;
    }
    const pwd = this.password.trim().length > 0 ? this.password : parsed.password;
    this.tryOpen(parsed.code, pwd).catch(() => {});
  }

  private getDisplayedNodes(): SharedNode[] {
    if (this.content === null) {
      return [];
    }
    return sharedChildrenOf(this.content.nodes, this.folderId);
  }

  private getBreadcrumbs(): SharedNode[] {
    if (this.content === null) {
      return [];
    }
    return sharedFolderPath(this.content.nodes, this.folderId);
  }

  private getFolderCounts(): Map<string, number> {
    if (this.content === null) {
      return new Map<string, number>();
    }
    return sharedFolderChildCounts(this.content.nodes);
  }

  private toggleSelected(id: string): void {
    if (this.selectedIds.includes(id)) {
      this.selectedIds = this.selectedIds.filter((s: string): boolean => s !== id);
    } else {
      this.selectedIds = this.selectedIds.concat(id);
    }
  }

  private openSaveSheet(ids: string[]): void {
    this.saveIds = ids;
    this.saveSheetOpen = true;
  }

  private openImagePreview(target: SharedNode): void {
    if (this.content === null) {
      return;
    }
    const images = this.getDisplayedNodes().filter((node: SharedNode): boolean => isSharedImageNode(node));
    const list = images.length > 0 ? images : [target];
    const entries: SharedPreviewEntry[] = list.map<SharedPreviewEntry>((node: SharedNode): SharedPreviewEntry => ({
      viewerItem: {
        id: node.id,
        title: node.name,
        subtitle: formatDriveSize(node.size),
        fileName: node.name,
        available: node.sha256.length > 0
      },
      node: node
    }));
    const idx = Math.max(0, entries.findIndex((e: SharedPreviewEntry): boolean => e.node.id === target.id));
    this.previewEntries = entries;
    this.previewIndex = idx;
    this.previewOpen = true;
  }

  private findPreviewEntry(item: ImageViewerItem): SharedPreviewEntry | null {
    return this.previewEntries.find((e: SharedPreviewEntry): boolean => e.viewerItem.id === item.id) ?? null;
  }

  private async downloadNodeFile(node: SharedNode): Promise<void> {
    if (this.content === null || node.kind !== DRIVE_KIND_FILE || node.sha256.length === 0) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    const shareCode = this.content.info.code;
    const shareToken = this.content.token;
    const downloadId = `share:${shareCode}:${node.id}`;
    if (DownloadStore.obtain().isDownloading(downloadId)) {
      this.store.showToast('正在下载');
      return;
    }
    try {
      const abilityContext = hostContext as common.UIAbilityContext;
      const docPicker = new picker.DocumentViewPicker(abilityContext);
      const saveOptions = new picker.DocumentSaveOptions();
      saveOptions.newFileNames = [node.name];
      const uris = await docPicker.save(saveOptions);
      if (uris.length === 0 || uris[0].length === 0) {
        return;
      }
      const target: ChatFileDownload = {
        sha256: node.sha256,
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
          AppRuntime.getInstance().getChatFileManager().ensureSharedNodeFile(
            shareCode, shareToken, node.id, target, onProgress, signal)
      );
      if (result === 'saved') {
        this.store.showToast('已保存');
      } else if (result === 'cancelled') {
        this.store.showToast('已取消');
      } else {
        this.store.showToast('正在下载');
      }
    } catch (error) {
      this.store.showToast((error as Error).message || '下载保存失败');
    }
  }

  @Builder
  private buildSaveTargetSheet() {
    DriveTargetSheet({
      mode: 'saveShare',
      title: '保存到微盘',
      subtitle: this.saveIds.length > 0 ? `保存选中的 ${this.saveIds.length} 项` : '保存分享中的全部内容',
      saveShareCode: this.content?.info.code ?? this.code,
      saveSharePassword: this.password,
      saveShareNodeIds: this.saveIds,
      onClose: () => {
        this.saveSheetOpen = false;
      },
      onDone: (msg: string) => {
        this.selectMode = false;
        this.selectedIds = [];
        this.store.showToast(msg);
      }
    })
  }

  build() {
    Stack() {
      Column() {
        // 顶部栏
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(this.content !== null ? this.content.info.title : '打开微盘分享')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.content !== null) {
              Text(`${this.content.info.sharerName} 分享 · ${formatDriveShareExpiry(this.content.info.expiresAt)}`)
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            } else {
              Text('粘贴同服务器分享链接或分享文案')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
            }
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
        .padding({ left: 16, right: 16, top: 14, bottom: 12 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        if (this.content === null) {
          Scroll() {
            Column({ space: 14 }) {
              if (this.loading) {
                Column({ space: 8 }) {
                  LoadingProgress().width(30).height(30).color($r('app.color.brand_primary'))
                  Text('正在打开分享…')
                    .fontSize(13)
                    .fontColor($r('app.color.text_muted'))
                }
                .width('100%')
                .padding({ top: 32, bottom: 24 })
                .justifyContent(FlexAlign.Center)
              } else {
                if (this.initialCode.length === 0 || !this.needsPasswordPrompt) {
                  TextArea({
                    placeholder: '粘贴分享链接、包含链接和提取码的文字，或 10 位分享码',
                    text: this.inputText
                  })
                    .width('100%')
                    .height(92)
                    .fontSize(14)
                    .fontColor($r('app.color.text_primary'))
                    .placeholderColor($r('app.color.text_faint'))
                    .backgroundColor($r('app.color.bg_surface'))
                    .borderRadius(12)
                    .border({ width: 1, color: $r('app.color.border_subtle') })
                    .padding(12)
                    .onChange((val: string) => {
                      this.inputText = val;
                      this.errorText = '';
                      const parsed = parseDriveShareText(val);
                      if (parsed !== null && parsed.password.length > 0 && this.password.length === 0) {
                        this.password = parsed.password;
                      }
                    })
                }

                TextInput({ placeholder: '提取码（无提取码可留空）', text: this.password })
                  .width('100%')
                  .height(42)
                  .fontSize(14)
                  .fontColor($r('app.color.text_primary'))
                  .placeholderColor($r('app.color.text_faint'))
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(12)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .padding({ left: 14, right: 14 })
                  .onChange((val: string) => {
                    this.password = val;
                    this.errorText = '';
                  })

                if (this.errorText.length > 0) {
                  Text(this.errorText)
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .width('100%')
                }

                Button(this.needsPasswordPrompt ? '验证提取码' : '打开分享')
                  .type(ButtonType.Capsule)
                  .width('100%')
                  .height(42)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.brand_primary'))
                  .onClick(() => {
                    if (this.code.length > 0 && this.inputText.trim().length === 0) {
                      this.tryOpen(this.code, this.password).catch(() => {});
                    } else {
                      this.handleParseAndOpen();
                    }
                  })

                if (this.canFallbackExternal && this.fallbackUrl.length > 0) {
                  Button('改用系统浏览器打开')
                    .type(ButtonType.Capsule)
                    .width('100%')
                    .height(38)
                    .fontSize(13)
                    .fontColor($r('app.color.text_primary'))
                    .backgroundColor($r('app.color.bg_surface'))
                    .border({ width: 1, color: $r('app.color.border_subtle') })
                    .onClick(() => {
                      const url = this.fallbackUrl;
                      this.onClose();
                      this.onFallbackBrowser(url);
                    })
                }
              }
            }
            .padding({ left: 16, right: 16, top: 16, bottom: Math.max(20, this.store.bottomAvoidVp + 12) })
          }
          .layoutWeight(1)
        } else {
          // 操作条 + 面包屑
          Row({ space: 8 }) {
            Button(this.selectMode ? '取消多选' : '选择')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(12)
              .fontColor(this.selectMode ? $r('app.color.brand_text') : $r('app.color.text_muted'))
              .backgroundColor(this.selectMode ? $r('app.color.brand_soft') : $r('app.color.bg_muted'))
              .onClick(() => {
                this.selectMode = !this.selectMode;
                this.selectedIds = [];
              })

            Blank()

            Button(this.selectMode && this.selectedIds.length > 0 ? `保存选中 (${this.selectedIds.length})` : '全部保存到微盘')
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(12)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .onClick(() => {
                this.openSaveSheet(this.selectMode && this.selectedIds.length > 0 ? this.selectedIds : []);
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10, bottom: 8 })

          // 面包屑
          Scroll() {
            Row({ space: 6 }) {
              Text('全部文件')
                .fontSize(12)
                .fontWeight(this.folderId === null ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(this.folderId === null ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                .onClick(() => {
                  this.folderId = null;
                })
              ForEach(this.getBreadcrumbs(), (crumb: SharedNode) => {
                Text('›')
                  .fontSize(12)
                  .fontColor($r('app.color.text_faint'))
                Text(crumb.name)
                  .fontSize(12)
                  .fontWeight(this.folderId === crumb.id ? FontWeight.Bold : FontWeight.Normal)
                  .fontColor(this.folderId === crumb.id ? $r('app.color.brand_text') : $r('app.color.text_muted'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 120 })
                  .onClick(() => {
                    this.folderId = crumb.id;
                  })
              }, (crumb: SharedNode): string => crumb.id)
            }
            .padding({ left: 16, right: 16, bottom: 6 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')

          if (this.getDisplayedNodes().length === 0) {
            Column({ space: 6 }) {
              Text('此文件夹为空')
                .fontSize(14)
                .fontColor($r('app.color.text_muted'))
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else {
            List({ space: 8 }) {
              ForEach(this.getDisplayedNodes(), (node: SharedNode) => {
                ListItem() {
                  Row({ space: 10 }) {
                    if (this.selectMode) {
                      Checkbox()
                        .select(this.selectedIds.includes(node.id))
                        .selectedColor($r('app.color.brand_primary'))
                        .onChange(() => {
                          this.toggleSelected(node.id);
                        })
                    }

                    SharedNodeThumb({
                      shareCode: this.content!.info.code,
                      shareToken: this.content!.token,
                      node: node,
                      thumbSize: 40,
                      radius: 10
                    })

                    Column({ space: 3 }) {
                      Text(node.name)
                        .fontSize(14)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_title'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(node.kind === DRIVE_KIND_FOLDER
                        ? `${this.getFolderCounts().get(node.id) ?? 0} 项`
                        : `${formatDriveSize(node.size)} · ${formatDriveShortTime(node.updatedAt)}`)
                        .fontSize(11)
                        .fontColor($r('app.color.text_faint'))
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    if (!this.selectMode) {
                      if (node.kind === DRIVE_KIND_FILE && node.sha256.length > 0) {
                        Button('下载')
                          .type(ButtonType.Capsule)
                          .height(28)
                          .fontSize(11)
                          .fontColor($r('app.color.brand_text'))
                          .backgroundColor($r('app.color.brand_soft'))
                          .onClick(() => {
                            this.downloadNodeFile(node).catch(() => {});
                          })
                      }
                      Button('存微盘')
                        .type(ButtonType.Capsule)
                        .height(28)
                        .fontSize(11)
                        .fontColor($r('app.color.text_primary'))
                        .backgroundColor($r('app.color.bg_muted'))
                        .onClick(() => {
                          this.openSaveSheet([node.id]);
                        })
                    }
                  }
                  .width('100%')
                  .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(12)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onClick(() => {
                    if (this.selectMode) {
                      this.toggleSelected(node.id);
                    } else if (node.kind === DRIVE_KIND_FOLDER) {
                      this.folderId = node.id;
                    } else if (isSharedImageNode(node)) {
                      this.openImagePreview(node);
                    } else if (node.sha256.length > 0) {
                      this.downloadNodeFile(node).catch(() => {});
                    }
                  })
                }
              }, (node: SharedNode): string => `${node.id}_${this.selectMode}_${this.selectedIds.includes(node.id)}`)
            }
            .width('100%')
            .layoutWeight(1)
            .padding({ left: 16, right: 16, top: 4, bottom: Math.max(16, this.store.bottomAvoidVp + 10) })
          }
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
      .bindSheet(this.saveSheetOpen!!, this.buildSaveTargetSheet(), {
        detents: [SheetSize.LARGE, SheetSize.MEDIUM],
        showClose: false,
        dragBar: true,
        backgroundColor: $r('app.color.bg_canvas'),
        onDisappear: () => {
          this.saveSheetOpen = false;
        }
      })

      if (this.previewOpen && this.previewEntries.length > 0 && this.content !== null) {
        ImageViewerModal({
          items: this.previewEntries.map<ImageViewerItem>((entry: SharedPreviewEntry): ImageViewerItem => entry.viewerItem),
          initialIndex: this.previewIndex,
          revision: this.drive.fileCacheRevision,
          resolveLocalPath: (item: ImageViewerItem): string | null => {
            const entry = this.findPreviewEntry(item);
            return entry !== null ? this.drive.getCachedFilePath(entry.node.sha256) : null;
          },
          resolvePlaceholderPath: (item: ImageViewerItem): string | null => {
            const entry = this.findPreviewEntry(item);
            return entry !== null && entry.node.thumbnailSha256 ?
              this.drive.getCachedFilePath(entry.node.thumbnailSha256) : null;
          },
          ensureLoaded: async (item: ImageViewerItem): Promise<void> => {
            const entry = this.findPreviewEntry(item);
            if (entry !== null && this.content !== null) {
              await this.drive.ensureSharedNodeFile(this.content.info.code, this.content.token, entry.node);
            }
          },
          saveToUri: (localPath: string, destUri: string): Promise<void> => {
            return this.store.saveChatFileToUri(localPath, destUri);
          },
          onClose: () => {
            this.previewOpen = false;
          },
          onToast: (msg: string) => {
            this.store.showToast(msg);
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
