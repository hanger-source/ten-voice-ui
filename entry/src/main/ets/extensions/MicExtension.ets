import { BaseExtension } from '../core/Extension';
import { PacketKind, PipelinePacket } from '../core/PipelinePacket';
import { TenEnv } from '../core/TenEnv';
import { TenMessage } from '../core/TenMessage';
import { AudioCapture } from '../service/AudioCapture';
import { FrameAnalysis, TenNativeAudio } from '../service/TenNativeAudio';

/** 采集侧的实时音量回调（0..1），供 UI 波形使用。 */
export type LevelHandler = (level: number) => void;

/** 能量级"人声开始"回调：比 ASR 出字更快，用于最先一级的打断判决。 */
export type SpeechStartHandler = () => void;

/**
 * 麦克风节点：图的数据入口。
 *
 * 采集帧在这里经过 native 分析（能量 + 端点），再作为 AUDIO packet 推进图。
 * Packet 实例复用，音频缓冲按帧拷贝一次（采集器会复用底层缓冲）。
 */
export class MicExtension extends BaseExtension {
  private capture: AudioCapture = new AudioCapture();
  private groupSeq: number = 0;
  private onLevel: LevelHandler;
  private onSpeechStart: SpeechStartHandler;
  private native: TenNativeAudio = TenNativeAudio.get();
  private muted: boolean = true;
  private startTask: Promise<boolean> | null = null;
  private env: TenEnv | null = null;

  /** 复用的 packet：数据面是同步 push，下游处理完才返回，因此安全。 */
  private reusablePacket: PipelinePacket = new PipelinePacket(PacketKind.AUDIO, 'mic', 0);

  constructor(name: string, properties: Record<string, Object>, onLevel: LevelHandler,
    onSpeechStart: SpeechStartHandler) {
    super(name, properties);
    this.onLevel = onLevel;
    this.onSpeechStart = onSpeechStart;
  }

  onStart(env: TenEnv): void {
    super.onStart(env);
    this.env = env;
    console.info('[Mic] ready, capture closed until enabled');
  }

  private startCapture(): Promise<boolean> {
    return this.capture.start((pcm: ArrayBuffer) => {
      const env: TenEnv | null = this.env;
      if (this.muted || !this.running || env === null) {
        // 停止采集完成前到达的尾帧也不能进入识别。
        this.onLevel(0);
        return;
      }
      // 能量与端点判决在 native 里算（零分配），主线程只接收结果
      const analysis: FrameAnalysis = this.native.analyzeFrame(pcm);
      this.onLevel(analysis.level);
      if (analysis.event === 1) {
        this.onSpeechStart();
      }

      // 复用 packet 实例，只换音频缓冲
      this.groupSeq++;
      this.reusablePacket.groupId = 'mic';
      this.reusablePacket.sequence = this.groupSeq;
      this.reusablePacket.audio = pcm.slice(0);
      this.reusablePacket.endOfGroup = false;
      env.emitPacket(this.reusablePacket);
    });
  }

  onStop(env: TenEnv): void {
    super.onStop(env);
    this.env = null;
    this.muted = true;
    this.onLevel(0);
    if (this.startTask !== null) {
      this.startTask.then(() => this.capture.stop());
    }
  }

  isMuted(): boolean {
    return this.muted;
  }

  async setMuted(muted: boolean): Promise<void> {
    if (!this.running) {
      throw new Error('Microphone node has not started');
    }
    if (muted) {
      this.muted = true;
      this.onLevel(0);
    }
    if (this.startTask === null && !muted) {
      this.startTask = this.startCapture();
    }
    if (this.startTask === null) {
      console.info('[Mic] muted=true, capture remains closed');
      return;
    }
    const started: boolean = await this.startTask;
    console.info(`[Mic] capture started=${started}`);
    if (!started) {
      this.startTask = null;
      throw new Error('Microphone capture did not start');
    }
    if (!this.running) {
      throw new Error('Microphone node has stopped');
    }
    if (muted) {
      await this.capture.pause();
    } else {
      await this.capture.resume();
      this.muted = false;
    }
    console.info(`[Mic] muted=${muted}`);
  }

  /** 采集节点不消费上行数据。 */
  onPacket(env: TenEnv, from: string, packet: PipelinePacket): void {
  }

  onCmd(env: TenEnv, msg: TenMessage): void {
  }
}
