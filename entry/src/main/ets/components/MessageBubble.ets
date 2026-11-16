import { AppTheme } from '../common/AppTheme';
import { ChatMessage, ChatRole } from '../common/ChatTypes';

/**
 * 单条消息气泡：AI 左对齐淡粉底，用户右对齐品牌色，系统消息居中。
 */
@Component
export struct MessageBubble {
  @ObjectLink message: ChatMessage;

  @Builder
  avatar(isAi: boolean) {
    Stack() {
      Text(isAi ? 'AI' : '我')
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor(AppTheme.TEXT_ON_DARK)
    }
    .width(28)
    .height(28)
    .borderRadius(14)
    .linearGradient({
      angle: 135,
      colors: isAi ? [['#60A5FA', 0], ['#A78BFA', 1]] : [['#F472B6', 0], ['#FB923C', 1]]
    })
  }

  @Builder
  systemLine() {
    Text(this.message.text)
      .fontSize(12)
      .fontColor(AppTheme.TEXT_TERTIARY)
      .backgroundColor('#F3F4F6')
      .borderRadius(10)
      .padding({ left: 10, right: 10, top: 4, bottom: 4 })
  }

  build() {
    if (this.message.role === ChatRole.SYSTEM) {
      Row() {
        this.systemLine()
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .margin({ top: 6, bottom: 6 })
    } else {
      Row({ space: 8 }) {
        if (this.message.role === ChatRole.AI) {
          this.avatar(true)
        } else {
          Blank()
        }

        Text(this.message.streaming ? `${this.message.text} ▍` : this.message.text)
          .fontSize(15)
          .lineHeight(23)
          .fontColor(this.message.role === ChatRole.USER ? AppTheme.TEXT_ON_DARK : AppTheme.TEXT_PRIMARY)
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .backgroundColor(this.message.role === ChatRole.USER ? AppTheme.ACCENT : AppTheme.BUBBLE_AI)
          .borderRadius(16)
          .constraintSize({ maxWidth: '74%' })

        if (this.message.role === ChatRole.USER) {
          this.avatar(false)
        } else {
          Blank()
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      .margin({ top: 6, bottom: 6 })
    }
  }
}
