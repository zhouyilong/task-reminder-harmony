import { bundleManager } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { AvatarCropState } from '../../common/avatarCrop';
import { formatFileSize } from '../../common/chatFiles';
import { AvatarCropSheet, captureAvatarWithCamera, pickAvatarFromGallery } from '../../components/AvatarCropSheet';
import { ChatAvatar } from '../../components/ChatAvatar';
import { SyncStatusCode, TaskStatus, ThemeMode } from '../../models/kinds';
import { isNoteTask, isTodoTask, SyncTaskRow } from '../../models/syncModels';
import { AppStore } from '../../stores/AppStore';
import { startQrLoginScan } from '../auth/QrLoginConfirmView';

@ComponentV2
struct MineGridTile {
  @Require @Param title: string;
  @Param subtitle: string = '';
  @Require @Param iconChar: string;
  @Require @Param iconBg: Resource;
  @Require @Param iconFg: Resource;
  @Event onTap: () => void = () => {};

  build() {
    Column({ space: 6 }) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width(42)
          .height(42)
          .borderRadius(12)
          .backgroundColor(this.iconBg)
        Text(this.iconChar)
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.iconFg)
      }

      Text(this.title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_title'))

      if (this.subtitle.length > 0) {
        Text(this.subtitle)
          .fontSize(11)
          .fontColor($r('app.color.text_faint'))
      }
    }
    .layoutWeight(1)
    .padding({ top: 10, bottom: 10 })
    .alignItems(HorizontalAlign.Center)
    .onClick(() => {
      this.onTap();
    })
  }
}

@ComponentV2
struct MineSettingRow {
  @Require @Param label: string;
  @Param subtitle: string = '';
  @Require @Param value: string;
  @Require @Param valueColor: Resource;
  @Param showDivider: boolean = true;
  @Event onTap: () => void = () => {};

  build() {
    Column() {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(this.label)
            .fontSize(15)
            .fontColor($r('app.color.text_title'))
          if (this.subtitle.length > 0) {
            Text(this.subtitle)
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Row({ space: 4 }) {
          Text(this.value)
            .fontSize(13)
            .fontColor(this.valueColor)
          Text('›')
            .fontSize(16)
            .fontColor($r('app.color.text_faint'))
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 16, right: 16, top: 14, bottom: 14 })
      .onClick(() => {
        this.onTap();
      })

      if (this.showDivider) {
        Divider()
          .color($r('app.color.border_subtle'))
          .margin({ left: 16, right: 16 })
      }
    }
  }
}

