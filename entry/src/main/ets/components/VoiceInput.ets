import { SiriWaveView } from './SiriWaveView';
import { AppTheme } from '../common/AppTheme';

/**
 * 文字与语音共用输入位。电平变化只更新输入组件，不重建消息列表。
 */
@Component
export struct VoiceInput {
  @Link text: string;
  @Prop @Watch('onMicChanged') micMuted: boolean = true;
  @StorageProp('waveLevel') @Watch('onLevelChanged') level: number = 0;
  @State showWave: boolean = false;
  onSubmit: () => void = () => {};
  private manualText: boolean = false;
  private silenceTimer: number = -1;

  aboutToDisappear(): void {
    this.clearSilenceTimer();
  }

  private clearSilenceTimer(): void {
    if (this.silenceTimer !== -1) {
      clearTimeout(this.silenceTimer);
      this.silenceTimer = -1;
    }
  }

  private onMicChanged(): void {
    if (this.micMuted) {
      this.clearSilenceTimer();
      this.showWave = false;
    }
  }

  private onLevelChanged(): void {
    if (this.micMuted || this.manualText || this.level < AppTheme.WAVE_VISIBILITY_THRESHOLD) {
      return;
    }
    this.showWave = true;
    this.clearSilenceTimer();
    this.waitForSilence();
  }

  private waitForSilence(): void {
    this.silenceTimer = setTimeout(() => {
      this.silenceTimer = -1;
      if (!this.micMuted && !this.manualText && this.level >= AppTheme.WAVE_VISIBILITY_THRESHOLD) {
        this.waitForSilence();
        return;
      }
      this.showWave = false;
      console.info('[VoiceInput] silence 3s, show text input');
    }, 3000);
  }

  private showText(): void {
    this.manualText = true;
    this.clearSilenceTimer();
    this.showWave = false;
    console.info('[VoiceInput] wave tapped, show text input');
  }

  build() {
    Stack() {
      if (this.showWave) {
        Row() {
          SiriWaveView({
            active: this.level >= AppTheme.WAVE_VISIBILITY_THRESHOLD,
            amplitude: 0.22 + this.level * 0.78
          })
        }
        .width('100%')
        .height(44)
        .padding({ left: 14, right: 14 })
        .id('voiceWave')
        .accessibilityText('切换到文字输入')
        .onClick(() => this.showText())
      } else {
        TextInput({ text: this.text, placeholder: '输入消息，或直接说话' })
          .id('callInput')
          .width('100%')
          .height(44)
          .fontSize(14)
          .backgroundColor(Color.Transparent)
          .padding({ left: 14, right: 14 })
          .onChange((value: string) => this.text = value)
          .onSubmit(() => this.onSubmit())
          .onFocus(() => this.manualText = true)
          .onBlur(() => this.manualText = false)
          .onAppear(() => {
            if (this.manualText) {
              this.getUIContext().getFocusController().requestFocus('callInput');
            }
          })
      }
    }
    .width('100%')
    .height(44)
    .borderRadius(22)
    .backgroundColor(AppTheme.SOFT_PINK)
  }
}
