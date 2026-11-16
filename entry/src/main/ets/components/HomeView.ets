import { AppTheme } from '../common/AppTheme';
import { SCENES, SceneOption } from '../common/ChatTypes';

/**
 * 未连接态首页：渐变背景 + 头像 + 场景选择 + 开始按钮。
 * 对齐前端 HomeMainArea 的初始界面。
 */
@Component
export struct HomeView {
  @State selected: string = 'assistant';
  onStart: (sceneId: string) => void = () => {
  };

  @Builder
  header() {
    Row() {
      Text('实时对话')
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .fontColor('#5B5BF0')
      Blank()
      Row({ space: 6 }) {
        Circle()
          .width(7)
          .height(7)
          .fill(AppTheme.SUCCESS)
        Text('服务就绪')
          .fontSize(12)
          .fontColor(AppTheme.TEXT_SECONDARY)
      }
    }
    .width('100%')
    .height(44)
  }

  @Builder
  avatar() {
    Stack() {
      Text('AI')
        .fontSize(38)
        .fontWeight(FontWeight.Bold)
        .fontColor(AppTheme.TEXT_ON_DARK)
    }
    .width(132)
    .height(132)
    .borderRadius(66)
    .linearGradient({
      angle: 145,
      colors: [['#60A5FA', 0], ['#A78BFA', 0.55], ['#F472B6', 1]]
    })
    .shadow({ radius: 24, color: '#33818CF8', offsetY: 10 })
  }

  @Builder
  sceneCard(scene: SceneOption) {
    Column({ space: 6 }) {
      Row() {
        Text(scene.title)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.selected === scene.id ? '#4F46E5' : AppTheme.TEXT_PRIMARY)
        Blank()
        Text(scene.badge)
          .fontSize(10)
          .fontColor(this.selected === scene.id ? '#4F46E5' : AppTheme.TEXT_TERTIARY)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .backgroundColor(this.selected === scene.id ? '#E0E7FF' : '#F3F4F6')
          .borderRadius(6)
      }
      .width('100%')

      Text(scene.subtitle)
        .fontSize(11)
        .fontColor(AppTheme.TEXT_SECONDARY)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .padding(12)
    .borderRadius(12)
    .backgroundColor(this.selected === scene.id ? '#EEF2FF' : AppTheme.CARD)
    .border({
      width: this.selected === scene.id ? 1.5 : 1,
      color: this.selected === scene.id ? '#818CF8' : AppTheme.BORDER
    })
    .onClick(() => {
      this.selected = scene.id;
    })
  }

  build() {
    Column() {
      this.header()

      Column({ space: 0 }) {
        this.avatar()

        Text('Hi，欢迎体验实时对话式 AI')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.TEXT_PRIMARY)
          .margin({ top: 24 })

        Text('说完就能被打断，响应不用等')
          .fontSize(13)
          .fontColor(AppTheme.TEXT_SECONDARY)
          .margin({ top: 8 })

        Row({ space: 10 }) {
          ForEach(SCENES, (scene: SceneOption) => {
            this.sceneCard(scene)
          }, (scene: SceneOption) => scene.id)
        }
        .width('100%')
        .margin({ top: 28 })

        Button('开始对话')
          .width('100%')
          .height(52)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(AppTheme.TEXT_ON_DARK)
          .borderRadius(26)
          .linearGradient({ angle: 90, colors: [['#6366F1', 0], ['#A855F7', 1]] })
          .shadow({ radius: 18, color: '#406366F1', offsetY: 8 })
          .margin({ top: 26 })
          .onClick(() => {
            this.onStart(this.selected);
          })
      }
      .layoutWeight(1)
      .width('100%')
      .justifyContent(FlexAlign.Center)

      Text('AI 生成内容由大模型生成，不能完全保障真实')
        .fontSize(10)
        .fontColor(AppTheme.TEXT_TERTIARY)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 20, right: 20, top: 8, bottom: 18 })
  }
}