@ComponentV2
export struct MineView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();
  @Local clearingChatCache: boolean = false;
  @Local versionLabel: string = '—';
  @Local avatarCropUri: string = '';
  @Local avatarCropOpen: boolean = false;

  aboutToAppear(): void {
    this.loadVersionLabel();
    if (this.store.chatEnabled) {
      this.store.refreshChatCacheStats().catch(() => {});
      this.store.refreshMyAvatarAndContacts().catch(() => {});
    }
  }

  private async loadVersionLabel(): Promise<void> {
    try {
      const info = await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      const version = info.versionName.trim();
      this.versionLabel = version.length > 0 ? `v${version}` : '—';
    } catch {
      this.versionLabel = '—';
    }
  }

  private getChatCacheSummary(): string {
    if (this.clearingChatCache) {
      return '清理中…';
    }
    if (this.store.chatCacheFileCount <= 0) {
      return '暂无缓存';
    }
    return `${formatFileSize(this.store.chatCacheSizeBytes)} · ${this.store.chatCacheFileCount} 个`;
  }

  private confirmClearChatCache(): void {
    if (this.clearingChatCache) {
      return;
    }
    if (this.store.chatCacheFileCount <= 0) {
      this.store.showToast('当前没有可清理的聊天文件缓存');
      return;
    }
    this.getUIContext().getPromptAction().showDialog({
      title: '清理聊天文件缓存',
      message: `将清理本机缓存的 ${this.store.chatCacheFileCount} 个图片与文件（共 ${formatFileSize(this.store.chatCacheSizeBytes)}），不会影响云端消息记录。`,
      buttons: [
        { text: '取消', color: $r('app.color.text_muted') },
        { text: '清理', color: $r('app.color.semantic_danger_text') }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 1) {
        this.clearingChatCache = true;
        this.store.clearChatFileCache().then(() => {
          this.store.showToast('已清理聊天文件缓存');
        }).catch(() => {
          this.store.showToast('清理缓存失败');
        }).finally(() => {
          this.clearingChatCache = false;
        });
      }
    }).catch(() => {});
  }

  private getThemeLabel(): string {
    if (this.store.themeMode === ThemeMode.LIGHT) {
      return '浅色模式';
    }
    if (this.store.themeMode === ThemeMode.DARK) {
      return '深色模式';
    }
    return '跟随系统';
  }

  private cycleTheme(): void {
    const next = this.store.themeMode === ThemeMode.SYSTEM
      ? ThemeMode.LIGHT
      : (this.store.themeMode === ThemeMode.LIGHT ? ThemeMode.DARK : ThemeMode.SYSTEM);
    this.store.setThemeMode(next).catch(() => {});
  }

  private getReminderSummary(): string {
    if (!this.store.notificationEnabled) {
      return '未开启通知权限';
    }
    if (!this.store.agentAvailable || this.store.reminderLastError.length > 0) {
      return '已授权 · 前台提醒';
    }
    return `已授权 · ${this.store.scheduledReminders}/${this.store.maxReminderSlots} 待触发`;
  }

  private getReminderSubtitle(): string {
    if (!this.store.notificationEnabled) {
      return this.store.reminderLastError.length > 0
        ? this.store.reminderLastError
        : '点击申请系统通知授权，用于待办与循环提醒';
    }
    if (this.store.reminderLastError.length > 0) {
      return `前台提醒已启用（${this.store.reminderLastError}）`;
    }
    if (!this.store.agentAvailable) {
      return '前台定时提醒已启用，当前设备不支持后台代理提醒';
    }
    return this.store.scheduledReminders > 0
      ? `未来最近 ${this.store.scheduledReminders} 条已注册系统代理提醒（上限 ${this.store.maxReminderSlots} 条）`
      : `当前暂无未来待触发提醒（代理窗口上限 ${this.store.maxReminderSlots} 条）`;
  }

  private getPendingTaskCount(): number {
    return this.store.tasks.filter((task: SyncTaskRow): boolean =>
      task.status !== TaskStatus.COMPLETED && isTodoTask(task)).length;
  }

  private getStickyCount(): number {
    return this.store.tasks.filter((task: SyncTaskRow): boolean =>
      task.status !== TaskStatus.COMPLETED &&
      (task.stickyContent.trim().length > 0 || task.stickyColor.length > 0 || isNoteTask(task))).length;
  }

  private getReviewSummary(): string {
    const p = this.store.reviewPrefs;
    if (p.offworkTime.length > 0) {
      return `${p.workdaysOnly ? '工作日' : '每日'} ${p.offworkTime}`;
    }
    if (p.onFirstOpen || p.weekly) {
      return '打开时自动弹';
    }
    return '已关闭';
  }

  private getReviewSubtitle(): string {
    const p = this.store.reviewPrefs;
    if (p.offworkTime.length > 0) {
      return p.workdaysOnly
        ? '已按中国法定节假日开启工作日下班今日回顾提醒'
        : `每天 ${p.offworkTime} 提醒查看今日回顾`;
    }
    return '可设置首次打开昨日/上周回顾与工作日下班提醒';
  }

  private async selectMyAvatarFromGallery(): Promise<void> {
    try {
      const uri = await pickAvatarFromGallery();
      if (uri !== null) {
        this.avatarCropUri = uri;
        this.avatarCropOpen = true;
      }
    } catch (error) {
      this.store.showToast(`选择图片失败：${(error as Error).message || '请稍后重试'}`);
    }
  }

  private async captureMyAvatar(): Promise<void> {
    try {
      const uri = await captureAvatarWithCamera(this.getUIContext().getHostContext());
      if (uri !== null) {
        this.avatarCropUri = uri;
        this.avatarCropOpen = true;
      }
    } catch (error) {
      this.store.showToast(`拍照失败：${(error as Error).message || '请稍后重试'}`);
    }
  }

  private confirmRemoveMyAvatar(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '移除个人头像',
      message: '移除后将恢复显示昵称首字头像。',
      buttons: [
        { text: '取消', color: $r('app.color.text_muted') },
        { text: '移除', color: $r('app.color.semantic_danger_text') }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 1) {
        this.store.removeMyAvatar().then(() => {
          this.store.showToast('已移除头像');
        }).catch((error: Error) => {
          this.store.showToast(error.message || '移除头像失败');
        });
      }
    }).catch(() => {});
  }

  @Builder
  private buildMyAvatarMenu() {
    Menu() {
      MenuItem({ content: '从相册选择' })
        .onClick(() => {
          this.selectMyAvatarFromGallery().catch(() => {});
        })
      MenuItem({ content: '拍照上传' })
        .onClick(() => {
          this.captureMyAvatar().catch(() => {});
        })
      if (this.store.myAvatar !== null) {
        MenuItem({ content: '移除头像' })
          .onClick(() => {
            this.confirmRemoveMyAvatar();
          })
      }
    }
  }

  @Builder
  private buildAvatarCropCover() {
    if (this.avatarCropUri.length > 0) {
      AvatarCropSheet({
        title: '设置个人头像',
        imageUri: this.avatarCropUri,
        onConfirm: async (uri: string, frame: number, crop: AvatarCropState): Promise<void> => {
          await this.store.uploadMyAvatar(uri, frame, crop);
          this.avatarCropOpen = false;
          this.avatarCropUri = '';
          this.store.showToast('头像已更新');
        },
        onCancel: () => {
          this.avatarCropOpen = false;
          this.avatarCropUri = '';
        }
      })
    }
  }

  private getReminderValueColor(): Resource {
    if (!this.store.notificationEnabled) {
      return $r('app.color.semantic_warning_text');
    }
    if (!this.store.agentAvailable || this.store.reminderLastError.length > 0) {
      return $r('app.color.brand_text');
    }
    return $r('app.color.semantic_success_text');
  }

  build() {
    Column() {
      Row() {
        Text('我的')
          .fontSize(26)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))

        Blank()

        Button('扫一扫')
          .type(ButtonType.Capsule)
          .height(34)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.brand_text'))
          .backgroundColor($r('app.color.brand_soft'))
          .border({ width: 1, color: $r('app.color.brand_border') })
          .padding({ left: 14, right: 14 })
          .onClick(() => {
            startQrLoginScan(this.getUIContext(), this.navPathStack, this.store).catch(() => {});
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {
          // 账号与同步状态主卡片
          Column({ space: 12 }) {
            Row({ space: 12 }) {
              if (this.store.canChatAvatars) {
                Row() {
                  ChatAvatar({
                    avatarHash: this.store.myAvatar,
                    label: this.store.nickname.length > 0 ? this.store.nickname : '轻',
                    avatarSize: 52,
                    tone: 'brandSolid',
                    editableBadge: true
                  })
                }
                .bindMenu(this.buildMyAvatarMenu())
              } else {
                ChatAvatar({
                  avatarHash: null,
                  label: this.store.nickname.length > 0 ? this.store.nickname : '轻',
                  avatarSize: 52,
                  tone: 'brandSolid'
                })
              }

              Column({ space: 4 }) {
                Row({ space: 8 }) {
                  Text(this.store.nickname.length > 0 ? this.store.nickname : '云端用户')
                    .fontSize(17)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_title'))
                  Text(this.store.role === 'admin' ? '管理员' : '成员')
                    .fontSize(11)
                    .fontColor($r('app.color.brand_text'))
                    .backgroundColor($r('app.color.brand_soft'))
                    .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                    .borderRadius(999)
                }
                Text(`@${this.store.username} · ${this.store.deviceId.slice(0, 16)}`)
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              if (this.store.canChatAvatars) {
                Text('换头像')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.brand_text'))
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .borderRadius(999)
                  .backgroundColor($r('app.color.brand_soft'))
                  .bindMenu(this.buildMyAvatarMenu())
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Row({ space: 8 }) {
              Circle()
                .width(7)
                .height(7)
                .fill(this.store.syncStatus === SyncStatusCode.CONNECTED
                  ? $r('app.color.semantic_success')
                  : $r('app.color.text_faint'))
              Text(`云端 · ${this.store.lastSyncText}（seq #${this.store.serverSeq}）`)
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Button('立即同步')
                .type(ButtonType.Capsule)
                .height(28)
                .fontSize(12)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.bg_surface'))
                .border({ width: 1, color: $r('app.color.brand_border') })
                .onClick(() => {
                  this.store.syncNow().catch(() => {});
                })
            }
            .width('100%')
            .padding({ left: 12, right: 10, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.bg_muted'))
            .borderRadius(12)
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(16)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .shadow({ radius: 6, color: $r('app.color.shadow_card'), offsetX: 0, offsetY: 2 })

          // 更多功能 4x2 宫格
          Column({ space: 8 }) {
            Text('更多功能')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
              .padding({ left: 4, bottom: 2 })

            Row() {
              MineGridTile({
                title: '四象限',
                subtitle: `${this.getPendingTaskCount()} 项待办`,
                iconChar: '象',
                iconBg: $r('app.color.semantic_danger_soft'),
                iconFg: $r('app.color.semantic_danger_text'),
                onTap: () => {
                  this.navPathStack.pushPathByName('QuadrantPage', null);
                }
              })
              MineGridTile({
                title: '回顾复盘',
                subtitle: '日/周总结',
                iconChar: '回',
                iconBg: $r('app.color.brand_soft'),
                iconFg: $r('app.color.brand_text'),
                onTap: () => {
                  this.store.openManualReview('day');
                }
              })
              MineGridTile({
                title: '便签',
                subtitle: `${this.getStickyCount()} 张便签`,
                iconChar: '签',
                iconBg: $r('app.color.sticky_green_bg'),
                iconFg: $r('app.color.sticky_green_accent'),
                onTap: () => {
                  this.navPathStack.pushPathByName('StickiesPage', null);
                }
              })
              MineGridTile({
                title: '循环提醒',
                subtitle: `${this.store.recurrings.length} 条规则`,
                iconChar: '循',
                iconBg: $r('app.color.semantic_success_soft'),
                iconFg: $r('app.color.semantic_success_text'),
                onTap: () => {
                  this.store.tasksSegmentIndex = 1;
                  this.store.activeTabIndex = 1;
                }
              })
            }
            .width('100%')

            Row() {
              MineGridTile({
                title: '提醒记录',
                subtitle: `${this.store.records.length} 条`,
                iconChar: '记',
                iconBg: $r('app.color.semantic_warning_soft'),
                iconFg: $r('app.color.semantic_warning_text'),
                onTap: () => {
                  this.navPathStack.pushPathByName('RecordsPage', null);
                }
              })
              MineGridTile({
                title: '数据统计',
                subtitle: '效率与专注',
                iconChar: '统',
                iconBg: $r('app.color.semantic_violet_soft'),
                iconFg: $r('app.color.semantic_violet_text'),
                onTap: () => {
                  this.navPathStack.pushPathByName('StatsPage', null);
                }
              })
              MineGridTile({
                title: '已办归档',
                subtitle: '历史完成',
                iconChar: '办',
                iconBg: $r('app.color.semantic_success_soft'),
                iconFg: $r('app.color.semantic_success_text'),
                onTap: () => {
                  this.navPathStack.pushPathByName('CompletedPage', null);
                }
              })
              MineGridTile({
                title: '回收站',
                subtitle: '保留 60 天',
                iconChar: '删',
                iconBg: $r('app.color.bg_muted'),
                iconFg: $r('app.color.text_muted'),
                onTap: () => {
                  this.navPathStack.pushPathByName('TrashPage', null);
                }
              })
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(16)
          .border({ width: 1, color: $r('app.color.border_subtle') })

          // 提醒与偏好设置
          Column() {
            Text('提醒与偏好设置')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
              .padding({ left: 16, right: 16, top: 14, bottom: 4 })

            MineSettingRow({
              label: '外观主题',
              value: this.getThemeLabel(),
              valueColor: $r('app.color.text_muted'),
              onTap: () => {
                this.cycleTheme();
              }
            })

            Column() {
              Row() {
                Column({ space: 2 }) {
                  Text('勿扰时段')
                    .fontSize(15)
                    .fontColor($r('app.color.text_title'))
                  Text(`${this.store.quietStart} - ${this.store.quietEnd}`)
                    .fontSize(12)
                    .fontColor($r('app.color.text_muted'))
                }
                .alignItems(HorizontalAlign.Start)
                Blank()
                Toggle({ type: ToggleType.Switch, isOn: this.store.quietEnabled })
                  .selectedColor($r('app.color.brand_primary'))
                  .onChange((isOn: boolean) => {
                    this.store.setQuietHours(isOn, this.store.quietStart, this.store.quietEnd).catch(() => {});
                  })
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 12, bottom: 12 })

              Divider().color($r('app.color.border_subtle')).margin({ left: 16, right: 16 })
            }

            MineSettingRow({
              label: '回顾提醒',
              subtitle: this.getReviewSubtitle(),
              value: this.getReviewSummary(),
              valueColor: this.store.reviewPrefs.offworkTime.length > 0
                ? $r('app.color.brand_text')
                : $r('app.color.text_muted'),
              onTap: () => {
                this.navPathStack.pushPathByName('ReviewSettingsPage', null);
              }
            })

            MineSettingRow({
              label: '系统通知与代理提醒',
              subtitle: this.getReminderSubtitle(),
              value: this.getReminderSummary(),
              valueColor: this.getReminderValueColor(),
              onTap: () => {
                this.store.requestNotificationAndReconcile().catch(() => {});
              }
            })

            Column() {
              Row() {
                Text('聊天通知与提示音')
                  .fontSize(15)
                  .fontColor($r('app.color.text_title'))
                Blank()
                Toggle({ type: ToggleType.Switch, isOn: this.store.chatNotificationEnabled })
                  .selectedColor($r('app.color.brand_primary'))
                  .onChange((isOn: boolean) => {
                    this.store.setChatNotification(isOn, isOn).catch(() => {});
                  })
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 12, bottom: 12 })

              Divider().color($r('app.color.border_subtle')).margin({ left: 16, right: 16 })
            }

            if (this.store.chatEnabled) {
              Column() {
                Row() {
                  Column({ space: 2 }) {
                    Text('通知中显示消息内容')
                      .fontSize(15)
                      .fontColor($r('app.color.text_title'))
                    Text('关闭时通知只显示会话名和“发来新消息”，不带正文与缩略图')
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.store.chatShowContent })
                    .selectedColor($r('app.color.brand_primary'))
                    .enabled(this.store.chatNotificationEnabled)
                    .onChange((isOn: boolean) => {
                      this.store.setChatShowContent(isOn).catch(() => {});
                    })
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 12, bottom: 12 })

                Divider().color($r('app.color.border_subtle')).margin({ left: 16, right: 16 })
              }
            }

            if (this.store.chatEnabled) {
              Column() {
                Row() {
                  Column({ space: 2 }) {
                    Text('聊天特效')
                      .fontSize(15)
                      .fontColor($r('app.color.text_title'))
                    Text('消息里提到“下雪”等词时会话里飘雪，只在本机生效')
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.store.chatEffectsEnabled })
                    .selectedColor($r('app.color.brand_primary'))
                    .onChange((isOn: boolean) => {
                      this.store.setChatEffectsEnabled(isOn).catch(() => {});
                    })
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 12, bottom: 12 })

                Divider().color($r('app.color.border_subtle')).margin({ left: 16, right: 16 })
              }
            }

            if (this.store.chatEnabled) {
              MineSettingRow({
                label: '聊天文件缓存',
                subtitle: '清理本机已缓存的聊天图片与文件，释放存储空间',
                value: this.getChatCacheSummary(),
                valueColor: $r('app.color.text_muted'),
                onTap: () => {
                  this.confirmClearChatCache();
                }
              })
            }

            MineSettingRow({
              label: '登录设备',
              subtitle: '查看并管理已登录的桌面端、后台与手机设备',
              value: this.store.authSessions.length > 0 ? `${this.store.authSessions.length} 台` : '设备管理',
              valueColor: $r('app.color.text_muted'),
              onTap: () => {
                this.navPathStack.pushPathByName('AuthSessionsPage', null);
              }
            })

            MineSettingRow({
              label: '修改登录密码',
              value: '账号安全',
              valueColor: $r('app.color.text_muted'),
              onTap: () => {
                this.navPathStack.pushPathByName('SettingsPasswordPage', null);
              }
            })

            MineSettingRow({
              label: '关于轻醒',
              value: this.versionLabel,
              valueColor: $r('app.color.text_muted'),
              showDivider: false,
              onTap: () => {
                this.store.showToast(`服务器：${this.store.serverUrl}`);
              }
            })
          }
          .width('100%')
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(16)
          .border({ width: 1, color: $r('app.color.border_subtle') })

          Button('退出当前账号')
            .type(ButtonType.Normal)
            .width('100%')
            .height(48)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.semantic_danger_text'))
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .onClick(() => {
              this.store.logout().catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 88 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
    .bindContentCover(this.avatarCropOpen!!, this.buildAvatarCropCover(), {
      modalTransition: ModalTransition.NONE
    })
  }
}
