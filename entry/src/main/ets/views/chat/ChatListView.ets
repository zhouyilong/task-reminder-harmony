import { promptAction } from '@kit.ArkUI';
import { AvatarCropState } from '../../common/avatarCrop';
import { formatChatMessageSummary } from '../../common/chatFiles';
import { PUBLIC_LOBBY_ID } from '../../common/constants';
import { formatChatTimestamp } from '../../common/time';
import { AvatarCropSheet, captureAvatarWithCamera, pickAvatarFromGallery } from '../../components/AvatarCropSheet';
import { ChatAvatar } from '../../components/ChatAvatar';
import { ChatConversationSummary } from '../../models/chatModels';
import { ChatConversationKind, ChatMessageType } from '../../models/kinds';
import { AppStore, ChatContactsRouteParam, RouteParamId } from '../../stores/AppStore';

@ComponentV2
export struct ChatListView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();
  @Local keyword: string = '';
  @Local avatarCropUri: string = '';
  @Local avatarCropOpen: boolean = false;
  @Local showChatSettings: boolean = false;

  aboutToAppear(): void {
    this.store.refreshConversations().catch(() => {});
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
      MenuItem({ content: '从相册选择头像' })
        .onClick(() => {
          this.selectMyAvatarFromGallery().catch(() => {});
        })
      MenuItem({ content: '拍照上传头像' })
        .onClick(() => {
          this.captureMyAvatar().catch(() => {});
        })
      if (this.store.myAvatar !== null) {
        MenuItem({ content: '移除个人头像' })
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

  private getLobbyConversation(): ChatConversationSummary | null {
    for (let i = 0; i < this.store.conversations.length; i++) {
      const c = this.store.conversations[i];
      if (c.id === PUBLIC_LOBBY_ID || c.kind === ChatConversationKind.CHANNEL) {
        return c;
      }
    }
    return null;
  }

  private getRegularConversations(): ChatConversationSummary[] {
    const query = this.keyword.trim().toLowerCase();
    const list: ChatConversationSummary[] = [];
    for (let i = 0; i < this.store.conversations.length; i++) {
      const c = this.store.conversations[i];
      if (c.id === PUBLIC_LOBBY_ID || c.kind === ChatConversationKind.CHANNEL) {
        continue;
      }
      if (query.length === 0 || c.name.toLowerCase().includes(query)) {
        list.push(c);
      }
    }
    return list;
  }

  private getPreviewText(conv: ChatConversationSummary): string {
    if (conv.lastMessage === null) {
      return '暂无消息';
    }
    if (conv.lastMessage.recalledAt !== null) {
      return `${conv.lastMessage.senderName} 撤回了一条消息`;
    }
    const summary = formatChatMessageSummary(conv.lastMessage.msgType, conv.lastMessage.content);
    if (conv.lastMessage.msgType === ChatMessageType.SYSTEM) {
      return summary;
    }
    if (conv.kind === ChatConversationKind.TRANSFER) {
      return summary;
    }
    if (conv.lastMessage.senderId === this.store.userId) {
      return `我：${summary}`;
    }
    if (conv.kind === ChatConversationKind.DIRECT) {
      return summary;
    }
    return `${conv.lastMessage.senderName}：${summary}`;
  }

  private openChat(conv: ChatConversationSummary): void {
    const param: RouteParamId = { id: conv.id };
    this.navPathStack.pushPathByName('ChatThreadPage', param);
  }

  private togglePinned(conv: ChatConversationSummary): void {
    const pinned = Boolean(conv.pinnedAt);
    this.store.setConversationPinned(conv.id, !pinned).catch((error: Error) => {
      this.store.showToast(error.message || (pinned ? '取消置顶失败' : '置顶失败'));
    });
  }

  private toggleMuted(conv: ChatConversationSummary): void {
    const muted = conv.muted;
    this.store.setConversationMuted(conv.id, !muted).then(() => {
      this.store.showToast(muted ? '已关闭免打扰' : '已开启免打扰');
    }).catch((error: Error) => {
      this.store.showToast(error.message || '操作失败');
    });
  }

  @Builder
  private buildConversationMenu(conv: ChatConversationSummary) {
    Menu() {
      if (this.store.canPinChatConversation) {
        MenuItem({ content: conv.pinnedAt ? '取消置顶' : '置顶会话' })
          .onClick(() => {
            this.togglePinned(conv);
          })
      }
      if (conv.kind !== ChatConversationKind.TRANSFER) {
        MenuItem({ content: conv.muted ? '关闭免打扰' : '开启免打扰' })
          .onClick(() => {
            this.toggleMuted(conv);
          })
      }
    }
  }

  @Builder
  private buildChatSettingsSheet() {
    Column({ space: 14 }) {
      Row() {
        Text('聊天设置')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
        Blank()
        Text('完成')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.brand_primary'))
          .onClick(() => {
            this.showChatSettings = false;
          })
      }
      .width('100%')

      Column() {
        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text('新消息通知')
              .fontSize(15)
              .fontColor($r('app.color.text_title'))
            Text('收到未静音会话的新消息时发送通知')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          Toggle({ type: ToggleType.Switch, isOn: this.store.chatNotificationEnabled })
            .selectedColor($r('app.color.brand_primary'))
            .onChange((isOn: boolean) => {
              this.store.setChatNotification(isOn, isOn ? this.store.chatSoundEnabled : false).catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })

        Divider().color($r('app.color.border_subtle')).margin({ left: 14, right: 14 })

        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text('新消息提示音')
              .fontSize(15)
              .fontColor(this.store.chatNotificationEnabled ? $r('app.color.text_title') : $r('app.color.text_faint'))
            Text('通知送达时播放系统提示音')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          Toggle({ type: ToggleType.Switch, isOn: this.store.chatNotificationEnabled && this.store.chatSoundEnabled })
            .selectedColor($r('app.color.brand_primary'))
            .enabled(this.store.chatNotificationEnabled)
            .onChange((isOn: boolean) => {
              this.store.setChatNotification(this.store.chatNotificationEnabled, isOn).catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })

        Divider().color($r('app.color.border_subtle')).margin({ left: 14, right: 14 })

        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text('在通知中显示消息内容')
              .fontSize(15)
              .fontColor(this.store.chatNotificationEnabled ? $r('app.color.text_title') : $r('app.color.text_faint'))
            Text('关闭时只显示会话名与“发来新消息”，不带正文与缩略图；未接来电仍会写明')
              .fontSize(12)
              .lineHeight(17)
              .fontColor($r('app.color.text_muted'))
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          Toggle({ type: ToggleType.Switch, isOn: this.store.chatShowContent })
            .selectedColor($r('app.color.brand_primary'))
            .enabled(this.store.chatNotificationEnabled)
            .onChange((isOn: boolean) => {
              this.store.setChatShowContent(isOn).catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })

        Divider().color($r('app.color.border_subtle')).margin({ left: 14, right: 14 })

        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text('聊天特效')
              .fontSize(15)
              .fontColor($r('app.color.text_title'))
            Text('消息里提到“下雪”等词时会话里飘雪，只在本机生效')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          Toggle({ type: ToggleType.Switch, isOn: this.store.chatEffectsEnabled })
            .selectedColor($r('app.color.brand_primary'))
            .onChange((isOn: boolean) => {
              this.store.setChatEffectsEnabled(isOn).catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
      }
      .width('100%')
      .backgroundColor($r('app.color.bg_canvas'))
      .borderRadius(14)
      .border({ width: 1, color: $r('app.color.border_subtle') })

      Text('以上设置仅在本机生效，修改后立即保存')
        .fontSize(12)
        .fontColor($r('app.color.text_faint'))
        .width('100%')
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: this.store.bottomAvoidVp + 20 })
    .backgroundColor($r('app.color.bg_surface'))
  }

  @Builder
  private buildCreateChatMenu() {
    Menu() {
      MenuItem({ content: '发起私聊' })
        .onClick(() => {
          const param: ChatContactsRouteParam = { mode: 'direct' };
          this.navPathStack.pushPathByName('ChatContactsPage', param);
        })
      MenuItem({ content: '新建群聊' })
        .onClick(() => {
          const param: ChatContactsRouteParam = { mode: 'group' };
          this.navPathStack.pushPathByName('ChatContactsPage', param);
        })
    }
  }

  build() {
    Column() {
      // 顶部应用栏
      Row({ space: 8 }) {
        if (this.store.canChatAvatars) {
          Row() {
            ChatAvatar({
              avatarHash: this.store.myAvatar,
              label: this.store.nickname.length > 0 ? this.store.nickname : '我',
              avatarSize: 34,
              tone: 'brandSolid'
            })
          }
          .bindMenu(this.buildMyAvatarMenu())
        }

        Text('聊天')
          .fontSize(26)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))

        Row({ space: 5 }) {
          Circle()
            .width(6)
            .height(6)
            .fill(this.store.sseConnected ? $r('app.color.semantic_success') : $r('app.color.text_faint'))
          Text(this.store.sseConnected ? 'SSE 已连接' : '离线 / 重连中')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.store.sseConnected
              ? $r('app.color.semantic_success_text')
              : $r('app.color.text_muted'))
        }
        .padding({ left: 9, right: 10, top: 4, bottom: 4 })
        .borderRadius(999)
        .backgroundColor(this.store.sseConnected
          ? $r('app.color.semantic_success_soft')
          : $r('app.color.bg_muted'))

        Blank()

        if (this.store.canFavoriteChat) {
          Button('藏')
            .type(ButtonType.Circle)
            .width(34)
            .height(34)
            .fontSize(13)
            .fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.bg_surface'))
            .border({ width: 1, color: $r('app.color.border_subtle') })
            .onClick(() => {
              this.navPathStack.pushPathByName('ChatFavoritesPage', null);
            })
        }

        Button('设')
          .type(ButtonType.Circle)
          .width(34)
          .height(34)
          .fontSize(13)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.bg_surface'))
          .border({ width: 1, color: $r('app.color.border_subtle') })
          .onClick(() => {
            this.showChatSettings = true;
          })

        Button('+')
          .type(ButtonType.Circle)
          .width(34)
          .height(34)
          .fontSize(18)
          .fontColor($r('app.color.brand_primary'))
          .backgroundColor($r('app.color.brand_soft'))
          .bindMenu(this.buildCreateChatMenu())
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })

      // 搜索框
      TextInput({ placeholder: '搜索联系人或会话', text: this.keyword })
        .height(40)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_faint'))
        .backgroundColor($r('app.color.bg_surface'))
        .borderRadius(12)
        .border({ width: 1, color: $r('app.color.border_subtle') })
        .margin({ left: 16, right: 16, bottom: 12 })
        .padding({ left: 14, right: 14 })
        .onChange((val: string) => {
          this.keyword = val;
        })

      Scroll() {
        Column({ space: 12 }) {
          // 置顶公共大厅
          if (this.getLobbyConversation() !== null) {
            Row({ space: 12 }) {
              Stack({ alignContent: Alignment.Center }) {
                Circle()
                  .width(44)
                  .height(44)
                  .fill($r('app.color.brand_primary'))
                Text('厅')
                  .fontSize(18)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_on_brand'))
              }

              Column({ space: 4 }) {
                Row({ space: 6 }) {
                  Text(this.getLobbyConversation()!.name)
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_title'))
                  Text(`全员频道 · ${this.getLobbyConversation()!.memberCount}人`)
                    .fontSize(11)
                    .fontColor($r('app.color.brand_text'))
                    .backgroundColor($r('app.color.brand_soft'))
                    .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                    .borderRadius(999)
                }
                if (this.store.hasChatDraft(this.getLobbyConversation()!.id)) {
                  Text() {
                    Span('[草稿] ')
                      .fontColor($r('app.color.semantic_danger_text'))
                      .fontWeight(FontWeight.Medium)
                    Span(this.store.getChatDraftPreview(this.getLobbyConversation()!.id))
                      .fontColor($r('app.color.text_muted'))
                  }
                  .fontSize(13)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                } else {
                  Text(this.getPreviewText(this.getLobbyConversation()!))
                    .fontSize(13)
                    .fontColor($r('app.color.text_muted'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Column({ space: 6 }) {
                Text(formatChatTimestamp(this.getLobbyConversation()!.lastMessageAt))
                  .fontSize(11)
                  .fontColor($r('app.color.brand_text'))
                if (this.getLobbyConversation()!.unreadCount > 0) {
                  Text(`${this.getLobbyConversation()!.unreadCount}`)
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.text_on_brand'))
                    .backgroundColor($r('app.color.brand_primary'))
                    .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                    .borderRadius(999)
                }
              }
              .alignItems(HorizontalAlign.End)
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.brand_soft'))
            .borderRadius(16)
            .border({ width: 1, color: $r('app.color.brand_border') })
            .onClick(() => {
              this.openChat(this.getLobbyConversation()!);
            })
          }

          // 群聊与私聊列表
          if (this.getRegularConversations().length > 0) {
            Column() {
              ForEach(this.getRegularConversations(), (conv: ChatConversationSummary, index: number) => {
                Column() {
                  Row({ space: 12 }) {
                    Stack({ alignContent: Alignment.BottomEnd }) {
                      ChatAvatar({
                        avatarHash: this.store.getConversationAvatarHash(conv),
                        label: conv.name,
                        avatarSize: 44,
                        tone: conv.kind === ChatConversationKind.GROUP ? 'brand' : 'success',
                        isTransfer: conv.kind === ChatConversationKind.TRANSFER
                      })

                      if (conv.kind === ChatConversationKind.DIRECT && conv.peer !== null) {
                        Circle()
                          .width(10)
                          .height(10)
                          .fill(conv.peer.online
                            ? $r('app.color.semantic_success')
                            : $r('app.color.text_faint'))
                          .stroke($r('app.color.bg_surface'))
                          .strokeWidth(1.5)
                      }
                    }

                    Column({ space: 4 }) {
                      Row({ space: 6 }) {
                        Text(conv.name)
                          .fontSize(15)
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.text_title'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        if (conv.kind === ChatConversationKind.GROUP) {
                          Text(`群聊 · ${conv.memberCount}人`)
                            .fontSize(11)
                            .fontColor($r('app.color.text_muted'))
                            .backgroundColor($r('app.color.bg_muted'))
                            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                            .borderRadius(999)
                        }
                        if (conv.pinnedAt) {
                          Text('置顶')
                            .fontSize(10)
                            .fontColor($r('app.color.brand_text'))
                            .backgroundColor($r('app.color.brand_soft'))
                            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                            .borderRadius(999)
                        }
                        if (conv.muted) {
                          Text('免打扰')
                            .fontSize(10)
                            .fontColor($r('app.color.text_faint'))
                        }
                      }
                      if (this.store.hasChatDraft(conv.id)) {
                        Text() {
                          Span('[草稿] ')
                            .fontColor($r('app.color.semantic_danger_text'))
                            .fontWeight(FontWeight.Medium)
                          Span(this.store.getChatDraftPreview(conv.id))
                            .fontColor($r('app.color.text_muted'))
                        }
                        .fontSize(13)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      } else {
                        Text(this.getPreviewText(conv))
                          .fontSize(13)
                          .fontColor($r('app.color.text_muted'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    Column({ space: 6 }) {
                      Text(formatChatTimestamp(conv.lastMessageAt))
                        .fontSize(11)
                        .fontColor($r('app.color.text_faint'))
                      if (conv.unreadCount > 0) {
                        Text(`${conv.unreadCount}`)
                          .fontSize(11)
                          .fontWeight(FontWeight.Bold)
                          .fontColor($r('app.color.text_on_brand'))
                          .backgroundColor(conv.muted
                            ? $r('app.color.text_faint')
                            : $r('app.color.semantic_danger'))
                          .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                          .borderRadius(999)
                      }
                    }
                    .alignItems(HorizontalAlign.End)
                  }
                  .width('100%')
                  .padding({ left: 14, right: 14, top: 12, bottom: 12 })
                  .backgroundColor(conv.pinnedAt ? $r('app.color.bg_elevated') : Color.Transparent)
                  .onClick(() => {
                    this.openChat(conv);
                  })
                  .bindContextMenu(this.buildConversationMenu(conv), ResponseType.LongPress)

                  if (index < this.getRegularConversations().length - 1) {
                    Divider()
                      .color($r('app.color.border_subtle'))
                      .margin({ left: 70, right: 14 })
                  }
                }
              }, (conv: ChatConversationSummary) =>
                `${conv.id}:${conv.lastMessageAt ?? ''}:${conv.unreadCount}:${conv.pinnedAt ?? ''}:${conv.muted}:` +
                  this.store.getChatDraftPreview(conv.id))
            }
            .width('100%')
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(16)
            .clip(true)
            .border({ width: 1, color: $r('app.color.border_subtle') })
          }

          Text('聊天记录仅存云端，不占用本地离线同步空间')
            .fontSize(12)
            .fontColor($r('app.color.text_faint'))
            .padding({ top: 8, bottom: 24 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 72 })
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
    .bindContentCover(this.avatarCropOpen!!, this.buildAvatarCropCover(), {
      modalTransition: ModalTransition.NONE
    })
    .bindSheet(this.showChatSettings!!, this.buildChatSettingsSheet(), {
      detents: [SheetSize.FIT_CONTENT],
      showClose: false,
      dragBar: true,
      backgroundColor: $r('app.color.bg_surface')
    })
  }
}
