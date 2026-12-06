import {
  SYNC_FEATURE_RECURRING_REPEAT_OPTIONS, SYNC_FEATURE_TASK_REMINDER_OFFSETS
} from '../common/constants';
import { QuickAddPayload, QuickAddSheet } from '../components/QuickAddSheet';
import { AppStore, ChatContactsRouteParam, RouteParamId } from '../stores/AppStore';
import { ForcePasswordView } from '../views/auth/ForcePasswordView';
import { LoginView } from '../views/auth/LoginView';
import { ChatListView } from '../views/chat/ChatListView';
import { ChatThreadView } from '../views/chat/ChatThreadView';
import { MineView } from '../views/mine/MineView';
import {
  ChatContactsView, CompletedView, GlobalSearchView, RecordsView, SettingsPasswordView, StatsView, TrashView
} from '../views/more/MoreSubViews';
import { StickiesView } from '../views/stickies/StickiesView';
import { StickyDetailView } from '../views/stickies/StickyDetailView';
import { RecurringDetailView } from '../views/tasks/RecurringDetailView';
import { TaskDetailView } from '../views/tasks/TaskDetailView';
import { TasksView } from '../views/tasks/TasksView';
import { TodayView } from '../views/today/TodayView';

interface TabDescriptor {
  key: string;
  label: string;
  iconChar: string;
  logicalIndex: number;
}

@Entry
@ComponentV2
struct Index {
  @Provider('navPathStack') navPathStack: NavPathStack = new NavPathStack();
  @Local store: AppStore = AppStore.obtain();

  private getTabs(): TabDescriptor[] {
    const items: TabDescriptor[] = [
      { key: 'today', label: '今日', iconChar: '今', logicalIndex: 0 },
      { key: 'tasks', label: '待办', iconChar: '办', logicalIndex: 1 },
      { key: 'stickies', label: '便签', iconChar: '签', logicalIndex: 2 }
    ];
    if (this.store.chatEnabled) {
      items.push({ key: 'chat', label: '聊天', iconChar: '聊', logicalIndex: 3 });
    }
    items.push({ key: 'mine', label: '我的', iconChar: '我', logicalIndex: 4 });
    return items;
  }

  private showFab(): boolean {
    return this.store.activeTabIndex === 0 ||
      this.store.activeTabIndex === 1 ||
      this.store.activeTabIndex === 2;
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
    } else if (name === 'StickyDetailPage') {
      StickyDetailView({ taskId: (param as RouteParamId).id });
    } else if (name === 'ChatThreadPage') {
      ChatThreadView({ conversationId: (param as RouteParamId).id });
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
    }
  }

  @Builder
  private buildBottomTabBar() {
    Row() {
      ForEach(this.getTabs(), (tab: TabDescriptor) => {
        Column({ space: 3 }) {
          Stack({ alignContent: Alignment.TopEnd }) {
            Stack({ alignContent: Alignment.Center }) {
              Circle()
                .width(34)
                .height(34)
                .fill(this.store.activeTabIndex === tab.logicalIndex
                  ? $r('app.color.brand_soft')
                  : Color.Transparent)
              Text(tab.iconChar)
                .fontSize(15)
                .fontWeight(this.store.activeTabIndex === tab.logicalIndex
                  ? FontWeight.Bold
                  : FontWeight.Medium)
                .fontColor(this.store.activeTabIndex === tab.logicalIndex
                  ? $r('app.color.brand_primary')
                  : $r('app.color.text_muted'))
            }

            if (tab.key === 'chat' && this.store.chatUnreadTotal > 0) {
              Text(this.store.chatUnreadTotal > 99 ? '99+' : `${this.store.chatUnreadTotal}`)
                .fontSize(10)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_on_brand'))
                .backgroundColor($r('app.color.semantic_danger'))
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .borderRadius(999)
            }
          }

          Text(tab.label)
            .fontSize(11)
            .fontWeight(this.store.activeTabIndex === tab.logicalIndex
              ? FontWeight.Bold
              : FontWeight.Regular)
            .fontColor(this.store.activeTabIndex === tab.logicalIndex
              ? $r('app.color.brand_primary')
              : $r('app.color.text_muted'))
        }
        .layoutWeight(1)
        .padding({ top: 6, bottom: 6 })
        .alignItems(HorizontalAlign.Center)
        .onClick(() => {
          this.store.activeTabIndex = tab.logicalIndex;
        })
      }, (tab: TabDescriptor) => tab.key)
    }
    .width('100%')
    .padding({ bottom: this.store.bottomAvoidVp })
    .backgroundColor($r('app.color.bg_base'))
    .border({ width: { top: 1 }, color: $r('app.color.border_subtle') })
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
                } else if (this.store.activeTabIndex === 2) {
                  StickiesView()
                } else if (this.store.activeTabIndex === 3 && this.store.chatEnabled) {
                  ChatListView()
                } else {
                  MineView()
                }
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
                .margin({ right: 18, bottom: this.store.bottomAvoidVp + 74 })
                .onClick(() => {
                  if (this.store.activeTabIndex === 2) {
                    const param: RouteParamId = { id: '' };
                    this.navPathStack.pushPathByName('StickyDetailPage', param);
                  } else if (this.store.activeTabIndex === 1 && this.store.tasksSegmentIndex === 1) {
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

      // 全局轻提示胶囊
      if (this.store.toastMessage.length > 0) {
        Text(this.store.toastMessage)
          .fontSize(13)
          .fontColor($r('app.color.text_on_brand'))
          .backgroundColor($r('app.color.text_title'))
          .padding({ left: 16, right: 16, top: 9, bottom: 9 })
          .borderRadius(999)
          .margin({ bottom: this.store.bottomAvoidVp + 82 })
          .shadow({ radius: 12, color: $r('app.color.shadow_float'), offsetX: 0, offsetY: 4 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.bg_canvas'))
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
