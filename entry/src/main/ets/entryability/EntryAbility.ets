import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { NOTIFY_TARGET_KEY } from '../common/constants';
import { Logger } from '../common/logger';
import { AppRuntime } from '../services/AppRuntime';
import { restoreStatusBar } from '../services/call/statusBar';
import { AppStore } from '../stores/AppStore';
import { CallStore } from '../stores/CallStore';

export default class EntryAbility extends UIAbility {
  private mainWindow: window.Window | null = null;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    Logger.info('EntryAbility', `onCreate ability=${want.abilityName ?? ''} launchReason=${launchParam.launchReason}`);
    this.captureTarget(want);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    Logger.info('EntryAbility', `onNewWant launchReason=${launchParam.launchReason}`);
    this.captureTarget(want);
  }

  // 本地通知经 parameters 携带目标，代理提醒经 uri 携带目标
  private captureTarget(want: Want): void {
    let uri = '';
    const raw = want.parameters?.[NOTIFY_TARGET_KEY];
    if (typeof raw === 'string') {
      uri = raw;
    } else if (want.uri !== undefined && want.uri.startsWith('taskreminder://')) {
      uri = want.uri;
    }
    if (uri.length > 0) {
      AppStore.obtain().setPendingTarget(uri);
    }
  }

  onDestroy(): void {
    Logger.info('EntryAbility', 'onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    Logger.info('EntryAbility', 'onWindowStageCreate');
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    } catch (err) {
      Logger.warn('EntryAbility', '设置默认主题跟随系统失败');
    }

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        Logger.error('EntryAbility', `加载首页失败: ${err.code}`);
        return;
      }
      this.setupWindowAvoidArea(windowStage);
      AppStore.obtain().init(this.context).catch(() => {});
    });
  }

  onWindowStageDestroy(): void {
    this.mainWindow = null;
    Logger.info('EntryAbility', 'onWindowStageDestroy');
  }

  // 系统或应用内切换深浅色后，按新主题重设被通话界面改过的状态栏文字颜色。
  onConfigurationUpdate(_config: Configuration): void {
    if (this.mainWindow !== null && !CallStore.obtain().visible) {
      restoreStatusBar(this.mainWindow);
    }
  }

  onForeground(): void {
    Logger.info('EntryAbility', 'onForeground');
    AppRuntime.getInstance().onForeground();
  }

  onBackground(): void {
    Logger.info('EntryAbility', 'onBackground');
    AppRuntime.getInstance().onBackground();
  }

  private setupWindowAvoidArea(windowStage: window.WindowStage): void {
    try {
      const win = windowStage.getMainWindowSync();
      this.mainWindow = win;
      win.setWindowLayoutFullScreen(true).catch(() => {});
      this.syncAvoidAreaFromWindow(win);
      win.on('avoidAreaChange', () => {
        if (this.mainWindow !== null) {
          this.syncAvoidAreaFromWindow(this.mainWindow);
        }
      });
    } catch (err) {
      Logger.warn('EntryAbility', '初始化窗口避让区失败');
    }
  }

  private syncAvoidAreaFromWindow(win: window.Window): void {
    try {
      const uiContext = win.getUIContext();
      const systemArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const navArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      const topVp = uiContext.px2vp(systemArea.topRect.height);
      const bottomVp = uiContext.px2vp(navArea.bottomRect.height);
      AppStore.obtain().setAvoidAreas(topVp, bottomVp);
    } catch (err) {
      Logger.warn('EntryAbility', '读取窗口避让区失败');
    }
  }
}
