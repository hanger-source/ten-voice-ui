import { analyze, audioAvailable, audioClear, audioReadInto, audioWrite, computeLevel, resetVad } from 'libtenrt.so';

/** 一帧的分析结果（复用同一个实例，避免每帧分配）。 */
export class FrameAnalysis {
  /** 0..1 的视觉音量。 */
  level: number = 0;
  /** 0 无 / 1 人声开始 / 2 人声结束。 */
  event: number = 0;
}

/**
 * native 音频分析的唯一入口。
 *
 * 采集侧 50 帧/秒，这里刻意做到零分配：
 * analyze 返回打包整数，FrameAnalysis 实例复用。
 */
export class TenNativeAudio {
  private static instance: TenNativeAudio | null = null;

  private failed: boolean = false;
  private reusable: FrameAnalysis = new FrameAnalysis();

  /** 每帧调用的总耗时（毫秒），用于观察 native 处理开销。 */
  private frameCount: number = 0;
  private totalCostMs: number = 0;

  static get(): TenNativeAudio {
    if (TenNativeAudio.instance === null) {
      TenNativeAudio.instance = new TenNativeAudio();
    }
    return TenNativeAudio.instance;
  }

  /** 带 VAD 的分析（有状态，只给采集侧）。返回值在下次调用前有效。 */
  analyzeFrame(pcm: ArrayBuffer): FrameAnalysis {
    const out: FrameAnalysis = this.reusable;
    if (this.failed) {
      out.level = 0;
      out.event = 0;
      return out;
    }
    const t0: number = Date.now();
    try {
      const packed: number = analyze(pcm);
      out.event = packed % 10;
      out.level = Math.floor(packed / 10) / 10000;
    } catch (err) {
      this.failed = true;
      out.level = 0;
      out.event = 0;
      console.error(`[TenNativeAudio] analyze failed: ${JSON.stringify(err)}`);
      return out;
    }
    this.totalCostMs += Date.now() - t0;
    this.frameCount++;
    if (this.frameCount % 250 === 0) {
      console.info(`[TenNativeAudio] frames=${this.frameCount} avgCost=${(this.totalCostMs / this.frameCount).toFixed(2)}ms`);
    }
    return out;
  }

  /** 纯能量（无状态，给播放侧算波形，不会污染采集侧 VAD）。 */
  computeLevel(pcm: ArrayBuffer): number {
    if (this.failed) {
      return 0;
    }
    try {
      return computeLevel(pcm);
    } catch (err) {
      this.failed = true;
      console.error(`[TenNativeAudio] computeLevel failed: ${JSON.stringify(err)}`);
      return 0;
    }
  }

  /** 把待播 PCM 写进 native 环形缓冲（纯内存操作，立即返回）。 */
  audioWrite(pcm: ArrayBuffer): number {
    if (this.failed) {
      return 0;
    }
    try {
      return audioWrite(pcm);
    } catch (err) {
      this.failed = true;
      console.error(`[TenNativeAudio] audioWrite failed: ${JSON.stringify(err)}`);
      return 0;
    }
  }

  /** 系统 writeData 回调里调用：把环形缓冲的数据填进系统 buffer。 */
  audioReadInto(buffer: ArrayBuffer): number {
    if (this.failed) {
      return 0;
    }
    try {
      return audioReadInto(buffer);
    } catch (err) {
      this.failed = true;
      return 0;
    }
  }

  audioAvailable(): number {
    if (this.failed) {
      return 0;
    }
    try {
      return audioAvailable();
    } catch (err) {
      return 0;
    }
  }

  /** 打断：清空还没播出去的音频。 */
  audioClear(): void {
    if (this.failed) {
      return;
    }
    try {
      audioClear();
    } catch (err) {
      this.failed = true;
    }
  }

  resetVadState(): void {
    if (this.failed) {
      return;
    }
    try {
      resetVad();
    } catch (err) {
      this.failed = true;
    }
  }
}
