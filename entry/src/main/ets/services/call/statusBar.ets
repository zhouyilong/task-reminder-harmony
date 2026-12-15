import { BusinessError } from '@kit.BasicServicesKit';
import { ColorMetrics, window } from '@kit.ArkUI';
import { Logger } from '../../common/logger';

// 手动设置过状态栏文字颜色后，系统切换深浅色时不会再自动调整，需要应用自己跟着主题重设。
let statusBarOverridden = false;

function applyStatusBarColor(win: window.Window, color: Resource): void {
  try {
    win.setStatusBarColor(ColorMetrics.resourceColor(color)).catch((error: BusinessError) => {
      Logger.warn('StatusBar', `设置状态栏文字颜色失败: ${error.code}`);
    });
  } catch (error) {
    Logger.warn('StatusBar', '设置状态栏文字颜色失败');
  }
}

// 通话界面是深色底：状态栏文字用浅色。
export function useCallStatusBar(win: window.Window): void {
  statusBarOverridden = true;
  applyStatusBarColor(win, $r('app.color.call_text'));
}

// 按当前主题恢复：浅色模式深色字，深色模式浅色字。
export function restoreStatusBar(win: window.Window): void {
  if (statusBarOverridden) {
    applyStatusBarColor(win, $r('app.color.text_title'));
  }
}
