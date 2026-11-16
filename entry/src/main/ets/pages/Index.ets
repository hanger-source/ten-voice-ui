import { KeyboardAvoidMode } from '@kit.ArkUI';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';

import { HomeView } from '../components/HomeView';
import { CallView } from '../components/CallView';
import { SCENES, SceneOption } from '../common/ChatTypes';

/**
 * 唯一的页面与状态机：未连接 → 通话中。
 * 页面只负责切换视图和传递场景标题，业务状态留在各自组件内部。
 */
@Entry
@Component
struct Index {
  @State connected: boolean = false;
  @State sceneTitle: string = 'AI 助手';
  @State sceneId: string = 'assistant';
  @StorageProp('statusBarHeight') statusBarHeight: number = 0;
  @StorageProp('navBarHeight') navBarHeight: number = 0;
  @StorageProp('keyboardVisible') keyboardVisible: boolean = false;

  aboutToAppear(): void {
    // 键盘弹出时压缩页面高度（而不是整体上移把顶部栏推出屏幕）
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    this.requestMicPermission();
  }

  /** 麦克风权限必须在运行时申请，manifest 里声明不够。 */
  private async requestMicPermission(): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const atManager = abilityAccessCtrl.createAtManager();
      const permissions: Array<Permissions> = ['ohos.permission.MICROPHONE'];
      const result = await atManager.requestPermissionsFromUser(context, permissions);
      console.info(`[Index] mic authResults=${JSON.stringify(result.authResults)}`);
    } catch (err) {
      console.error(`[Index] request mic permission failed: ${JSON.stringify(err)}`);
    }
  }

  private resolveTitle(sceneId: string): string {
    const found: SceneOption | undefined = SCENES.find((scene: SceneOption) => scene.id === sceneId);
    return found === undefined ? 'AI 助手' : found.title;
  }

  build() {
    Stack() {
      // 背景覆盖整个窗口；交互内容只在这一层避让系统栏。
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: this.connected ? 160 : 135,
          colors: this.connected ? [['#E8EEFF', 0], ['#F3E9FF', 0.45], ['#FFE9F3', 1]] :
            [['#EFF6FF', 0], ['#FDF2F8', 1]]
        })

      Column() {
        if (this.connected) {
          CallView({
            sceneTitle: this.sceneTitle,
            sceneId: this.sceneId,
            onHangUp: () => {
              this.connected = false;
            }
          })
        } else {
          HomeView({
            onStart: (sceneId: string) => {
              this.sceneTitle = this.resolveTitle(sceneId);
              this.sceneId = sceneId;
              this.connected = true;
            }
          })
        }
      }
      .width('100%')
      .height('100%')
      .padding({ top: this.statusBarHeight, bottom: this.keyboardVisible ? 0 : this.navBarHeight })
    }
    .width('100%')
    .height('100%')
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
  }
}
