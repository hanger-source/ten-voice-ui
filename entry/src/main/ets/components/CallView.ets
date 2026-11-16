import { common } from '@kit.AbilityKit';
import { uiMaterial } from '@kit.ArkUI';

import { graphPathForScene } from '../common/SceneGraph';
import { AppRuntime } from '../runtime/AppRuntime';
import { AppTheme } from '../common/AppTheme';
import { ChatMessage, ChatRole } from '../common/ChatTypes';
import { MessageBubble } from './MessageBubble';
import { VoiceInput } from './VoiceInput';

/**
 * 通话态：AI 头像背景 + 消息流 + 声波 + 打断 + 输入 + 底部控制。
 * 所有内容都来自图（AppRuntime），页面不做任何模拟。
 */
@Component
export struct CallView {
  onHangUp: () => void = () => {
  };
  sceneTitle: string = 'AI 助手';
  sceneId: string = 'assistant';

  @State messages: ChatMessage[] = [];
  @State isPlaying: boolean = false;
  @State @Watch('onSpeakingChanged') isSpeaking: boolean = false;
  @State micMuted: boolean = true;
  @State micChanging: boolean = false;
  /** 标题栏内容高度，系统状态栏由 Index 避让。 */
  private titleBarHeight: number = 64;
  /** 操作行46 + 内边距20 + 背板外侧上下留白24。 */
  private bottomBarHeight: number = 90;
  @State inputText: string = '';
  @State elapsed: number = 0;
  @State avatarScale: number = 1;
  @State statusText: string = '已连接';

  private clockTimer: number = -1;
  private breathGeneration: number = 0;
  private seq: number = 0;
  private currentAiMessage: ChatMessage | null = null;
  private partialUserId: string = '';
  private pendingAiText: string = '';
  private aiStreamEnded: boolean = false;
  private typeTimer: number = -1;
  private scroller: Scroller = new Scroller();
  private runtime: AppRuntime = AppRuntime.get();

  aboutToAppear(): void {
    // 确认沉浸光感的实际生效状态（enable/default/disable + 设备支持度）
    try {
      console.info(`[CallView] materialInfo=${JSON.stringify(uiMaterial.getMaterialInfo())}`);
    } catch (err) {
      console.error(`[CallView] material info failed: ${JSON.stringify(err)}`);
    }
    this.runtime.setSink((role: string, text: string, isFinal: boolean) => {
      this.onRuntimeMessage(role, text, isFinal);
    });
    const host: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.runtime.start(host, graphPathForScene(this.sceneId));

    const connectedAt: number = Date.now();
    this.clockTimer = setInterval(() => {
      this.elapsed = Math.floor((Date.now() - connectedAt) / 1000);
      this.isPlaying = this.runtime.isPlaying();
      this.isSpeaking = this.runtime.hasSpeechOutput();
    }, 200);

  }

  aboutToDisappear(): void {
    this.breathGeneration += 1;
    if (this.clockTimer !== -1) {
      clearInterval(this.clockTimer);
      this.clockTimer = -1;
    }
    if (this.typeTimer !== -1) {
      clearInterval(this.typeTimer);
      this.typeTimer = -1;
    }
  }

  private nextId(): string {
    this.seq += 1;
    return `msg-${this.seq}`;
  }

  private formatClock(seconds: number): string {
    const m: number = Math.floor(seconds / 60);
    const s: number = seconds % 60;
    const mm: string = m < 10 ? `0${m}` : `${m}`;
    const ss: string = s < 10 ? `0${s}` : `${s}`;
    return `${mm}:${ss}`;
  }

  private scrollToBottom(): void {
    // 等新消息完成布局再滚，否则 scrollEdge 作用在旧内容上，滚不到底
    setTimeout(() => {
      try {
        this.scroller.scrollEdge(Edge.Bottom);
      } catch (err) {
        // List 还没挂载时忽略
      }
    }, 0);
  }

