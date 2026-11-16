import { BaseExtension } from '../core/Extension';
import { PacketKind, PipelinePacket } from '../core/PipelinePacket';
import { TenEnv } from '../core/TenEnv';
import { TenMessage } from '../core/TenMessage';
import { AudioPlayer } from '../service/AudioPlayer';
import { TenNativeAudio } from '../service/TenNativeAudio';

/** 图 → UI 的唯一出口。 */
export type UiSink = (role: string, text: string, isFinal: boolean) => void;

/**
 * 图与 UI / 扬声器的桥。
 * 数据面：TEXT packet 显示、AUDIO packet 播放；控制面：user_text、flush。
 */
export class UiBridgeExtension extends BaseExtension {
  private sink: UiSink | null = null;
  private player: AudioPlayer | null = null;
  private onAiLevel: ((level: number) => void) | null = null;
  private native: TenNativeAudio = TenNativeAudio.get();

  constructor(name: string, properties: Record<string, Object>) {
    super(name, properties);
  }

  setSink(sink: UiSink): void {
    this.sink = sink;
  }

  setPlayer(player: AudioPlayer): void {
    this.player = player;
  }

  setAiLevelHandler(handler: (level: number) => void): void {
    this.onAiLevel = handler;
  }

  /** 数据面：同步接收文本块与音频块。 */
  onPacket(env: TenEnv, from: string, packet: PipelinePacket): void {
    if (packet.kind === PacketKind.TEXT) {
      if (this.sink !== null) {
        this.sink('assistant', packet.text, packet.endOfGroup);
      }
      return;
    }
    if (packet.kind === PacketKind.AUDIO) {
      if (packet.audio !== null && packet.audio.byteLength > 0) {
        if (this.onAiLevel !== null) {
          this.onAiLevel(this.native.computeLevel(packet.audio));
        }
        if (this.player !== null) {
          this.player.play(packet.audio);
        }
        // 音频是"AI 正在说话"的真实信号，UI 的打断按钮跟它走
        if (this.sink !== null) {
          this.sink('audio', '', false);
        }
      }
      if (packet.endOfGroup && this.sink !== null) {
        this.sink('audio_end', '', true);
      }
    }
  }

  /** 控制面文本：用户的识别结果需要显示成用户气泡。 */
  onData(env: TenEnv, msg: TenMessage): void {
    const role: string = msg.getString('role');
    const text: string = msg.getString('text');
    if (text.length === 0 || this.sink === null) {
      return;
    }
    if (role === 'user') {
      this.sink(msg.getBoolean('is_final') ? 'user' : 'user_partial', text, msg.getBoolean('is_final'));
    } else if (role === 'system') {
      this.sink('system', text, true);
    } else {
      this.sink('assistant', text, true);
    }
  }

  onCmd(env: TenEnv, msg: TenMessage): void {
    if (msg.name !== 'flush') {
      return;
    }
    // 打断的 UI 反馈与状态失效由 AppRuntime 同步完成，这里只清扬声器
    if (this.player !== null) {
      this.player.interrupt();
    }
  }

  /** UI 注入用户文本（控制面）。 */
  sendUserText(env: TenEnv, text: string): void {
    const msg: TenMessage = TenMessage.textData(this.name, text, true);
    msg.name = 'user_text';
    msg.withProperty('role', 'user');
    env.sendMessage(msg);
  }

  sendFlush(env: TenEnv): void {
    env.sendMessage(TenMessage.flush(this.name));
  }
}
