import { common, Want } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { RECALL_WINDOW_SECONDS } from '../../common/constants';
import { MessageSegment, parseMessageSegments } from '../../common/normalize';
import { formatChatTimestamp, now, parseUtcIso } from '../../common/time';
import { ChatConversationSummary, ChatMessage } from '../../models/chatModels';
import { ChatMessageType } from '../../models/kinds';
import { AppStore } from '../../stores/AppStore';

@ComponentV2
export struct ChatThreadView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Require @Param conversationId: string;
  @Local store: AppStore = AppStore.obtain();

  @Local inputText: string = '';
  @Local replyTarget: ChatMessage | null = null;
  @Local actionMessage: ChatMessage | null = null;
  @Local sending: boolean = false;

  aboutToAppear(): void {
    this.store.openConversation(this.conversationId).catch(() => {
      this.store.showToast('加载消息失败');
    });
  }

  aboutToDisappear(): void {
    this.store.closeActiveConversation();
  }

  private getConversation(): ChatConversationSummary | null {
    return this.store.getConversationById(this.conversationId);
  }

  private canRecall(msg: ChatMessage): boolean {
    if (msg.senderId !== this.store.userId || msg.recalledAt !== null) {
      return false;
    }
    const created = parseUtcIso(msg.createdAt);
    if (created === null) {
      return false;
    }
    return (now().getTime() - created.getTime()) / 1000 <= RECALL_WINDOW_SECONDS;
  }

  private openSafeExternalLink(url: string): void {
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return;
    }
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    const abilityContext = hostContext as common.UIAbilityContext;
    const want: Want = {
      action: 'ohos.want.action.viewData',
      uri: url
    };
    abilityContext.startAbility(want).catch(() => {
      this.store.showToast('无法拉起系统浏览器');
    });
  }

  private copyMessage(content: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, content);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.store.showToast('已复制消息');
      }).catch(() => {});
    } catch (error) {
      this.store.showToast('复制失败');
    }
  }

  private async handleSend(): Promise<void> {
    if (this.inputText.trim().length === 0 || this.sending) {
      return;
    }
    this.sending = true;
    try {
      await this.store.sendChatMessage(
        this.conversationId,
        this.inputText,
        this.replyTarget !== null ? this.replyTarget.id : null
      );
      this.inputText = '';
      this.replyTarget = null;
    } catch (error) {
      this.store.showToast(`发送失败：${(error as Error).message}`);
    } finally {
      this.sending = false;
    }
  }

  @Builder
  private buildMessageContent(msg: ChatMessage, isMine: boolean) {
    Column({ space: 6 }) {
      if (msg.replyTo !== null) {
        Row({ space: 6 }) {
          Row()
            .width(2)
            .height(16)
            .backgroundColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.brand_primary'))
          Text(`回复 ${msg.replyTo.senderName}：${msg.replyTo.recalled ? '消息已撤回' : msg.replyTo.content}`)
            .fontSize(12)
            .fontColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
        .backgroundColor(isMine ? $r('app.color.brand_border') : $r('app.color.bg_muted'))
        .borderRadius(8)
      }

      if (msg.recalledAt !== null) {
        Text('消息已撤回')
          .fontSize(13)
          .fontStyle(FontStyle.Italic)
          .fontColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.text_faint'))
      } else {
        Text() {
          ForEach(parseMessageSegments(msg.content), (seg: MessageSegment) => {
            if (seg.isLink) {
              Span(seg.text)
                .fontColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.brand_text'))
                .decoration({ type: TextDecorationType.Underline })
                .onClick(() => {
                  this.openSafeExternalLink(seg.url);
                })
            } else {
              Span(seg.text)
                .fontColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.text_primary'))
            }
          }, (seg: MessageSegment, i: number) => `${i}:${seg.isLink ? seg.url : seg.text.length}`)
        }
        .fontSize(15)
        .lineHeight(22)
      }
    }
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor(isMine ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
    .borderRadius(16)
    .border({
      width: isMine ? 0 : 1,
      color: $r('app.color.border_subtle')
    })
    .constraintSize({ maxWidth: '78%' })
    .gesture(
      LongPressGesture()
        .onAction(() => {
          if (msg.recalledAt === null && msg.msgType === ChatMessageType.TEXT) {
            this.actionMessage = msg;
          }
        })
    )
  }

  build() {
    NavDestination() {
      Column() {
        // 顶部导航栏
        Row({ space: 10 }) {
          Text('‹ 返回')
            .fontSize(15)
            .fontColor($r('app.color.brand_primary'))
            .onClick(() => {
              this.navPathStack.pop();
            })

          Column({ space: 2 }) {
            Text(this.getConversation()?.name ?? '团队聊天')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_title'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.getConversation() !== null) {
              Text(`${this.getConversation()!.memberCount} 位成员`)
                .fontSize(11)
                .fontColor($r('app.color.text_muted'))
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Center)

          Text('刷新')
            .fontSize(13)
            .fontColor($r('app.color.brand_primary'))
            .onClick(() => {
              this.store.openConversation(this.conversationId).catch(() => {});
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        // 长按消息快捷操作栏（转为待办 / 引用 / 复制 / 撤回）
        if (this.actionMessage !== null) {
          Row({ space: 10 }) {
            Button('转为待办')
              .type(ButtonType.Capsule)
              .height(32)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .onClick(() => {
                const text = this.actionMessage!.content;
                this.actionMessage = null;
                this.store.openQuickAdd(text);
              })

            Button('引用')
              .type(ButtonType.Capsule)
              .height(32)
              .fontSize(12)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .onClick(() => {
                this.replyTarget = this.actionMessage;
                this.actionMessage = null;
              })

            Button('复制')
              .type(ButtonType.Capsule)
              .height(32)
              .fontSize(12)
              .fontColor($r('app.color.text_primary'))
              .backgroundColor($r('app.color.bg_muted'))
              .onClick(() => {
                this.copyMessage(this.actionMessage!.content);
                this.actionMessage = null;
              })

            if (this.canRecall(this.actionMessage)) {
              Button('撤回')
                .type(ButtonType.Capsule)
                .height(32)
                .fontSize(12)
                .fontColor($r('app.color.semantic_danger_text'))
                .backgroundColor($r('app.color.semantic_danger_soft'))
                .onClick(() => {
                  const id = this.actionMessage!.id;
                  this.actionMessage = null;
                  this.store.recallChatMessage(this.conversationId, id).catch(() => {
                    this.store.showToast('撤回失败或已超过 120 秒');
                  });
                })
            }

            Blank()

            Text('×')
              .fontSize(18)
              .fontColor($r('app.color.text_muted'))
              .padding({ left: 6, right: 4 })
              .onClick(() => {
                this.actionMessage = null;
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .backgroundColor($r('app.color.bg_elevated'))
          .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })
        }

        // 消息列表
        List({ space: 12 }) {
          ForEach(this.store.activeMessages, (msg: ChatMessage) => {
            ListItem() {
              if (msg.msgType === ChatMessageType.SYSTEM) {
                Row() {
                  Text(msg.content)
                    .fontSize(11)
                    .fontColor($r('app.color.text_muted'))
                    .backgroundColor($r('app.color.bg_muted'))
                    .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                    .borderRadius(999)
                }
                .width('100%')
                .justifyContent(FlexAlign.Center)
              } else if (msg.senderId === this.store.userId) {
                Column({ space: 4 }) {
                  Row() {
                    Blank()
                    this.buildMessageContent(msg, true);
                  }
                  .width('100%')
                  Text(formatChatTimestamp(msg.createdAt))
                    .fontSize(11)
                    .fontColor($r('app.color.text_faint'))
                }
                .width('100%')
                .alignItems(HorizontalAlign.End)
              } else {
                Row({ space: 8 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    Circle()
                      .width(34)
                      .height(34)
                      .fill($r('app.color.brand_soft'))
                    Text(msg.senderName.slice(0, 1))
                      .fontSize(13)
                      .fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.brand_text'))
                  }
                  .margin({ top: 2 })

                  Column({ space: 4 }) {
                    Text(msg.senderName)
                      .fontSize(12)
                      .fontColor($r('app.color.text_muted'))
                    this.buildMessageContent(msg, false);
                    Text(formatChatTimestamp(msg.createdAt))
                      .fontSize(11)
                      .fontColor($r('app.color.text_faint'))
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              }
            }
          }, (msg: ChatMessage) => `${msg.id}:${msg.recalledAt ?? ''}`)
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .scrollBar(BarState.Off)

        // 底部输入区
        Column({ space: 8 }) {
          if (this.replyTarget !== null) {
            Row({ space: 8 }) {
              Row()
                .width(3)
                .height(18)
                .backgroundColor($r('app.color.brand_primary'))
              Text(`正在回复 ${this.replyTarget.senderName}：${this.replyTarget.content}`)
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text('×')
                .fontSize(16)
                .fontColor($r('app.color.text_muted'))
                .padding({ left: 6, right: 4 })
                .onClick(() => {
                  this.replyTarget = null;
                })
            }
            .width('100%')
            .padding({ left: 4, right: 4 })
          }

          Row({ space: 10 }) {
            TextInput({ placeholder: '输入消息…（长按消息可转为待办）', text: this.inputText })
              .layoutWeight(1)
              .height(42)
              .fontSize(14)
              .fontColor($r('app.color.text_primary'))
              .placeholderColor($r('app.color.text_faint'))
              .backgroundColor($r('app.color.bg_input'))
              .borderRadius(999)
              .border({ width: 1, color: $r('app.color.border_subtle') })
              .padding({ left: 16, right: 16 })
              .onChange((val: string) => {
                this.inputText = val;
              })

            Button(this.sending ? '…' : '发送')
              .type(ButtonType.Capsule)
              .height(42)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .enabled(this.inputText.trim().length > 0 && !this.sending)
              .onClick(() => {
                this.handleSend().catch(() => {});
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 10, bottom: this.store.bottomAvoidVp + 10 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
    }
    .hideTitleBar(true)
  }
}
