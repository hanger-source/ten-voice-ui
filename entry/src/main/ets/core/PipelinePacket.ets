/**
 * PipelinePacket：唯一的数据单元。对齐 ten4j 的 `PipelinePacket<OutputBlock>`。
 *
 * 文本块、音频帧走同一条管道，因此"一个文本块的文本"和"它对应的音频"
 * 天然成组、按序到达——不需要靠时间戳去猜谁先谁后。
 */
export enum PacketKind {
  TEXT = 'TEXT',
  AUDIO = 'AUDIO'
}

export class PipelinePacket {
  kind: PacketKind;
  /** 一个文本块 = 一个流组 id，组内的 packet 共享它。 */
  groupId: string;
  /** 组内序号，0 起。 */
  sequence: number;
  text: string;
  audio: ArrayBuffer | null;
  /** 该组的最后一个 packet。 */
  endOfGroup: boolean;

  constructor(kind: PacketKind, groupId: string, sequence: number) {
    this.kind = kind;
    this.groupId = groupId;
    this.sequence = sequence;
    this.text = '';
    this.audio = null;
    this.endOfGroup = false;
  }

  static text(groupId: string, sequence: number, text: string, endOfGroup: boolean): PipelinePacket {
    const packet: PipelinePacket = new PipelinePacket(PacketKind.TEXT, groupId, sequence);
    packet.text = text;
    packet.endOfGroup = endOfGroup;
    return packet;
  }

  static audio(groupId: string, sequence: number, pcm: ArrayBuffer, endOfGroup: boolean): PipelinePacket {
    const packet: PipelinePacket = new PipelinePacket(PacketKind.AUDIO, groupId, sequence);
    packet.audio = pcm;
    packet.endOfGroup = endOfGroup;
    return packet;
  }
}

/**
 * 流组：一个文本块对应的完整处理单元。
 *
 * 两个时机必须分开：
 * - warmup()：提交时调用，只发起底层请求（并发），不产出数据；
 * - start()：轮到它时调用，把已经/正在到达的数据按序 push 出来。
 *
 * 这就是"并发生产、顺序消费"——没有 warmup，TTS 会变成一句一句串行请求。
 */
export interface StreamGroup {
  readonly id: string;

  warmup(): void;

  start(sink: (packet: PipelinePacket) => void, onDone: () => void, onError: (reason: string) => void): void;

  cancel(): void;
}
