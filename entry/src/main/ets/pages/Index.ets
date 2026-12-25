import {
  SYNC_FEATURE_RECURRING_REPEAT_OPTIONS, SYNC_FEATURE_TASK_REMINDER_OFFSETS
} from '../common/constants';
import { common } from '@kit.AbilityKit';
import { CallOverlay } from '../components/CallOverlay';
import { DownloadProgressBar } from '../components/DownloadProgressBar';
import { AttentionStore } from '../stores/AttentionStore';
import { CallStore } from '../stores/CallStore';
import { QuickAddPayload, QuickAddSheet } from '../components/QuickAddSheet';
import { ReviewModal } from '../components/ReviewModal';
import { NotificationTarget } from '../common/notificationTarget';
import { isNoteTask } from '../models/syncModels';
import { AppStore, ChatContactsRouteParam, ChatThreadRouteParam, RouteParamId } from '../stores/AppStore';
import { ForcePasswordView } from '../views/auth/ForcePasswordView';
import { LoginView } from '../views/auth/LoginView';
import { QrLoginConfirmRouteParam, QrLoginConfirmView } from '../views/auth/QrLoginConfirmView';
import { ChatFavoritesView } from '../views/chat/ChatFavoritesView';
import { ChatListView } from '../views/chat/ChatListView';
import { ChatThreadView } from '../views/chat/ChatThreadView';
import { AuthSessionsView } from '../views/mine/AuthSessionsView';
import { MineView } from '../views/mine/MineView';
import { ReviewSettingsView } from '../views/mine/ReviewSettingsView';
import {
  ChatContactsView, CompletedView, GlobalSearchView, RecordsView, SettingsPasswordView, StatsView, TrashView
} from '../views/more/MoreSubViews';
import { QuadrantView } from '../views/quadrant/QuadrantView';
import { StickiesView } from '../views/stickies/StickiesView';
import { StickyDetailView, StickyRouteParam } from '../views/stickies/StickyDetailView';
import { RecurringDetailView } from '../views/tasks/RecurringDetailView';
import { TaskDetailView } from '../views/tasks/TaskDetailView';
import { TasksView } from '../views/tasks/TasksView';
import { TodayView } from '../views/today/TodayView';
import { WorkbenchView } from '../views/workbench/WorkbenchView';

interface TabDescriptor {
  key: string;
  label: string;
  icon: Resource;
  activeIcon: Resource;
  logicalIndex: number;
}

