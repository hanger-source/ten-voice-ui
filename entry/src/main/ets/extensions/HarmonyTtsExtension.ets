import { BaseExtension } from '../core/Extension';
import { InterruptionState } from '../core/InterruptionState';
import { PacketKind, PipelinePacket, StreamGroup } from '../core/PipelinePacket';
import { StreamPipeline } from '../core/StreamPipeline';
import { TenEnv } from '../core/TenEnv';
import { TenMessage } from '../core/TenMessage';
import { TtsExtensionLike } from '../core/TtsExtensionLike';
import { HarmonyTts } from '../service/HarmonyTts';

/** 一个文本块 → 一段音频：系统 TTS 的流式合成单元。 */
class TtsGroup implements StreamGroup {
  readonly id: string;

  private text: string;
  private tts: HarmonyTts;

  constructor(id: string, text: string, tts: HarmonyTts) {
    this.id = id;
    this.text = text;
    this.tts = tts;
  }

  /** 系统引擎一次只处理一个请求，无法并发预热；但本地合成没有网络 RTT。 */
  warmup(): void {
  }

  start(sink: (packet: PipelinePacket) => void, onDone: () => void, onError: (reason: string) => void): void {
    let sequence: number = 0;
    this.tts.speak(
      this.text,
      (pcm: ArrayBuffer) => {
        sink(PipelinePacket.audio(this.id, sequence, pcm, false));
        sequence++;
      },
      () => {
        // 补一个结束标记，让下游知道这段音频完了
        sink(PipelinePacket.audio(this.id, sequence, new ArrayBuffer(0), true));
        onDone();
      },
      (reason: string) => {
        onError(reason);
      }
    );
  }

  cancel(): void {
    this.tts.stop();
  }
}

/**
 * 鸿蒙系统 TTS 扩展：消费 TEXT packet，产出 AUDIO packet。
 * 用系统离线合成，不经过网络。
 */
export class HarmonyTtsExtension extends BaseExtension implements TtsExtensionLike {
  private tts: HarmonyTts = new HarmonyTts();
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
    this.tts.init(this.getString('language', 'zh-CN'));
    console.info('[HarmonyTTS] extension started');
  }

  onStop(env: TenEnv): void {
    super.onStop(env);
    if (this.pipeline !== null) {
      this.pipeline.dispose();
    }
    this.tts.shutdown();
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
    this.pipeline.submit(new TtsGroup(`tts-${this.groupSeq}`, packet.text, this.tts));
  }

  isBusy(): boolean {
    return this.pipeline !== null && this.pipeline.isBusy;
  }

  /** 记下正在合成的文本，供回声判定使用。 */
  noteSpokenText(text: string): void {
    this.lastSpokenText = text;
  }

  getSpokenText(): string {
    return this.lastSpokenText;
  }

  /** 打断清理（同步调用，不经消息）。 */
  interruptNow(): void {
    if (this.pipeline !== null) {
      this.pipeline.dispose();
    }
    this.tts.stop();
  }

  onCmd(env: TenEnv, msg: TenMessage): void {
    if (msg.name !== 'flush') {
      return;
    }
    this.interruptNow();
    env.sendMessage(TenMessage.flush(this.name));
  }
}
