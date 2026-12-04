import { SyncStatusCode, ThemeMode } from '../../models/kinds';
import { AppStore } from '../../stores/AppStore';

@ComponentV2
export struct MineView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();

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
    if (!this.store.agentAvailable) {
      return '通知已开 · 仅前台提醒';
    }
    return `已授权 · ${this.store.scheduledReminders}/${this.store.maxReminderSlots} 调度中`;
  }

  @Builder
  private buildGridTile(title: string, subtitle: string, iconChar: string, iconBg: Resource, iconFg: Resource,
    onTap: () => void) {
    Column({ space: 6 }) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width(42)
          .height(42)
          .borderRadius(12)
          .backgroundColor(iconBg)
        Text(iconChar)
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(iconFg)
      }

      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_title'))

      if (subtitle.length > 0) {
        Text(subtitle)
          .fontSize(11)
          .fontColor($r('app.color.text_faint'))
      }
    }
    .layoutWeight(1)
    .padding({ top: 10, bottom: 10 })
    .alignItems(HorizontalAlign.Center)
    .onClick(() => {
      onTap();
    })
  }

  @Builder
  private buildSettingRow(label: string, value: string, valueColor: Resource, onTap: () => void, showDivider: boolean = true) {
    Column() {
      Row() {
        Text(label)
          .fontSize(15)
          .fontColor($r('app.color.text_title'))
        Blank()
        Text(value)
          .fontSize(13)
          .fontColor(valueColor)
          .margin({ right: 6 })
        Text('›')
          .fontSize(16)
          .fontColor($r('app.color.text_faint'))
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 14 })
      .onClick(() => {
        onTap();
      })

      if (showDivider) {
        Divider()
          .color($r('app.color.border_subtle'))
          .margin({ left: 16, right: 16 })
      }
    }
  }

  build() {
    Column() {
      Row() {
        Text('我的')
          .fontSize(26)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 12 })

      Scroll() {
        Column({ space: 14 }) {
          // 账号与同步状态主卡片
          Column({ space: 12 }) {
            Row({ space: 12 }) {
              Stack({ alignContent: Alignment.Center }) {
                Circle()
                  .width(48)
                  .height(48)
                  .fill($r('app.color.brand_primary'))
                Text(this.store.nickname.length > 0 ? this.store.nickname.slice(0, 1) : '轻')
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_on_brand'))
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
            }
            .width('100%')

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

          // 更多功能 3x2 宫格
          Column({ space: 8 }) {
            Text('更多功能')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
              .padding({ left: 4, bottom: 2 })

            Row() {
              this.buildGridTile('全局搜索', '聚合查找', '搜',
                $r('app.color.brand_soft'), $r('app.color.brand_text'), () => {
                  this.navPathStack.pushPathByName('GlobalSearchPage', null);
                });
              this.buildGridTile('循环提醒', `${this.store.recurrings.length} 条规则`, '循',
                $r('app.color.semantic_success_soft'), $r('app.color.semantic_success_text'), () => {
                  this.store.activeTabIndex = 1;
                });
              this.buildGridTile('提醒记录', `${this.store.records.length} 条`, '记',
                $r('app.color.semantic_warning_soft'), $r('app.color.semantic_warning_text'), () => {
                  this.navPathStack.pushPathByName('RecordsPage', null);
                });
            }
            .width('100%')

            Row() {
              this.buildGridTile('数据统计', '效率概览', '统',
                $r('app.color.semantic_violet_soft'), $r('app.color.semantic_violet_text'), () => {
                  this.navPathStack.pushPathByName('StatsPage', null);
                });
              this.buildGridTile('已办归档', '历史完成', '办',
                $r('app.color.semantic_success_soft'), $r('app.color.semantic_success_text'), () => {
                  this.navPathStack.pushPathByName('CompletedPage', null);
                });
              this.buildGridTile('回收站', '保留 60 天', '删',
                $r('app.color.bg_muted'), $r('app.color.text_muted'), () => {
                  this.navPathStack.pushPathByName('TrashPage', null);
                });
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

            this.buildSettingRow('外观主题', this.getThemeLabel(), $r('app.color.text_muted'), () => {
              this.cycleTheme();
            });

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

            this.buildSettingRow(
              '系统通知与代理提醒',
              this.getReminderSummary(),
              this.store.notificationEnabled ? $r('app.color.semantic_success_text') : $r('app.color.semantic_warning_text'),
              () => {
                this.store.requestNotificationAndReconcile().catch(() => {});
              }
            );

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

            this.buildSettingRow('修改登录密码', '账号安全', $r('app.color.text_muted'), () => {
              this.navPathStack.pushPathByName('SettingsPasswordPage', null);
            });

            this.buildSettingRow('关于轻醒', 'v1.0.0', $r('app.color.text_muted'), () => {
              this.store.showToast(`服务器：${this.store.serverUrl}`);
            }, false);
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
  }
}
