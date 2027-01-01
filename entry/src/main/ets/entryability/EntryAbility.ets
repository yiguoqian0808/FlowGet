import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { appLog } from '../platform/AppLog';
import { receiveShare } from '../platform/IncomingShare';

import { preferences } from '@kit.ArkData';

let activeAbility: EntryAbility | undefined = undefined;

export function selectAppearance(index: number): void {
  activeAbility?.changeAppearance(index);
}

export default class EntryAbility extends UIAbility {
  private mainWin: window.Window | undefined = undefined;

  private applyWant(want: Want): void {
    if (want.action === 'ohos.want.action.sendData' || want.action === 'ohos.want.action.sendMultipleData') {
      receiveShare(want);
      return;
    }
    try {
      const params = want.parameters;
      if (params && params['targetTab'] !== undefined) {
        const tab = Number(params['targetTab']);
        if (Number.isSafeInteger(tab) && tab >= 0 && tab <= 4) {
          AppStorage.setOrCreate('pendingTab', tab);
        }
      }
    } catch (_) {}
  }

  private appearance: number = 2; // 未设置时跟随系统

  changeAppearance(index: number): void {
    if (index < 0 || index > 2) return;
    this.appearance = index;
    AppStorage.setOrCreate('appearance', index);
    this.applyMode();
    try {
      const prefs = preferences.getPreferencesSync(this.context, { name: 'appearance' });
      prefs.putSync('mode', index);
      prefs.flush().catch(() => {});
    } catch (_) {}
  }

  private applyMode(): void {
    const mode = this.appearance === 2 ? ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET :
      (this.appearance === 1 ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT : ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    try { this.context.getApplicationContext().setColorMode(mode); } catch (_) {}
    this.applyBars(this.context.config);
  }

  private applyBars(config: Configuration): void {
    const dark = this.appearance === 2 ? config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK : this.appearance === 0;
    AppStorage.setOrCreate('darkMode', dark);
    if (this.mainWin) {
      try {
        this.mainWin.setWindowSystemBarProperties({
          statusBarColor: '#00000000',
          navigationBarColor: '#00000000',
          statusBarContentColor: dark ? '#F4F4F5' : '#18181B',
          navigationBarContentColor: dark ? '#F4F4F5' : '#18181B'
        });
      } catch (_) {}
    }
  }

  private updateAvoidAreas(win: window.Window): void {
    try {
      const sysArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const navArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      AppStorage.setOrCreate('safeTopPx', sysArea.topRect.height);
      AppStorage.setOrCreate('safeBottomPx', navArea.bottomRect.height);
    } catch (_) {}
  }

  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    appLog.initialize(this.context);
    activeAbility = this;
    try {
      const mode = preferences.getPreferencesSync(this.context, { name: 'appearance' }).getSync('mode', this.appearance);
      if (mode === 0 || mode === 1 || mode === 2) this.appearance = mode;
    } catch (_) {}
    AppStorage.setOrCreate('appearance', this.appearance);
    this.applyBars(this.context.config);
    this.applyWant(want);
  }

  onForeground(): void {
    appLog.setForeground(true);
    this.clearNotifications();
  }

  private async clearNotifications(): Promise<void> {
    // 只清除本应用已发出的通知，不停止正在执行的下载或后台长时任务。
    try {
      await notificationManager.cancelAll();
    } catch (_) {
      hilog.warn(0, 'FlowGetLog', 'Cannot clear app notifications');
    }
  }

  onBackground(): void {
    appLog.setForeground(false);
  }

  onDestroy(): void {
    if (activeAbility === this) activeAbility = undefined;
    appLog.dispose();
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.applyWant(want);
  }

  onConfigurationUpdate(_newConfig: Configuration): void {
    this.applyBars(_newConfig);
  }

  onWindowStageCreate(stage: window.WindowStage): void {
    // 用应用窗口判断竖屏。输入法挤压内容区时不要重建导航和正在编辑的输入框。
    try {
      const main = stage.getMainWindowSync();
      const bounds = main.getWindowProperties().windowRect;
      AppStorage.setOrCreate('portraitWindow', bounds.height > bounds.width);
      main.on('windowSizeChange', (size: window.Size) => {
        AppStorage.setOrCreate('portraitWindow', size.height > size.width);
      });
    } catch (_) {
      // 窗口暂不可用时仍继续加载首页。
    }
    stage.loadContent('pages/Index', () => {
      try {
        const win = stage.getMainWindowSync();
        this.mainWin = win;
        win.setWindowLayoutFullScreen(true);
        this.applyMode();
        this.updateAvoidAreas(win);
        win.on('avoidAreaChange', () => {
          this.updateAvoidAreas(win);
        });
      } catch (_) {}
    });
  }
}
