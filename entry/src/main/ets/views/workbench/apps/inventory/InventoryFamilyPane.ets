import {
  inventoryAvatarColor,
  inventoryAvatarText,
  inventoryMemberName,
  unicodeLength,
  validateInventorySpaceName
} from '../../../../common/inventoryLogic';
import {
  InventoryInvite,
  InventoryItem,
  InventoryMember,
  InventoryUserHit
} from '../../../../models/inventoryModels';
import { getToneColorResource } from '../../../../components/InventoryComponents';
import { AppStore } from '../../../../stores/AppStore';
import { InventoryStore } from '../../../../stores/InventoryStore';

@ComponentV2
export struct InventoryFamilyPane {
  @Event onOpenCreateFamily: () => void = () => {};
  @Event onExportCsv: () => void = () => {};

  @Local invStore: InventoryStore = InventoryStore.obtain();
  @Local appStore: AppStore = AppStore.obtain();

  @Local renaming: boolean = false;
  @Local renameText: string = '';
  @Local searchQuery: string = '';
  @Local userHits: InventoryUserHit[] = [];
  @Local searchingUsers: boolean = false;
  @Local pendingInvites: InventoryInvite[] = [];
  @Local showDissolve: boolean = false;
  @Local dissolveInput: string = '';
  @Local showLeave: boolean = false;
  @Local leaveTakeItems: boolean = false;
  @Local busy: boolean = false;

  aboutToAppear(): void {
    this.loadInvites();
  }

  @Monitor('invStore.currentSpaceId', 'invStore.dataVersion')
  onSpaceChanged(): void {
    this.renaming = false;
    this.showDissolve = false;
    this.showLeave = false;
    this.dissolveInput = '';
    this.userHits = [];
    this.searchQuery = '';
    this.loadInvites();
  }

  private loadInvites(): void {
    if (!this.invStore.online || !this.invStore.isFamilySpace() || !this.invStore.isCurrentOwner()) {
      this.pendingInvites = [];
      return;
    }
    this.invStore.listSpaceInvites().then((list: InventoryInvite[]) => {
      this.pendingInvites = list;
    }).catch(() => {});
  }

  private myOwnedItemCount(): number {
    return this.invStore.items.filter((it: InventoryItem): boolean => it.ownerUserId === this.appStore.userId).length;
  }

