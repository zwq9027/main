import UIAbility from '@ohos.app.ability.UIAbility';
import hilog from '@ohos.hilog';
import window from '@ohos.window';

export default class EntryAbility extends UIAbility {
  onCreate(want: object, launchParam: object): void {
    hilog.info(0x0000, 'WPRInterp', 'onCreate');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x0000, 'WPRInterp', 'loadContent failed: %{public}d', err.code);
      }
    });
  }

  onDestroy(): void {
    hilog.info(0x0000, 'WPRInterp', 'onDestroy');
  }
}
