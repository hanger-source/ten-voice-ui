/**
 * 消息模型：对齐 ten4j 的 Message（type + name + src/dest + properties）。
 * 只保留图内路由真正需要的字段，不携带 UI 状态。
 */
export enum TenMsgType {
  CMD = 'CMD',
  /** 命令结果：和发起命令的 commandId 配对（对齐 ten4j 的 CommandResult）。 */
  CMD_RESULT = 'CMD_RESULT',
  DATA = 'DATA',
  AUDIO_FRAME = 'AUDIO_FRAME'
}

export class TenMessage {
  id: string;
  type: TenMsgType;
  name: string;
  srcExtension: string;
  destExtensions: Array<string>;
  properties: Record<string, Object>;
  timestamp: number;
  /** 命令标识：CMD 发出时生成，CMD_RESULT 回传时带回（PathTable 的 key）。 */
  commandId: string;
  /** 父命令标识：任务拆成多个子命令时指向父任务。 */
  parentCommandId: string;
  /** 仅 AUDIO_FRAME 使用。 */
  audioFrame: AudioFrameData | null;

  constructor(type: TenMsgType, name: string, srcExtension: string) {
    this.id = `msg-${Date.now()}-${Math.floor(Math.random() * 100000)}`;
    this.type = type;
    this.name = name;
    this.srcExtension = srcExtension;
    this.destExtensions = [];
    this.properties = {};
    this.timestamp = Date.now();
    this.commandId = '';
    this.parentCommandId = '';
    this.audioFrame = null;
  }

  /** 发一条命令：生成 commandId 并带上父任务标识。 */
  static command(src: string, name: string, parentCommandId: string): TenMessage {
    const msg: TenMessage = new TenMessage(TenMsgType.CMD, name, src);
    msg.commandId = `cmd-${Date.now()}-${Math.floor(Math.random() * 100000)}`;
    msg.parentCommandId = parentCommandId;
    return msg;
  }

  /** 回一条命令结果：commandId 必须和发起时一致。 */
  static commandResult(src: string, commandId: string, status: string, summary: string): TenMessage {
    const msg: TenMessage = new TenMessage(TenMsgType.CMD_RESULT, 'command_result', src);
    msg.commandId = commandId;
    msg.withProperty('status', status);
    msg.withProperty('summary', summary);
    return msg;
  }

  withProperty(key: string, value: Object): TenMessage {
    this.properties[key] = value;
    return this;
  }

  getString(key: string): string {
    const value: Object | undefined = this.properties[key];
    return typeof value === 'string' ? value : '';
  }

  getBoolean(key: string): boolean {
    const value: Object | undefined = this.properties[key];
    return typeof value === 'boolean' ? value : false;
  }

  static textData(src: string, text: string, isFinal: boolean): TenMessage {
    const msg: TenMessage = new TenMessage(TenMsgType.DATA, 'text_data', src);
    msg.withProperty('text', text);
    msg.withProperty('is_final', isFinal);
    return msg;
  }

  static flush(src: string): TenMessage {
    const msg: TenMessage = new TenMessage(TenMsgType.CMD, 'flush', src);
    msg.withProperty('reason', 'client');
    return msg;
  }

  static userJoined(src: string): TenMessage {
    return new TenMessage(TenMsgType.CMD, 'on_user_joined', src);
  }
}

/** 一帧 PCM。采样参数跟着帧走，避免下游猜。 */
export class AudioFrameData {
  samples: Uint8Array;
  sampleRate: number;
  channels: number;
  bytesPerSample: number;

  constructor(samples: Uint8Array, sampleRate: number, channels: number, bytesPerSample: number) {
    this.samples = samples;
    this.sampleRate = sampleRate;
    this.channels = channels;
    this.bytesPerSample = bytesPerSample;
  }
}
