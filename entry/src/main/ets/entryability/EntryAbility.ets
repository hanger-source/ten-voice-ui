import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { display, window } from '@kit.ArkUI';

const DOMAIN = 0x0000;
const TAG = 'TenVoiceChat';

export default class EntryAbility extends UIAbility {
  private mainWindow: window.Window | undefined = undefined;
  private density: number = 1;
  private avoidAreaListener = (data: window.AvoidAreaOptions): void => {
    this.updateAvoidArea(data.type, data.area);
  };

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onCreate');
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onDestroy');
  }

  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageCreate');

    await this.applyImmersiveWindow(windowStage);
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, 'Succeeded in loading the content.');
    });
  }

  /**
   * 沉浸式窗口：内容延伸到状态栏与底部导航条，系统栏图标用深色（页面是浅色底）。
   * 避让数据先初始化、再加载页面。安全区统一由 Index 消费。
   */
  private async applyImmersiveWindow(windowStage: window.WindowStage): Promise<void> {
    try {
      const mainWindow: window.Window = windowStage.getMainWindowSync();
      this.mainWindow = mainWindow;
      this.density = display.getDefaultDisplaySync().densityPixels;
      await mainWindow.setWindowLayoutFullScreen(true);
      await mainWindow.setWindowSystemBarProperties({
        statusBarContentColor: '#1F2937',
        navigationBarContentColor: '#1F2937'
      });

      mainWindow.on('avoidAreaChange', this.avoidAreaListener);
      this.updateAvoidArea(window.AvoidAreaType.TYPE_SYSTEM,
        mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM));
      this.updateAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR,
        mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR));
      this.updateAvoidArea(window.AvoidAreaType.TYPE_KEYBOARD,
        mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_KEYBOARD));
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'applyImmersiveWindow failed: %{public}s', JSON.stringify(error));
    }
  }

  private updateAvoidArea(type: window.AvoidAreaType, area: window.AvoidArea): void {
    if (type === window.AvoidAreaType.TYPE_SYSTEM) {
      AppStorage.setOrCreate('statusBarHeight', area.topRect.height / this.density);
    } else if (type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
      AppStorage.setOrCreate('navBarHeight', area.bottomRect.height / this.density);
    } else if (type === window.AvoidAreaType.TYPE_KEYBOARD) {
      AppStorage.setOrCreate('keyboardVisible', area.bottomRect.height > 0);
    } else {
      return;
    }
    hilog.info(DOMAIN, TAG, 'avoidArea type=%{public}d top=%{public}s bottom=%{public}s',
      type, String(area.topRect.height / this.density), String(area.bottomRect.height / this.density));
  }

  onWindowStageDestroy(): void {
    this.mainWindow?.off('avoidAreaChange', this.avoidAreaListener);
    this.mainWindow = undefined;
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onBackground');
  }
}
