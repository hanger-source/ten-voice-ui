import { BaseExtension } from '../core/Extension';
import { PacketKind, PipelinePacket } from '../core/PipelinePacket';
import { TenEnv } from '../core/TenEnv';
import { TenMessage } from '../core/TenMessage';
import { HarmonyAsr } from '../service/HarmonyAsr';

/** 用户开口时的回调：由 AppRuntime 注入，用于"开口即打断"。 */
export type SpeechDetectedHandler = (text: string) => void;

/**
 * ASR 扩展：图的音频出口 + 文本入口。
 *
 * 数据面：接收上游「音频输入扩展」推来的 AUDIO packet → writeAudio。
 * 控制面：识别最终结果作为 user_text 消息发给 LLM。
 * 打断判决：中间结果一到就通知 AppRuntime 切断当前回答
 * （对应 ten4j 的 InterruptDetectorExtension 角色，但判决源是系统 ASR 的蹦字）。
 */
export class HarmonyAsrExtension extends BaseExtension {
  private asr: HarmonyAsr = new HarmonyAsr();
  private onSpeechDetected: SpeechDetectedHandler;
  private frameCount: number = 0;
  private muted: boolean = true;

  constructor(name: string, properties: Record<string, Object>, onSpeechDetected: SpeechDetectedHandler) {
    super(name, properties);
    this.onSpeechDetected = onSpeechDetected;
  }

  onStart(env: TenEnv): void {
    super.onStart(env);
    this.asr.init(
      (partial: string) => {
        if (this.muted) {
          return;
        }
        // 中间结果 = 用户正在说话 → 立刻切断 AI，不等这句话说完
        this.onSpeechDetected(partial);
        // 同时把临时文本推给 UI，让用户气泡也是流式的
        const partialMsg: TenMessage = TenMessage.textData(this.name, partial, false);
        partialMsg.name = 'user_partial';
        partialMsg.withProperty('role', 'user');
        env.sendMessage(partialMsg);
      },
      (finalText: string) => {
        if (this.muted) {
          return;
        }
        console.info(`[HarmonyASR] final: ${finalText}`);
        const msg: TenMessage = TenMessage.textData(this.name, finalText, true);
        msg.name = 'user_text';
        msg.withProperty('role', 'user');
        env.sendMessage(msg);
      },
      (reason: string) => {
        console.error(`[HarmonyASR] error: ${reason}`);
      }
    ).then((ok: boolean) => {
      if (ok && !this.muted) {
        this.asr.startSession();
      }
    });
  }

  onStop(env: TenEnv): void {
    super.onStop(env);
    this.asr.shutdown();
  }

  setMuted(muted: boolean): void {
    this.muted = muted;
    if (muted) {
      this.asr.pauseSession();
    } else {
      this.asr.resumeSession();
    }
    console.info(`[HarmonyASR] muted=${muted}`);
  }

  /** 数据面：图里流下来的音频帧喂给引擎。 */
  onPacket(env: TenEnv, from: string, packet: PipelinePacket): void {
    if (this.muted || packet.kind !== PacketKind.AUDIO || packet.audio === null || packet.audio.byteLength === 0) {
      return;
    }
    this.frameCount++;
    if (this.frameCount <= 3) {
      console.info(`[HarmonyASR] frame ${this.frameCount} bytes=${packet.audio.byteLength} from=${from}`);
    }
    this.asr.writeAudio(new Uint8Array(packet.audio));
  }
}