  private async submitRename(): Promise<void> {
    if (this.busy) {
      return;
    }
    let cleanName = '';
    try {
      cleanName = validateInventorySpaceName(this.renameText);
    } catch (error) {
      this.appStore.showToast((error as Error).message);
      return;
    }
    this.busy = true;
    try {
      await this.invStore.renameSpace(cleanName);
      this.renaming = false;
      this.appStore.showToast('家庭名称已修改');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '修改失败');
    } finally {
      this.busy = false;
    }
  }

  private async runSearchUsers(): Promise<void> {
    const q = this.searchQuery.trim();
    if (unicodeLength(q) < 2) {
      this.appStore.showToast('请至少输入 2 个字搜索用户');
      return;
    }
    this.searchingUsers = true;
    try {
      this.userHits = await this.invStore.searchUsers(q);
      if (this.userHits.length === 0) {
        this.appStore.showToast('未找到匹配的用户');
      }
    } catch (error) {
      this.appStore.showToast((error as Error).message || '搜索用户失败');
    } finally {
      this.searchingUsers = false;
    }
  }

  private async inviteUser(user: InventoryUserHit): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.invStore.sendInvites([user.id]);
      this.appStore.showToast(`已向 ${user.nickname || user.username} 发送邀请`);
      this.userHits = this.userHits.map<InventoryUserHit>((item: InventoryUserHit): InventoryUserHit =>
        item.id === user.id
          ? { id: item.id, username: item.username, nickname: item.nickname, member: item.member, invited: true }
          : item);
      this.loadInvites();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '发送邀请失败');
    } finally {
      this.busy = false;
    }
  }

  private async cancelInvite(invite: InventoryInvite): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.invStore.cancelInvite(invite.id);
      this.appStore.showToast('已撤回邀请');
      this.loadInvites();
    } catch (error) {
      this.appStore.showToast((error as Error).message || '撤回邀请失败');
    } finally {
      this.busy = false;
    }
  }

  private async transferOwner(member: InventoryMember): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.invStore.transferOwner(member.userId);
      this.appStore.showToast(`已将管理员转让给 ${inventoryMemberName(member)}`);
    } catch (error) {
      this.appStore.showToast((error as Error).message || '转让失败');
    } finally {
      this.busy = false;
    }
  }

  private async kickMember(member: InventoryMember): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.invStore.removeMember(member.userId, false);
      this.appStore.showToast(`已移出 ${inventoryMemberName(member)}`);
    } catch (error) {
      this.appStore.showToast((error as Error).message || '移出失败');
    } finally {
      this.busy = false;
    }
  }

  private async leaveFamily(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.invStore.removeMember(this.appStore.userId, this.leaveTakeItems);
      this.showLeave = false;
      this.appStore.showToast(this.leaveTakeItems ? '已退出家庭并带走归属你的物品' : '已退出家庭');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '退出失败');
    } finally {
      this.busy = false;
    }
  }

  private async dissolveFamily(): Promise<void> {
    if (this.busy || this.invStore.space === null) {
      return;
    }
    if (this.dissolveInput.trim() !== this.invStore.space.name) {
      this.appStore.showToast('请输入完整的家庭名称以确认解散');
      return;
    }
    this.busy = true;
    try {
      await this.invStore.dissolveSpace(this.dissolveInput.trim());
      this.showDissolve = false;
      this.dissolveInput = '';
      this.appStore.showToast('家庭空间已解散');
    } catch (error) {
      this.appStore.showToast((error as Error).message || '解散失败');
    } finally {
      this.busy = false;
    }
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        if (!this.invStore.isFamilySpace()) {
          // 个人空间引导卡片
          Column({ space: 10 }) {
            Text('当前是你的个人空间')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
            Text('个人空间里的物品只有你自己能看到。创建一个家庭空间并邀请家人后，大家就能共同记录和查找家里的物品。')
              .fontSize(13)
              .lineHeight(20)
              .fontColor($r('app.color.text_muted'))
            Row({ space: 10 }) {
              Button('创建家庭空间')
                .type(ButtonType.Capsule)
                .height(38)
                .fontSize(13)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.brand_primary'))
                .enabled(!this.invStore.isReadonly())
                .onClick(() => {
                  this.onOpenCreateFamily();
                })
              Button('导出 CSV')
                .type(ButtonType.Capsule)
                .height(38)
                .fontSize(13)
                .fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.bg_muted'))
                .onClick(() => {
                  this.onExportCsv();
                })
            }
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(16)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .alignItems(HorizontalAlign.Start)
        } else {
          // 家庭信息卡
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text(this.invStore.space?.name ?? '家庭空间')
                  .fontSize(18)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_title'))
                Text(`${this.invStore.members.length} 位成员 · ${this.invStore.items.length} 件物品`)
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              if (this.invStore.isCurrentOwner() && !this.invStore.isReadonly()) {
                Text('改名')
                  .fontSize(13)
                  .fontColor($r('app.color.brand_text'))
                  .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                  .backgroundColor($r('app.color.brand_soft'))
                  .borderRadius(999)
                  .onClick(() => {
                    this.renameText = this.invStore.space?.name ?? '';
                    this.renaming = !this.renaming;
                  })
              }
            }
            .width('100%')

            if (this.renaming) {
              Row({ space: 8 }) {
                TextInput({ placeholder: '输入新家庭名称', text: this.renameText })
                  .layoutWeight(1)
                  .height(38)
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onChange((val: string) => {
                    this.renameText = val;
                  })
                Button('保存')
                  .type(ButtonType.Capsule)
                  .height(38)
                  .fontSize(12)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.brand_primary'))
                  .onClick(() => {
                    this.submitRename();
                  })
              }
              .width('100%')
            }

            Row({ space: 10 }) {
              Button('导出全部物品 CSV')
                .type(ButtonType.Capsule)
                .height(34)
                .fontSize(12)
                .fontColor($r('app.color.brand_text'))
                .backgroundColor($r('app.color.brand_soft'))
                .onClick(() => {
                  this.onExportCsv();
                })
            }
          }
          .width('100%')
          .padding(14)
          .backgroundColor($r('app.color.bg_surface'))
          .borderRadius(16)
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .alignItems(HorizontalAlign.Start)

          // 成员列表
          Column({ space: 8 }) {
            Text(`家庭成员（${this.invStore.members.length}）`)
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
              .width('100%')

            ForEach(this.invStore.members, (member: InventoryMember) => {
              Row({ space: 10 }) {
                Stack({ alignContent: Alignment.Center }) {
                  Text(inventoryAvatarText(inventoryMemberName(member)))
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.wb_app_icon_fg'))
                }
                .width(36)
                .height(36)
                .borderRadius(18)
                .backgroundColor(getToneColorResource(inventoryAvatarColor(member.userId)))

                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text(inventoryMemberName(member))
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                    if (member.role === 'owner') {
                      Text('管理员')
                        .fontSize(10)
                        .fontColor($r('app.color.brand_text'))
                        .backgroundColor($r('app.color.brand_soft'))
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .borderRadius(999)
                    }
                    if (member.userId === this.appStore.userId) {
                      Text('我')
                        .fontSize(10)
                        .fontColor($r('app.color.text_muted'))
                        .backgroundColor($r('app.color.bg_muted'))
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .borderRadius(999)
                    }
                  }
                  Text(`@${member.username}`)
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                if (this.invStore.isCurrentOwner() && member.userId !== this.appStore.userId && !this.invStore.isReadonly()) {
                  Text('转让')
                    .fontSize(12)
                    .fontColor($r('app.color.brand_text'))
                    .padding({ left: 6, right: 6, top: 4, bottom: 4 })
                    .onClick(() => {
                      this.transferOwner(member);
                    })
                  Text('移出')
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .padding({ left: 6, right: 2, top: 4, bottom: 4 })
                    .onClick(() => {
                      this.kickMember(member);
                    })
                }
              }
              .width('100%')
              .padding(11)
              .backgroundColor($r('app.color.bg_surface'))
              .borderRadius(12)
              .border({ width: 1, color: $r('app.color.border_subtle') })
            }, (member: InventoryMember) => `${member.userId}-${member.role}`)
          }
          .width('100%')

          // 邀请家人（管理员）
          if (this.invStore.isCurrentOwner() && !this.invStore.isReadonly()) {
            Column({ space: 10 }) {
              Text('邀请家人')
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
                .width('100%')

              Row({ space: 8 }) {
                TextInput({ placeholder: '输入账号或昵称（至少 2 个字）', text: this.searchQuery })
                  .layoutWeight(1)
                  .height(38)
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .backgroundColor($r('app.color.bg_input'))
                  .borderRadius(10)
                  .border({ width: 1, color: $r('app.color.border_subtle') })
                  .onChange((val: string) => {
                    this.searchQuery = val;
                  })
                Button(this.searchingUsers ? '搜索中' : '搜索')
                  .type(ButtonType.Capsule)
                  .height(38)
                  .fontSize(12)
                  .fontColor($r('app.color.text_on_brand'))
                  .backgroundColor($r('app.color.brand_primary'))
                  .enabled(!this.searchingUsers)
                  .onClick(() => {
                    this.runSearchUsers();
                  })
              }
              .width('100%')

              ForEach(this.userHits, (hit: InventoryUserHit) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(hit.nickname || hit.username)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_title'))
                    Text(`@${hit.username}`)
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  if (hit.member) {
                    Text('已是成员')
                      .fontSize(12)
                      .fontColor($r('app.color.text_faint'))
                  } else if (hit.invited) {
                    Text('已邀请')
                      .fontSize(12)
                      .fontColor($r('app.color.semantic_warning_text'))
                  } else {
                    Button('邀请')
                      .type(ButtonType.Capsule)
                      .height(30)
                      .fontSize(12)
                      .fontColor($r('app.color.text_on_brand'))
                      .backgroundColor($r('app.color.brand_primary'))
                      .onClick(() => {
                        this.inviteUser(hit);
                      })
                  }
                }
                .width('100%')
                .padding(10)
                .backgroundColor($r('app.color.bg_canvas'))
                .borderRadius(10)
              }, (hit: InventoryUserHit) => `${hit.id}-${hit.member}-${hit.invited}`)

              if (this.pendingInvites.length > 0) {
                Text(`已发出的待处理邀请（${this.pendingInvites.length}）`)
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .width('100%')
                ForEach(this.pendingInvites, (inv: InventoryInvite) => {
                  Row() {
                    Column({ space: 2 }) {
                      Text(inv.inviteeName || inv.inviteeUsername)
                        .fontSize(13)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_title'))
                      Text(`@${inv.inviteeUsername}`)
                        .fontSize(11)
                        .fontColor($r('app.color.text_faint'))
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    Text('撤回')
                      .fontSize(12)
                      .fontColor($r('app.color.semantic_danger_text'))
                      .padding({ left: 8, right: 4, top: 4, bottom: 4 })
                      .onClick(() => {
                        this.cancelInvite(inv);
                      })
                  }
                  .width('100%')
                  .padding(10)
                  .backgroundColor($r('app.color.bg_canvas'))
                  .borderRadius(10)
                }, (inv: InventoryInvite) => inv.id)
              }
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .alignItems(HorizontalAlign.Start)
          }

          // 退出或解散家庭
          if (!this.invStore.isReadonly()) {
            if (this.invStore.isCurrentOwner()) {
              Column({ space: 10 }) {
                Button('解散家庭空间')
                  .type(ButtonType.Capsule)
                  .width('100%')
                  .height(40)
                  .fontSize(13)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .backgroundColor($r('app.color.semantic_danger_soft'))
                  .border({ width: 1, color: $r('app.color.semantic_danger_border') })
                  .onClick(() => {
                    this.showDissolve = !this.showDissolve;
                  })

                if (this.showDissolve) {
                  Column({ space: 8 }) {
                    Text(`解散前建议先导出 CSV。请输入「${this.invStore.space?.name ?? ''}」确认解散：`)
                      .fontSize(12)
                      .fontColor($r('app.color.semantic_danger_text'))
                      .width('100%')
                    TextInput({ placeholder: '输入家庭名称', text: this.dissolveInput })
                      .width('100%')
                      .height(38)
                      .fontSize(13)
                      .fontColor($r('app.color.text_primary'))
                      .backgroundColor($r('app.color.bg_input'))
                      .borderRadius(10)
                      .onChange((val: string) => {
                        this.dissolveInput = val;
                      })
                    Button('确认解散')
                      .type(ButtonType.Capsule)
                      .width('100%')
                      .height(38)
                      .fontSize(13)
                      .fontColor($r('app.color.text_on_brand'))
                      .backgroundColor($r('app.color.semantic_danger'))
                      .enabled(!this.busy && this.dissolveInput.trim() === (this.invStore.space?.name ?? ''))
                      .onClick(() => {
                        this.dissolveFamily();
                      })
                  }
                  .width('100%')
                  .padding(12)
                  .backgroundColor($r('app.color.semantic_danger_soft'))
                  .borderRadius(12)
                }
              }
              .width('100%')
            } else {
              Column({ space: 10 }) {
                Button('退出此家庭')
                  .type(ButtonType.Capsule)
                  .width('100%')
                  .height(40)
                  .fontSize(13)
                  .fontColor($r('app.color.semantic_danger_text'))
                  .backgroundColor($r('app.color.semantic_danger_soft'))
                  .border({ width: 1, color: $r('app.color.semantic_danger_border') })
                  .onClick(() => {
                    this.showLeave = !this.showLeave;
                  })

                if (this.showLeave) {
                  Column({ space: 10 }) {
                    if (this.myOwnedItemCount() > 0) {
                      Row({ space: 8 }) {
                        Checkbox()
                          .select(this.leaveTakeItems)
                          .selectedColor($r('app.color.brand_primary'))
                          .width(18)
                          .height(18)
                          .onChange((val: boolean) => {
                            this.leaveTakeItems = val;
                          })
                        Text(`带走归属于我的 ${this.myOwnedItemCount()} 件物品到个人空间`)
                          .fontSize(13)
                          .fontColor($r('app.color.text_primary'))
                          .layoutWeight(1)
                      }
                      .width('100%')
                    }
                    Button('确认退出家庭')
                      .type(ButtonType.Capsule)
                      .width('100%')
                      .height(38)
                      .fontSize(13)
                      .fontColor($r('app.color.text_on_brand'))
                      .backgroundColor($r('app.color.semantic_danger'))
                      .enabled(!this.busy)
                      .onClick(() => {
                        this.leaveFamily();
                      })
                  }
                  .width('100%')
                  .padding(12)
                  .backgroundColor($r('app.color.bg_surface'))
                  .borderRadius(12)
                  .border({ width: 1, color: $r('app.color.semantic_danger_border') })
                }
              }
              .width('100%')
            }
          }
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 88 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.TopStart)
    .scrollBar(BarState.Off)
  }
}
