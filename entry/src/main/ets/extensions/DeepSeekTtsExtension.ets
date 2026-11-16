import { BaseExtension } from '../core/Extension';
import { InterruptionState } from '../core/InterruptionState';
import { PacketKind, PipelinePacket, StreamGroup } from '../core/PipelinePacket';
import { StreamPipeline } from '../core/StreamPipeline';
import { TenEnv } from '../core/TenEnv';
import { TenMessage } from '../core/TenMessage';
import { DeepSeekConfig } from '../service/DeepSeekConfig';
import { DeepSeekTts, DeepSeekTtsHandle } from '../service/DeepSeekTts';
import { TtsExtensionLike } from '../core/TtsExtensionLike';

/** 一个文本块 → 一段音频：DeepSeek TTS 的合成单元。 */
class DeepSeekTtsGroup implements StreamGroup {
  readonly id: string;

  private text: string;
  private voiceId: string;
  private handle: DeepSeekTtsHandle | null = null;

  constructor(id: string, text: string, voiceId: string) {
    this.id = id;
    this.text = text;
    this.voiceId = voiceId;
  }

  /** 网络合成有 RTT，但组之间是串行的（系统播放需要顺序），预热没有收益。 */
  warmup(): void {
  }

  start(sink: (packet: PipelinePacket) => void, onDone: () => void, onError: (reason: string) => void): void {
    let sequence: number = 0;
    let ended: boolean = false;
    const endOnce = (): void => {
      if (ended) {
        return;
      }
      ended = true;
      sink(PipelinePacket.audio(this.id, sequence, new ArrayBuffer(0), true));
      onDone();
    };

    this.handle = DeepSeekTts.synthesize(
      this.text,
      this.voiceId,
      (pcm: ArrayBuffer) => {
        sink(PipelinePacket.audio(this.id, sequence, pcm, false));
        sequence++;
      },
      () => {
        endOnce();
      },
      (reason: string) => {
        onError(reason);
      }
    );
  }

  cancel(): void {
    if (this.handle !== null) {
      this.handle.abort();
      this.handle = null;
    }
  }
}

/**
 * DeepSeek 云端 TTS 扩展：消费 TEXT packet，产出 AUDIO packet。
 *
 * 和系统 TTS 相比：音质更好、音色固定（stella/tide）、需要网络。
 * 输出 24kHz PCM，播放器按 24k 渲染。
 */
export class DeepSeekTtsExtension extends BaseExtension implements TtsExtensionLike {
  private pipeline: StreamPipeline | null = null;
  private groupSeq: number = 0;
  private interruption: InterruptionState;
  private lastSpokenText: string = '';

  constructor(name: string, properties: Record<string, Object>, interruption: InterruptionState) {
    super(name, properties);
    this.interruption = interruption;
  }

  onStart(env: TenEnv): void {
    super.onStart(env);
    this.pipeline = new StreamPipeline('tts', (packet: PipelinePacket) => {
      env.emitPacket(packet);
    }, this.interruption);
    console.info(`[DeepSeekTTS] extension started voice=${this.voiceId()}`);
  }

  onStop(env: TenEnv): void {
    super.onStop(env);
    if (this.pipeline !== null) {
      this.pipeline.dispose();
    }
  }

  /** 数据面：文本 packet 到达就排队合成。 */
  onPacket(env: TenEnv, from: string, packet: PipelinePacket): void {
    if (packet.kind !== PacketKind.TEXT || packet.text.length === 0) {
      return;
    }
    if (this.pipeline === null) {
      return;
    }
    this.groupSeq++;
    this.lastSpokenText = packet.text;
    this.pipeline.submit(new DeepSeekTtsGroup(`dtts-${this.groupSeq}`, packet.text, this.voiceId()));
  }

  isBusy(): boolean {
    return this.pipeline !== null && this.pipeline.isBusy;
  }

  /** 记下正在合成的文本，供回声判定使用。 */
  getSpokenText(): string {
    return this.lastSpokenText;
  }

  /** 打断清理（同步调用）：丢弃排队组并终止在途请求。 */
  interruptNow(): void {
    if (this.pipeline !== null) {
      this.pipeline.dispose();
    }
  }

  onCmd(env: TenEnv, msg: TenMessage): void {
    if (msg.name !== 'flush') {
      return;
    }
    this.interruptNow();
    env.sendMessage(TenMessage.flush(this.name));
  }

  private voiceId(): string {
    return this.getString('voice_id', DeepSeekConfig.TTS_VOICE);
  }
}
