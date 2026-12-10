import { common, Want } from '@kit.AbilityKit';
import { KeyboardAvoidMode, promptAction, window } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { RECALL_WINDOW_SECONDS } from '../../common/constants';
import { MessageSegment, parseMessageSegments } from '../../common/normalize';
import { formatChatTimestamp, now, parseUtcIso } from '../../common/time';
import {
  ChatConversationSummary, ChatMessage, ChatReplyPreview, ChatSearchPage, PendingChatMessage
} from '../../models/chatModels';
import { ChatMessageType } from '../../models/kinds';
import { AppStore } from '../../stores/AppStore';

interface HighlightPart {
  text: string;
  hit: boolean;
}

@ComponentV2
export struct ChatThreadView {
  @Consumer('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Require @Param conversationId: string;
  @Local store: AppStore = AppStore.obtain();

  @Local inputText: string = '';
  @Local replyTarget: ChatMessage | null = null;
  @Local actionMessage: ChatMessage | null = null;
  @Local showSearch: boolean = false;
  @Local searchText: string = '';
  @Local searchKeywords: string[] = [];
  @Local searchResults: ChatMessage[] = [];
  @Local searchHasMore: boolean = false;
  @Local searching: boolean = false;
  @Local searchDone: boolean = false;
  private scroller: Scroller = new Scroller();
  // 首次定位到底部之前，忽略列表初始处于顶部时触发的 onReachStart，避免打开即加载更早消息
  private initialScrolled: boolean = false;
  // 记录本次打开会话的令牌，避免跨会话/同会话切换时旧页面卸载误关新会话
  private conversationToken: number = 0;

  // 软键盘高度（px），键盘弹出时输入区不再叠加底部小白条避让
  @Local keyboardHeightPx: number = 0;
  private chatWindow: window.Window | null = null;
  private keyboardListener: (height: number) => void = (height: number) => {
    const wasHidden = this.keyboardHeightPx <= 0;
    this.keyboardHeightPx = height;
    if (wasHidden && height > 0) {
      // 键盘弹出后列表变矮，保持最新消息可见
      setTimeout(() => {
        this.scroller.scrollEdge(Edge.Bottom);
      }, 60);
    }
  };

  aboutToAppear(): void {
    // 键盘弹出时压缩页面高度（而非默认的整体上推），保证顶部标题栏始终可见
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    this.listenKeyboard();
    this.loadAndScrollToBottom();
  }

  private listenKeyboard(): void {
    const hostContext = this.getUIContext().getHostContext();
    if (hostContext === undefined) {
      return;
    }
    window.getLastWindow(hostContext).then((win: window.Window) => {
      this.chatWindow = win;
      win.on('keyboardHeightChange', this.keyboardListener);
    }).catch(() => {});
  }

  private inputBottomPadding(): number {
    return this.keyboardHeightPx > 0 ? 10 : this.store.bottomAvoidVp + 10;
  }

  private loadAndScrollToBottom(): void {
    this.initialScrolled = false;
    const opening = this.store.openConversation(this.conversationId);
    this.conversationToken = this.store.getActiveConversationToken();
    opening.then(() => {
      this.scrollToBottomAfterRender();
    }).catch(() => {
      this.initialScrolled = true;
      this.store.showToast('加载消息失败');
    });
  }

  // 等待列表完成渲染与布局后再滚到底部；第二次兜底处理多行消息高度测量后的偏差
  private scrollToBottomAfterRender(): void {
    setTimeout(() => {
      this.scroller.scrollEdge(Edge.Bottom);
      setTimeout(() => {
        this.scroller.scrollEdge(Edge.Bottom);
        this.initialScrolled = true;
      }, 120);
    }, 30);
  }

  aboutToDisappear(): void {
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.OFFSET);
    if (this.chatWindow !== null) {
      try {
        this.chatWindow.off('keyboardHeightChange', this.keyboardListener);
      } catch (error) {
        // 窗口已销毁时忽略
      }
      this.chatWindow = null;
    }
    this.store.closeActiveConversation(this.conversationId, this.conversationToken);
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

  private splitHighlight(text: string, keywords: string[]): HighlightPart[] {
    const lower = text.toLowerCase();
    const marks: boolean[] = [];
    for (let i = 0; i < text.length; i++) {
      marks.push(false);
    }
    for (const keyword of keywords) {
      const needle = keyword.toLowerCase();
      if (needle.length === 0 || needle.length !== keyword.length) {
        continue;
      }
      let from = 0;
      while (from < lower.length) {
        const at = lower.indexOf(needle, from);
        if (at < 0) {
          break;
        }
        for (let i = at; i < at + needle.length && i < marks.length; i++) {
          marks[i] = true;
        }
        from = at + needle.length;
      }
    }
    const parts: HighlightPart[] = [];
    let start = 0;
    for (let i = 1; i <= text.length; i++) {
      if (i === text.length || marks[i] !== marks[start]) {
        parts.push({ text: text.slice(start, i), hit: marks[start] });
        start = i;
      }
    }
    return parts;
  }

  private async runSearch(loadMore: boolean): Promise<void> {
    const keyword = this.searchText.trim();
    if (keyword.length === 0 || this.searching) {
      return;
    }
    this.searching = true;
    try {
      const before = loadMore && this.searchResults.length > 0 ?
        this.searchResults[this.searchResults.length - 1].id : undefined;
      const page: ChatSearchPage = await this.store.searchChatMessages(this.conversationId, keyword, before);
      if (!loadMore) {
        this.searchKeywords = keyword.split(/\s+/).filter((item: string): boolean => item.length > 0);
      }
      this.searchResults = loadMore ? this.searchResults.concat(page.messages) : page.messages;
      this.searchHasMore = page.hasMore;
      this.searchDone = true;
    } catch (error) {
      this.store.showToast('搜索失败，请稍后重试');
    } finally {
      this.searching = false;
    }
  }

  private locateMessage(messageId: number): void {
    const index = this.store.activeMessages.findIndex((item: ChatMessage): boolean => item.id === messageId);
    if (index >= 0) {
      this.scroller.scrollToIndex(index + 1, true, ScrollAlign.CENTER);
      return;
    }
    if (this.store.canSearchChat) {
      this.jumpToMessage(messageId).catch(() => {});
    } else {
      this.store.showToast('原消息不在当前列表中');
    }
  }

  private async jumpToMessage(messageId: number): Promise<void> {
    try {
      await this.store.loadChatAround(this.conversationId, messageId);
      this.showSearch = false;
      setTimeout(() => {
        const index = this.store.activeMessages.findIndex((item: ChatMessage): boolean => item.id === messageId);
        if (index >= 0) {
          this.scroller.scrollToIndex(index + 1, true, ScrollAlign.CENTER);
        }
      }, 150);
    } catch (error) {
      this.store.showToast('定位消息失败');
    }
  }

  private confirmClear(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '清空聊天记录',
      message: '只清空你自己的记录，对方不受影响，清空后无法恢复。',
      buttons: [
        { text: '取消', color: $r('app.color.text_muted') },
        { text: '清空', color: $r('app.color.semantic_danger_text') }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 1) {
        this.store.clearChatConversation(this.conversationId).then(() => {
          this.store.showToast('已清空聊天记录');
        }).catch(() => {
          this.store.showToast('清空失败');
        });
      }
    }).catch(() => {});
  }

  @Builder
  private buildHeaderMenu() {
    Menu() {
      MenuItem({ content: '刷新' })
        .onClick(() => {
          this.loadAndScrollToBottom();
        })
      if (this.store.canHideChat) {
        MenuItem({ content: '清空聊天记录' })
          .onClick(() => {
            this.confirmClear();
          })
      }
    }
  }

  @Builder
  private buildSearchPanel() {
    Column() {
      Row({ space: 8 }) {
        TextInput({ placeholder: '搜索历史消息，关键字用空格分隔', text: this.searchText })
          .layoutWeight(1)
          .height(38)
          .fontSize(14)
          .maxLength(100)
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_faint'))
          .backgroundColor($r('app.color.bg_input'))
          .borderRadius(999)
          .enterKeyType(EnterKeyType.Search)
          .onChange((val: string) => {
            this.searchText = val;
          })
          .onSubmit(() => {
            this.runSearch(false).catch(() => {});
          })
        Text('取消')
          .fontSize(14)
          .fontColor($r('app.color.brand_primary'))
          .onClick(() => {
            this.showSearch = false;
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })
      .backgroundColor($r('app.color.bg_base'))

      if (this.searching && this.searchResults.length === 0) {
        LoadingProgress().width(28).height(28).margin({ top: 32 })
          .color($r('app.color.brand_primary'))
      } else if (this.searchDone && this.searchResults.length === 0) {
        Text('没有找到匹配的消息')
          .fontSize(13)
          .fontColor($r('app.color.text_muted'))
          .margin({ top: 32 })
      }

      List({ space: 8 }) {
        ForEach(this.searchResults, (msg: ChatMessage) => {
          ListItem() {
            Column({ space: 4 }) {
              Row() {
                Text(msg.senderName)
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .layoutWeight(1)
                Text(formatChatTimestamp(msg.createdAt))
                  .fontSize(11)
                  .fontColor($r('app.color.text_faint'))
              }
              .width('100%')
              Text() {
                ForEach(this.splitHighlight(msg.content, this.searchKeywords), (part: HighlightPart) => {
                  Span(part.text)
                    .fontColor(part.hit ? $r('app.color.brand_text') : $r('app.color.text_primary'))
                    .fontWeight(part.hit ? FontWeight.Bold : FontWeight.Normal)
                    .backgroundColor(part.hit ? $r('app.color.brand_soft') : Color.Transparent)
                }, (part: HighlightPart, i: number) => `${i}:${part.text.length}`)
              }
              .fontSize(14)
              .lineHeight(20)
              .maxLines(4)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .padding(12)
            .alignItems(HorizontalAlign.Start)
            .backgroundColor($r('app.color.bg_surface'))
            .borderRadius(12)
            .onClick(() => {
              this.jumpToMessage(msg.id).catch(() => {});
            })
          }
        }, (msg: ChatMessage) => `${msg.id}`)
        if (this.searchHasMore) {
          ListItem() {
            Text(this.searching ? '加载中…' : '加载更多结果')
              .fontSize(13)
              .fontColor($r('app.color.brand_primary'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding(10)
              .onClick(() => {
                this.runSearch(true).catch(() => {});
              })
          }
        }
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 14, right: 14, top: 8, bottom: this.store.bottomAvoidVp + 8 })
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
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
    if (this.inputText.trim().length === 0) {
      return;
    }
    const content = this.inputText;
    const reply = this.replyTarget;
    const replyPreview: ChatReplyPreview | null = reply !== null ? {
      id: reply.id,
      senderId: reply.senderId,
      senderName: reply.senderName,
      content: reply.content,
      recalled: reply.recalledAt !== null
    } : null;
    this.inputText = '';
    this.replyTarget = null;
    try {
      await this.store.enqueueChatMessage(
        this.conversationId,
        content,
        reply !== null ? reply.id : null,
        replyPreview
      );
    } catch (error) {
      this.inputText = content;
      this.replyTarget = reply;
      this.store.showToast(`发送失败：${(error as Error).message}`);
    }
  }

  @Builder
  private buildPendingMessageItem(pending: PendingChatMessage) {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        if (pending.status === 'sending') {
          LoadingProgress()
            .width(16)
            .height(16)
            .color($r('app.color.text_faint'))
        } else {
          Stack({ alignContent: Alignment.Center }) {
            Circle()
              .width(22)
              .height(22)
              .fill($r('app.color.semantic_danger'))
            Text('!')
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_on_brand'))
          }
          .onClick(() => {
            this.store.retryPendingChatMessage(pending.conversationId, pending.clientMsgId).catch(() => {});
          })
        }

        Column({ space: 6 }) {
          if (pending.replyTo !== null) {
            Row({ space: 6 }) {
              Row()
                .width(2.5)
                .height(14)
                .borderRadius(1.5)
                .flexShrink(0)
                .backgroundColor($r('app.color.text_on_brand'))
              Text(`回复 ${pending.replyTo.senderName}：${pending.replyTo.recalled ? '消息已撤回' : pending.replyTo.content}`)
                .fontSize(12)
                .lineHeight(16)
                .fontColor($r('app.color.text_on_brand'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ minWidth: 0 })
                .flexShrink(1)
            }
            .alignItems(VerticalAlign.Center)
            .padding({ left: 8, right: 8, top: 5, bottom: 5 })
            .backgroundColor($r('app.color.chat_reply_on_brand_bg'))
            .borderRadius(8)
          }

          Text(pending.content)
            .fontSize(15)
            .lineHeight(22)
            .fontColor($r('app.color.text_on_brand'))
        }
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 12, right: 12, top: 10, bottom: 10 })
        .backgroundColor($r('app.color.brand_primary'))
        .opacity(pending.status === 'sending' ? 0.72 : 0.85)
        .borderRadius(16)
        .clip(true)
        .constraintSize({ maxWidth: '78%' })
      }
      .alignItems(VerticalAlign.Center)
      .justifyContent(FlexAlign.End)
      .width('100%')

      if (pending.status === 'sending') {
        Text('发送中…')
          .fontSize(11)
          .fontColor($r('app.color.text_faint'))
      } else {
        Row({ space: 10 }) {
          Text(pending.errorMessage.length > 0 ? pending.errorMessage : '发送失败')
            .fontSize(11)
            .fontColor($r('app.color.semantic_danger_text'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '58%' })
          Text('重试')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_primary'))
            .onClick(() => {
              this.store.retryPendingChatMessage(pending.conversationId, pending.clientMsgId).catch(() => {});
            })
          Text('取消')
            .fontSize(11)
            .fontColor($r('app.color.text_muted'))
            .onClick(() => {
              this.store.removePendingChatMessage(pending.conversationId, pending.clientMsgId);
            })
        }
        .justifyContent(FlexAlign.End)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.End)
  }

  @Builder
  private buildMessageContent(msg: ChatMessage, isMine: boolean) {
    Column({ space: 6 }) {
      if (msg.replyTo !== null) {
        Row({ space: 6 }) {
          Row()
            .width(2.5)
            .height(14)
            .borderRadius(1.5)
            .flexShrink(0)
            .backgroundColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.brand_primary'))
          Text(`回复 ${msg.replyTo.senderName}：${msg.replyTo.recalled ? '消息已撤回' : msg.replyTo.content}`)
            .fontSize(12)
            .lineHeight(16)
            .fontColor(isMine ? $r('app.color.text_on_brand') : $r('app.color.text_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ minWidth: 0 })
            .flexShrink(1)
        }
        .alignItems(VerticalAlign.Center)
        .padding({ left: 8, right: 8, top: 5, bottom: 5 })
        .backgroundColor(isMine ? $r('app.color.chat_reply_on_brand_bg') : $r('app.color.bg_muted'))
        .borderRadius(8)
        .onClick(() => {
          if (msg.replyTo !== null) {
            this.locateMessage(msg.replyTo.id);
          }
        })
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
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor(isMine ? $r('app.color.brand_primary') : $r('app.color.bg_surface'))
    .borderRadius(16)
    .clip(true)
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

          if (this.store.canSearchChat) {
            Text('搜索')
              .fontSize(13)
              .fontColor($r('app.color.brand_primary'))
              .onClick(() => {
                this.showSearch = true;
              })
          }
          Text('⋯')
            .fontSize(20)
            .fontColor($r('app.color.brand_primary'))
            .padding({ left: 4, right: 4 })
            .bindMenu(this.buildHeaderMenu())
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.store.topAvoidVp + 8, bottom: 10 })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { bottom: 1 }, color: $r('app.color.border_subtle') })

        // 断线提醒横幅（对齐 v3.2.5：离线时仍可发送，恢复后自动重发）
        if (!this.store.sseConnected) {
          Row({ space: 8 }) {
            Text('云端连接中断，正在重连；消息仍可发送，失败的会在恢复后自动重发')
              .fontSize(12)
              .fontColor($r('app.color.semantic_warning_text'))
              .layoutWeight(1)
            Text('重连')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.brand_primary'))
              .padding({ left: 6, right: 2, top: 2, bottom: 2 })
              .onClick(() => {
                this.store.reconnectNow();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .backgroundColor($r('app.color.semantic_warning_soft'))
          .border({ width: { bottom: 1 }, color: $r('app.color.semantic_warning_border') })
        }

        // 长按消息快捷操作栏（转为待办 / 引用 / 复制 / 删除 / 撤回）
        if (this.actionMessage !== null) {
          Row({ space: 8 }) {
            Scroll() {
              Row({ space: 8 }) {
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

                if (this.store.canHideChat) {
                  Button('删除')
                    .type(ButtonType.Capsule)
                    .height(32)
                    .fontSize(12)
                    .fontColor($r('app.color.semantic_danger_text'))
                    .backgroundColor($r('app.color.semantic_danger_soft'))
                    .onClick(() => {
                      const id = this.actionMessage!.id;
                      this.actionMessage = null;
                      this.store.hideChatMessages(this.conversationId, [id]).then(() => {
                        this.store.showToast('已删除，仅对你自己生效');
                      }).catch(() => {
                        this.store.showToast('删除失败');
                      });
                    })
                }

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
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .align(Alignment.Start)
            .scrollBar(BarState.Off)
            .layoutWeight(1)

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
        List({ space: 12, scroller: this.scroller }) {
          ListItem() {
            if (this.store.activeHasOlder) {
              Text('加载更早消息')
                .fontSize(12)
                .fontColor($r('app.color.brand_primary'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .onClick(() => {
                  this.store.loadOlderChat(this.conversationId).catch(() => {});
                })
            } else if (this.store.canSearchChat) {
              Text('搜索更早的消息')
                .fontSize(12)
                .fontColor($r('app.color.brand_primary'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .onClick(() => {
                  this.showSearch = true;
                })
            } else {
              Blank().height(1)
            }
          }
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
                  this.buildMessageContent(msg, true);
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
          if (!this.store.activeHasNewer) {
            ForEach(this.store.activePendingMessages, (pending: PendingChatMessage) => {
              ListItem() {
                this.buildPendingMessageItem(pending);
              }
            }, (pending: PendingChatMessage) => `${pending.clientMsgId}:${pending.status}:${pending.errorMessage}`)
          }
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .scrollBar(BarState.Off)
        .onReachStart(() => {
          if (!this.initialScrolled) {
            return;
          }
          this.store.loadOlderChat(this.conversationId).catch(() => {});
        })

        if (this.store.activeHasNewer) {
          Text('回到最新消息 ↓')
            .fontSize(13)
            .fontColor($r('app.color.text_on_brand'))
            .backgroundColor($r('app.color.brand_primary'))
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .borderRadius(999)
            .margin({ top: 6, bottom: 6 })
            .onClick(() => {
              this.store.backToLatestChat(this.conversationId).then(() => {
                this.scroller.scrollEdge(Edge.Bottom);
              }).catch(() => {});
            })
        }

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

            Button('发送')
              .type(ButtonType.Capsule)
              .height(42)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_brand'))
              .backgroundColor($r('app.color.brand_primary'))
              .enabled(this.inputText.trim().length > 0)
              .onClick(() => {
                this.handleSend().catch(() => {});
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 10, bottom: this.inputBottomPadding() })
        .backgroundColor($r('app.color.bg_base'))
        .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.bg_canvas'))
    }
    .hideTitleBar(true)
    .onShown(() => {
      this.store.onActiveConversationShown(this.conversationId, this.conversationToken);
    })
    .onHidden(() => {
      this.store.stopChatPolling();
    })
    .bindContentCover(this.showSearch, this.buildSearchPanel(), { modalTransition: ModalTransition.NONE })
  }
}
