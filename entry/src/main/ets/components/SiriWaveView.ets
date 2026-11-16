import { AppTheme } from '../common/AppTheme';

/**
 * 语音波形：对齐前端 siriwave 的观感（多条叠加正弦曲线，粉→紫→蓝，中间高两端低）。
 * 用 Canvas 自绘，不依赖第三方库。
 */
@Component
export struct SiriWaveView {
  @Prop active: boolean = false;
  @Prop amplitude: number = 0.6;

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private timerId: number = -1;
  private phase: number = 0;
  private canvasW: number = 0;
  private canvasH: number = 0;
  /** 当前实际幅度：向目标值缓动，避免电平跳变导致视觉突兀。 */
  private currentAmp: number = 0;

  aboutToAppear(): void {
    this.startLoop();
  }

  aboutToDisappear(): void {
    this.stopLoop();
  }

  private startLoop(): void {
    if (this.timerId !== -1) {
      return;
    }
    this.timerId = setInterval(() => {
      this.phase += this.active ? 0.09 : 0.02;
      this.draw();
    }, 33);
  }

  private stopLoop(): void {
    if (this.timerId !== -1) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private draw(): void {
    if (this.canvasW <= 0 || this.canvasH <= 0) {
      return;
    }
    const ctx = this.ctx;
    ctx.clearRect(0, 0, this.canvasW, this.canvasH);
    const centerY = this.canvasH / 2;

    // 先缓动到目标幅度：上升/下降都平滑，不跟着电平突跳
    const target: number = this.active ? this.amplitude : 0;
    this.currentAmp += (target - this.currentAmp) * 0.12;
    const effective: number = this.currentAmp < 0.004 ? 0 : this.currentAmp;

    for (let i = 0; i < AppTheme.WAVE_COLORS.length; i++) {
      const baseAmp = effective > 0 ? this.canvasH * 0.30 * effective : 1.5;
      const amp = baseAmp * (1 - i * 0.16);
      const freq = 1.8 + i * 0.5;
      const speed = this.phase * (1 + i * 0.18);

      ctx.beginPath();
      for (let x = 0; x <= this.canvasW; x += 2) {
        const norm = x / this.canvasW;
        const envelope = Math.sin(Math.PI * norm);
        const y = centerY + Math.sin(norm * Math.PI * 2 * freq + speed) * amp * envelope;
        if (x === 0) {
          ctx.moveTo(x, y);
        } else {
          ctx.lineTo(x, y);
        }
      }
      ctx.strokeStyle = AppTheme.WAVE_COLORS[i];
      ctx.lineWidth = 2.4;
      ctx.globalAlpha = 0.8 - i * 0.13;
      ctx.stroke();
    }
    ctx.globalAlpha = 1;
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height(28)
      .onReady(() => {
        this.canvasW = this.ctx.width;
        this.canvasH = this.ctx.height;
        this.draw();
      })
  }
}
