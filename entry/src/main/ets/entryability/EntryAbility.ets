import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { appLog } from '../platform/AppLog';

export default class EntryAbility extends UIAbility {
  private mainWin: window.Window | undefined = undefined;

  private applyWant(want: Want): void {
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

  private applySystemBarDark(): void {
    AppStorage.setOrCreate('darkMode', true);
    if (this.mainWin) {
      try {
        this.mainWin.setWindowSystemBarProperties({
          statusBarColor: '#00000000',
          navigationBarColor: '#00000000',
          statusBarContentColor: '#F4F4F5',
          navigationBarContentColor: '#F4F4F5'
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
    AppStorage.setOrCreate('darkMode', true);
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    } catch (_) {}
    this.applyWant(want);
  }

  onForeground(): void {
    appLog.setForeground(true);
  }

  onBackground(): void {
    appLog.setForeground(false);
  }

  onDestroy(): void {
    appLog.dispose();
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.applyWant(want);
  }

  onConfigurationUpdate(_newConfig: Configuration): void {
    this.applySystemBarDark();
  }

  onWindowStageCreate(stage: window.WindowStage): void {
    stage.loadContent('pages/Index', () => {
      try {
        const win = stage.getMainWindowSync();
        this.mainWin = win;
        win.setWindowLayoutFullScreen(true);
        this.applySystemBarDark();
        this.updateAvoidAreas(win);
        win.on('avoidAreaChange', () => {
          this.updateAvoidAreas(win);
        });
      } catch (_) {}
    });
  }
}