  private onSpeakingChanged(): void {
    const generation: number = ++this.breathGeneration;
    if (this.isSpeaking) {
      this.animateBreath(true, generation);
    } else {
      this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
        this.avatarScale = 1;
      });
    }
    console.info(`[CallView] speaking=${this.isSpeaking} playback=${this.runtime.getPlaybackLevel()}`);
  }

  private animateBreath(expand: boolean, generation: number): void {
    if (!this.isSpeaking || generation !== this.breathGeneration) {
      return;
    }
    this.getUIContext().animateTo({
      duration: 2000,
      curve: Curve.EaseInOut,
      onFinish: () => this.animateBreath(!expand, generation)
    }, () => {
      this.avatarScale = expand ? 1.25 : 1;
    });
  }

  private pushAiFinal(text: string): void {
    this.messages = [...this.messages, new ChatMessage(this.nextId(), ChatRole.AI, text, false)];
    this.scrollToBottom();
  }

  private pushUserMessage(text: string): void {
    this.messages = [...this.messages, new ChatMessage(this.nextId(), ChatRole.USER, text, false)];
    this.scrollToBottom();
  }

  private pushSystemMessage(text: string): void {
    this.messages = [...this.messages, new ChatMessage(this.nextId(), ChatRole.SYSTEM, text, false)];
    this.scrollToBottom();
  }

  /** 用户识别中间结果：先显示临时气泡，最终结果定稿。 */
  private onUserPartial(text: string): void {
    if (this.partialUserId.length === 0) {
      // 关键：中间结果只建临时用户气泡，绝不能重置 AI 气泡。
      // 麦克风常开，环境音/回声都会产生 partial，之前每个 partial 都把
      // 正在累积的回答清掉，导致每个 AI 气泡只有两三个字。
      const id: string = this.nextId();
      this.partialUserId = id;
      this.messages = [...this.messages, new ChatMessage(id, ChatRole.USER, text, true)];
    } else {
      // key 不变的情况下替换数组元素不会触发 ListItem 重建，
      // 必须直接改对象字段，靠 @Observed 刷新这一条
      const found: ChatMessage | undefined = this.messages.find((m: ChatMessage): boolean =>
      m.id === this.partialUserId);
      if (found !== undefined) {
        found.text = text;
      }
    }
    this.scrollToBottom();
  }

  private onUserFinal(text: string): void {
    // 用户说完一句才是新回合：这里才收掉上一个 AI 气泡
    this.startNewAiTurn();
    if (this.partialUserId.length > 0) {
      const found: ChatMessage | undefined = this.messages.find((m: ChatMessage): boolean =>
      m.id === this.partialUserId);
      if (found !== undefined) {
        found.text = text;
        found.streaming = false;
      }
      this.partialUserId = '';
    } else {
      this.pushUserMessage(text);
    }
    this.scrollToBottom();
  }

  /** AI 文本先入缓冲，再由打字机逐字上屏——否则数据一到齐就是"唰"地全出。 */
  /** 新回合：立刻收掉上一个 AI 气泡，并丢弃还没打完的积压文本。 */
  private startNewAiTurn(): void {
    if (this.typeTimer !== -1) {
      clearInterval(this.typeTimer);
      this.typeTimer = -1;
    }
    this.pendingAiText = '';
    this.aiStreamEnded = false;
    if (this.currentAiMessage !== null) {
      this.finishAiMessage();
    }
  }

  private enqueueAiText(text: string): void {
    this.pendingAiText += text;
    this.pumpTypewriter();
  }

  private pumpTypewriter(): void {
    if (this.typeTimer !== -1) {
      return;
    }
    this.typeTimer = setInterval(() => {
      if (this.pendingAiText.length === 0) {
        clearInterval(this.typeTimer);
        this.typeTimer = -1;
        if (this.aiStreamEnded) {
          this.finishAiMessage();
        }
        return;
      }
      // 统一按语速吐字（约 8 字/秒）：快慢只跟内容，不跟播放状态，
      // 否则一播完就"刷"地追平，看起来像突然抽风
      const step: number = 1;
      const chunk: string = this.pendingAiText.substring(0, step);
      this.pendingAiText = this.pendingAiText.substring(step);
      this.appendAiText(chunk);
    }, 120);
  }

  private appendAiText(chunk: string): void {
    if (this.currentAiMessage === null) {
      const message: ChatMessage = new ChatMessage(this.nextId(), ChatRole.AI, chunk, true);
      this.currentAiMessage = message;
      this.messages = [...this.messages, message];
    } else {
      // 直接改对象字段：@ObjectLink 只刷新这一条气泡，不重建整个列表
      this.currentAiMessage.text += chunk;
    }
    this.scrollToBottom();
  }

  private finishAiMessage(): void {
    if (this.currentAiMessage !== null) {
      this.currentAiMessage.streaming = false;
      this.currentAiMessage = null;
    }
    this.aiStreamEnded = false;
  }

  private onRuntimeMessage(role: string, text: string, isFinal: boolean): void {
    if (role === 'audio') {
      this.isPlaying = true;
      return;
    }
    if (role === 'audio_end') {
      // 播放、生成和文字输出是否结束，由真实运行时状态统一判断。
      return;
    }
    if (role === 'user_partial') {
      this.onUserPartial(text);
      return;
    }
    if (role === 'user') {
      this.onUserFinal(text);
      return;
    }
    if (role === 'system') {
      this.startNewAiTurn();
      this.isPlaying = false;
      this.pushSystemMessage(text);
      return;
    }
    if (role !== 'assistant') {
      return;
    }

    if (text.length > 0) {
      this.enqueueAiText(text);
    }
    if (isFinal) {
      this.aiStreamEnded = true;
      if (this.pendingAiText.length === 0 && this.typeTimer === -1) {
        this.finishAiMessage();
      }
    }
  }

  private handleSend(): void {
    const text: string = this.inputText.trim();
    if (text.length === 0) {
      return;
    }
    this.inputText = '';
    // 新消息无条件切断当前回合（幂等）；不依赖 isPlaying 是否准确
    this.runtime.interrupt();
    this.startNewAiTurn();
    this.isPlaying = false;
    this.isSpeaking = false;
    this.pushUserMessage(text);
    this.runtime.sendUserText(text);
  }

  private interruptByUser(): void {
    this.runtime.interrupt();
    this.startNewAiTurn();
    this.isPlaying = false;
    this.isSpeaking = false;
    console.info('[CallView] reply interrupted by stop button');
  }

  private confirmExit(): void {
    this.getUIContext().showAlertDialog({
      title: '退出对话？',
      message: '退出后将结束当前语音对话。',
      primaryButton: { value: '继续对话', action: () => {} },
      secondaryButton: {
        value: '退出',
        fontColor: AppTheme.DANGER,
        action: () => {
          console.info('[CallView] exit confirmed');
          this.runtime.stop();
          this.onHangUp();
        }
      }
    });
  }

  private async setMicMuted(muted: boolean): Promise<void> {
    if (this.micChanging) {
      return;
    }
    this.micChanging = true;
    try {
      await this.runtime.setMicMuted(muted);
    } catch (err) {
      console.error(`[CallView] mic switch failed: ${String(err)}`);
      this.getUIContext().getPromptAction().showToast({ message: '麦克风切换失败，请重试' });
    } finally {
      this.micMuted = this.runtime.isMicMuted();
      this.micChanging = false;
      console.info(`[CallView] mic muted=${this.micMuted}`);
    }
  }

  @Builder
  header() {
    Column() {
      Row({ space: 8 }) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.chevron_backward'))
            .fontSize(20)
            .fontColor([AppTheme.TEXT_PRIMARY])
        }
        .width(36)
        .height(36)
        .backgroundColor(Color.Transparent)
        .id('exitCall')
        .accessibilityText('退出对话')
        .onClick(() => {
          this.confirmExit();
        })

        Circle()
          .width(8)
          .height(8)
          .fill(this.isPlaying ? '#F59E0B' : AppTheme.SUCCESS)
        Row({ space: 8 }) {
          Text(this.sceneTitle)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(AppTheme.TEXT_PRIMARY)
          Text(this.isPlaying ? '正在回答' : this.statusText)
            .fontSize(11)
            .fontColor(AppTheme.TEXT_SECONDARY)
        }
        .alignItems(VerticalAlign.Center)

        Blank()

        Text(this.formatClock(this.elapsed))
          .fontSize(13)
          .fontColor(AppTheme.TEXT_SECONDARY)
      }
      .width('100%')
      .height(52)
      .padding({ left: 8, right: 16 })
      .borderRadius(26)
      .id('callHeader')
      // 自定义标题必须在标题槽内对自身设置材质，title options 不覆盖它。
      .systemMaterial(new uiMaterial.ImmersiveMaterial({
        style: uiMaterial.ImmersiveStyle.THIN,
        applyShadow: false,
        interactive: true,
        lightEffect: {}
      }))
    }
    .width('100%')
    .height(this.titleBarHeight)
    .padding({ left: 12, right: 12 })
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  micButton() {
    Stack() {
      SymbolGlyph(this.micMuted ? $r('sys.symbol.mic_slash') : $r('sys.symbol.mic'))
        .fontSize(22)
        .fontColor([this.micMuted ? AppTheme.TEXT_PRIMARY : AppTheme.TEXT_ON_DARK])
    }
    .width(46)
    .height(46)
    .borderRadius(23)
    .backgroundColor(this.micMuted ? AppTheme.SOFT_PINK : AppTheme.SUCCESS)
  }

  @Builder
  primaryActionButton() {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph(this.isPlaying ? $r('sys.symbol.square_fill') : $r('sys.symbol.arrow_up'))
        .fontSize(this.isPlaying ? 18 : 22)
        .fontColor([AppTheme.TEXT_ON_DARK])
    }
    .width(46)
    .height(46)
    .borderRadius(23)
    .backgroundColor(this.isPlaying ? AppTheme.DANGER : AppTheme.ACCENT)
    .id(this.isPlaying ? 'interruptCall' : 'sendMessage')
    .accessibilityText(this.isPlaying ? '打断回复' : '发送消息')
    .onClick(() => {
      if (this.isPlaying) {
        this.interruptByUser();
      } else {
        this.handleSend();
      }
    })
  }

  @Builder
  chatArea() {
    Stack() {
      Stack() {
        Text('AI')
          .fontSize(34)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.TEXT_ON_DARK)
      }
      .width(120)
      .height(120)
      .borderRadius(60)
      .linearGradient({
        angle: 145,
        colors: [['#60A5FA', 0], ['#A78BFA', 0.55], ['#F472B6', 1]]
      })
      .opacity(this.isSpeaking ? 0.30 : 0.16)
      .scale({ x: this.avatarScale, y: this.avatarScale })

      List({ space: 2, scroller: this.scroller }) {
        ForEach(this.messages, (item: ChatMessage) => {
          ListItem() {
            MessageBubble({ message: item })
          }
        }, (item: ChatMessage) => item.id)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 14, right: 14 })
      // 留出首尾停靠位置，同时允许消息实际滚入上下栏背后。
      .contentStartOffset(this.titleBarHeight + 12)
      .contentEndOffset(this.bottomBarHeight + 12)
      .scrollBar(BarState.Off)
      .id('callMessages')

    }
    .width('100%')
    .height('100%')
  }

  @Builder
  bottomBar() {
    Column() {
      Row({ space: 8 }) {
        VoiceInput({ text: this.inputText, micMuted: this.micMuted, onSubmit: () => this.handleSend() })
        .layoutWeight(1)

        Stack() {
          this.micButton()
        }
        .id('toggleMic')
        .enabled(!this.micChanging)
        .accessibilityText(this.micMuted ? '开启麦克风' : '关闭麦克风')
        .onClick(() => {
          this.setMicMuted(!this.micMuted);
        })

        this.primaryActionButton()
      }
      .width('100%')
      .height(66)
      .padding({ left: 16, right: 16, top: 10, bottom: 10 })
      .borderRadius(33)
      .id('callControls')
      .systemMaterial(new uiMaterial.ImmersiveMaterial({
        style: uiMaterial.ImmersiveStyle.THIN,
        applyShadow: false,
        interactive: true,
        lightEffect: {}
      }))
    }
    .width('100%')
    .height(this.bottomBarHeight)
    .padding(12)
  }

  build() {
    Navigation() {
      Tabs({ barPosition: BarPosition.End, index: 0 }) {
        TabContent() {
          this.chatArea()
        }
        .tabBar(this.bottomBar())
      }
      .barMode(BarMode.Fixed)
      .barHeight(this.bottomBarHeight)
      .barWidth('100%')
      .barOverlap(true)
      .vertical(false)
      // 背板只画在自定义操作行上，不启用原生悬浮页签的额外蒙层与阴影。
      .barBackgroundColor(Color.Transparent)
      .barBackgroundBlurStyle(BlurStyle.NONE)
      .scrollable(false)
      .width('100%')
      .height('100%')
    }
    .title({ builder: this.header, height: this.titleBarHeight }, { barStyle: BarStyle.STACK })
    .hideBackButton(true)
    .hideToolBar(true)
    .titleMode(NavigationTitleMode.Mini)
    .mode(NavigationMode.Stack)
    .width('100%')
    .height('100%')
  }
}
