import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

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

  private applyColorMode(mode: ConfigurationConstant.ColorMode | undefined): void {
    const isDark = mode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    AppStorage.setOrCreate('darkMode', isDark);
    if (this.mainWin) {
      try {
        this.mainWin.setWindowSystemBarProperties({
          statusBarColor: '#00000000',
          navigationBarColor: '#00000000',
          statusBarContentColor: isDark ? '#F4F4F5' : '#18181B',
          navigationBarContentColor: isDark ? '#F4F4F5' : '#18181B'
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
    this.applyColorMode(this.context.config.colorMode);
    this.applyWant(want);
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.applyWant(want);
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    this.applyColorMode(newConfig.colorMode);
  }

  onWindowStageCreate(stage: window.WindowStage): void {
    stage.loadContent('pages/Index', () => {
      try {
        const win = stage.getMainWindowSync();
        this.mainWin = win;
        win.setWindowLayoutFullScreen(true);
        this.applyColorMode(this.context.config.colorMode);
        this.updateAvoidAreas(win);
        win.on('avoidAreaChange', () => {
          this.updateAvoidAreas(win);
        });
      } catch (_) {}
    });
  }
}