@Entry
@ComponentV2
struct Index {
  @Provider('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();
  @Local call: CallStore = CallStore.obtain();
  @Local attentionStore: AttentionStore = AttentionStore.obtain();

  @Monitor('store.pendingTarget', 'store.initialized', 'store.loggedIn', 'store.mustChangePassword')
  onPendingTargetChange(): void {
    this.openPendingTarget();
  }

  aboutToAppear(): void {
    this.openPendingTarget();
  }

  // 通话界面盖在所有页面上：返回手势不去动下面的页面，通话中退到后台继续通话。
  private onCallBack(): void {
    if (this.call.busy) {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
      context?.moveAbilityToBackground().catch(() => {});
    } else {
      this.call.dismiss();
    }
  }

  @Builder
  private buildCallCover() {
    CallOverlay()
  }

  // 通知点击跳转：登录并初始化完成后才消费，避免冷启动时丢失目标
  private openPendingTarget(): void {
    if (!this.store.initialized || !this.store.loggedIn || this.store.mustChangePassword ||
      this.store.pendingTarget === null) {
      return;
    }
    const target: NotificationTarget | null = this.store.consumePendingTarget();
    if (target === null) {
      return;
    }
    const param: RouteParamId = { id: target.id };
    this.navPathStack.clear();
    if (target.kind === 'task') {
      const targetTask = this.store.getTaskById(target.id);
      if (targetTask !== null) {
        this.navPathStack.pushPathByName(isNoteTask(targetTask) ? 'StickyDetailPage' : 'TaskDetailPage', param);
      } else {
        this.store.activeTabIndex = 0;
        this.store.showToast('该待办已不存在');
      }
    } else if (target.kind === 'recurring') {
      if (this.store.getRecurringById(target.id) !== null) {
        this.navPathStack.pushPathByName('RecurringDetailPage', param);
      } else {
        this.store.activeTabIndex = 1;
        this.store.showToast('该循环提醒已不存在');
      }
    } else if (target.kind === 'chat') {
      if (this.store.chatEnabled) {
        this.store.activeTabIndex = 3;
        this.navPathStack.pushPathByName('ChatThreadPage', param);
      } else {
        this.store.showToast('聊天功能当前不可用');
      }
    } else if (target.kind === 'family') {
      const parts = target.id.split('|');
      if (parts.length >= 2) {
        this.store.openWorkbenchTarget({
          app: 'family',
          spaceId: parts[0],
          page: 'calendar',
          entryId: parts[1],
          occurrence: parts[2]
        });
      } else {
        this.store.openWorkbenchTarget({ app: 'family', page: 'calendar' });
      }
    }
  }

  private getTabs(): TabDescriptor[] {
    const items: TabDescriptor[] = [
      {
        key: 'today',
        label: '今日',
        icon: $r('app.media.ic_tab_today'),
        activeIcon: $r('app.media.ic_tab_today_active'),
        logicalIndex: 0
      },
      {
        key: 'tasks',
        label: '待办',
        icon: $r('app.media.ic_tab_tasks'),
        activeIcon: $r('app.media.ic_tab_tasks_active'),
        logicalIndex: 1
      },
      {
        key: 'workbench',
        label: '工作台',
        icon: $r('app.media.ic_tab_workbench'),
        activeIcon: $r('app.media.ic_tab_workbench_active'),
        logicalIndex: 2
      }
    ];
    if (this.store.chatEnabled) {
      items.push({
        key: 'chat',
        label: '聊天',
        icon: $r('app.media.ic_tab_chat'),
        activeIcon: $r('app.media.ic_tab_chat_active'),
        logicalIndex: 3
      });
    }
    items.push({
      key: 'mine',
      label: '我的',
      icon: $r('app.media.ic_tab_mine'),
      activeIcon: $r('app.media.ic_tab_mine_active'),
      logicalIndex: 4
    });
    return items;
  }

  private showFab(): boolean {
    return this.store.activeTabIndex === 0 ||
      this.store.activeTabIndex === 1;
  }

  @Builder
  private buildQuickAddSheet() {
    QuickAddSheet({
      initialText: this.store.quickAddInitialText,
      supportsReminderOffsets: this.store.supportsSyncFeature(SYNC_FEATURE_TASK_REMINDER_OFFSETS),
      supportsRepeatOptions: this.store.supportsSyncFeature(SYNC_FEATURE_RECURRING_REPEAT_OPTIONS),
      onSubmit: (payload: QuickAddPayload) => {
        this.store.addQuickTask(payload).then(() => {
          this.store.closeQuickAdd();
        }).catch((error: Error) => {
          this.store.showToast(error.message.length > 0 ? error.message : '创建失败');
        });
      }
    })
  }

  @Builder
  private pageMap(name: string, param: Object | null) {
    if (name === 'TaskDetailPage') {
      TaskDetailView({ taskId: (param as RouteParamId).id });
    } else if (name === 'RecurringDetailPage') {
      RecurringDetailView({ recurringId: (param as RouteParamId).id });
    } else if (name === 'StickiesPage') {
      StickiesView();
    } else if (name === 'StickyDetailPage') {
      StickyDetailView({
        taskId: (param as StickyRouteParam).id,
        initialIsNote: (param as StickyRouteParam).isNote === true
      });
    } else if (name === 'ChatThreadPage') {
      ChatThreadView({
        conversationId: (param as ChatThreadRouteParam).id,
        focusMessageId: (param as ChatThreadRouteParam).messageId ?? 0
      });
    } else if (name === 'ChatFavoritesPage') {
      ChatFavoritesView();
    } else if (name === 'ChatContactsPage') {
      ChatContactsView({ mode: (param as ChatContactsRouteParam).mode });
    } else if (name === 'GlobalSearchPage') {
      GlobalSearchView();
    } else if (name === 'CompletedPage') {
      CompletedView();
    } else if (name === 'RecordsPage') {
      RecordsView();
    } else if (name === 'StatsPage') {
      StatsView();
    } else if (name === 'TrashPage') {
      TrashView();
    } else if (name === 'SettingsPasswordPage') {
      SettingsPasswordView();
    } else if (name === 'QuadrantPage') {
      QuadrantView();
    } else if (name === 'ReviewSettingsPage') {
      ReviewSettingsView();
    } else if (name === 'QrLoginConfirmPage') {
      QrLoginConfirmView({
        code: (param as QrLoginConfirmRouteParam).code,
        info: (param as QrLoginConfirmRouteParam).info
      });
    } else if (name === 'AuthSessionsPage') {
      AuthSessionsView();
    }
  }

  @Builder
  private buildBottomTabBar() {
    Row() {
      ForEach(this.getTabs(), (tab: TabDescriptor) => {
        Column({ space: 4 }) {
          Stack({ alignContent: Alignment.TopEnd }) {
            Image(this.store.activeTabIndex === tab.logicalIndex ? tab.activeIcon : tab.icon)
              .width(23)
              .height(23)
              .objectFit(ImageFit.Contain)
              .fillColor(this.store.activeTabIndex === tab.logicalIndex
                ? $r('app.color.brand_primary')
                : $r('app.color.text_muted'))

            if (tab.key === 'chat' && this.store.chatUnreadTotal > 0) {
              Text(this.store.chatUnreadTotal > 99 ? '99+' : `${this.store.chatUnreadTotal}`)
                .fontSize(9)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.semantic_danger'))
                .padding({ left: 4, right: 4, top: 1, bottom: 1 })
                .borderRadius(999)
                .border({ width: 1.5, color: $r('app.color.bg_base') })
                .offset({ x: 8, y: -4 })
            } else if (tab.key === 'workbench' && this.attentionStore.totalBadgeCount > 0) {
              Text(this.attentionStore.totalBadgeCount > 99 ? '99+' : `${this.attentionStore.totalBadgeCount}`)
                .fontSize(9)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.semantic_danger'))
                .padding({ left: 4, right: 4, top: 1, bottom: 1 })
                .borderRadius(999)
                .border({ width: 1.5, color: $r('app.color.bg_base') })
                .offset({ x: 8, y: -4 })
            }
          }
          .height(24)

          Text(tab.label)
            .fontSize(11)
            .fontWeight(this.store.activeTabIndex === tab.logicalIndex
              ? FontWeight.Medium
              : FontWeight.Regular)
            .fontColor(this.store.activeTabIndex === tab.logicalIndex
              ? $r('app.color.brand_primary')
              : $r('app.color.text_muted'))
        }
        .layoutWeight(1)
        .padding({ top: 7, bottom: 5 })
        .alignItems(HorizontalAlign.Center)
        .onClick(() => {
          this.store.activeTabIndex = tab.logicalIndex;
          if (tab.key === 'workbench') {
            this.store.loadWorkbench().catch(() => {});
          }
        })
      }, (tab: TabDescriptor) => tab.key)
    }
    .width('100%')
    .padding({ bottom: this.store.bottomAvoidVp })
    .backgroundColor($r('app.color.bg_base'))
    .border({ width: { top: 0.5 }, color: $r('app.color.border_subtle') })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (!this.store.initialized) {
        Column({ space: 12 }) {
          LoadingProgress()
            .width(36)
            .height(36)
            .color($r('app.color.brand_primary'))
          Text('正在启动轻醒…')
            .fontSize(14)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.bg_canvas'))
        .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      } else if (!this.store.loggedIn) {
        LoginView()
      } else if (this.store.mustChangePassword) {
        ForcePasswordView()
      } else {
        Navigation(this.navPathStack) {
          Stack({ alignContent: Alignment.BottomEnd }) {
            Column() {
              Stack() {
                if (this.store.activeTabIndex === 0) {
                  TodayView()
                } else if (this.store.activeTabIndex === 1) {
                  TasksView()
                } else if (this.store.activeTabIndex === 3 && this.store.chatEnabled) {
                  ChatListView()
                } else if (this.store.activeTabIndex !== 2) {
                  MineView()
                }

                // 工作台保持挂载，切去其他底部 Tab 再回来时已打开子应用的运行状态保留
                Column() {
                  WorkbenchView()
                }
                .width('100%')
                .height('100%')
                .visibility(this.store.activeTabIndex === 2 ? Visibility.Visible : Visibility.None)
              }
              .layoutWeight(1)
              .width('100%')

              this.buildBottomTabBar()
            }
            .width('100%')
            .height('100%')

            // 悬浮快速添加按钮（FAB）
            if (this.showFab()) {
              Button('+')
                .type(ButtonType.Circle)
                .width(54)
                .height(54)
                .fontSize(28)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.brand_primary'))
                .shadow({
                  radius: 16,
                  color: $r('app.color.shadow_float'),
                  offsetX: 0,
                  offsetY: 6
                })
                .margin({ right: 18, bottom: this.store.bottomAvoidVp + 68 })
                .onClick(() => {
                  if (this.store.activeTabIndex === 1 && this.store.tasksSegmentIndex === 1) {
                    const param: RouteParamId = { id: '' };
                    this.navPathStack.pushPathByName('RecurringDetailPage', param);
                  } else {
                    this.store.openQuickAdd('');
                  }
                })
            }
          }
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.bg_canvas'))
          .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        }
        .hideTitleBar(true)
        .mode(NavigationMode.Stack)
        .navDestination(this.pageMap)
        .bindSheet(this.store.showQuickAdd, this.buildQuickAddSheet(), {
          detents: [SheetSize.MEDIUM, SheetSize.LARGE],
          dragBar: true,
          backgroundColor: $r('app.color.bg_surface'),
          onWillDismiss: (dismissAction: DismissSheetAction) => {
            this.store.closeQuickAdd();
            dismissAction.dismiss();
          },
          onDisappear: () => {
            this.store.closeQuickAdd();
          }
        })
      }

      // 全局回顾弹窗
      if (this.store.loggedIn && !this.store.mustChangePassword && this.store.activeReviewRequest !== null) {
        ReviewModal({
          onClose: () => {
            this.store.dismissActiveReview(true).catch(() => {});
          },
          onGoToday: () => {
            this.store.dismissActiveReview(true).catch(() => {});
            this.navPathStack.clear();
            this.store.activeTabIndex = 0;
          },
          onGoQuadrant: () => {
            this.store.dismissActiveReview(true).catch(() => {});
            this.navPathStack.pushPathByName('QuadrantPage', null);
          },
          onOpenSettings: () => {
            this.store.dismissActiveReview(true).catch(() => {});
            this.navPathStack.pushPathByName('ReviewSettingsPage', null);
          },
          onOpenTask: (taskId: string) => {
            this.store.dismissActiveReview(true).catch(() => {});
            const param: RouteParamId = { id: taskId };
            this.navPathStack.pushPathByName('TaskDetailPage', param);
          }
        })
      }

      // 全局文件下载进度浮条（切页、切会话仍可见可取消）
      Column() {
        DownloadProgressBar()
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: this.store.bottomAvoidVp + 68 })
      .hitTestBehavior(HitTestMode.Transparent)

      // 全局轻提示胶囊
      if (this.store.toastMessage.length > 0) {
        Text(this.store.toastMessage)
          .fontSize(13)
          .fontColor($r('app.color.bg_base'))
          .backgroundColor($r('app.color.text_title'))
          .padding({ left: 16, right: 16, top: 9, bottom: 9 })
          .borderRadius(999)
          .margin({ bottom: this.store.bottomAvoidVp + 76 })
          .shadow({ radius: 12, color: $r('app.color.shadow_float'), offsetX: 0, offsetY: 4 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    // 语音通话界面：来电时在任何页面上弹出，返回手势由 onCallBack 处理。
    .bindContentCover(this.call.visible && this.store.loggedIn, this.buildCallCover(), {
      modalTransition: ModalTransition.DEFAULT,
      onWillDismiss: (action: DismissContentCoverAction) => {
        if (action.reason === DismissReason.PRESS_BACK) {
          this.onCallBack();
        }
      }
    })
  }
}
