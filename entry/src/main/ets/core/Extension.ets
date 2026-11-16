import { TenEnv } from './TenEnv';
import { AudioFrameData, TenMessage } from './TenMessage';
import { PipelinePacket } from './PipelinePacket';

/**
 * 扩展点契约：对齐 ten4j 的 Extension（生命周期 + 三类消息回调）。
 * 扩展只通过 TenEnv 与外界交互，不知道别的扩展存在。
 */
export interface TenExtension {
  readonly name: string;

  onConfigure(env: TenEnv): void;
  onInit(env: TenEnv): void;
  onStart(env: TenEnv): void;
  onStop(env: TenEnv): void;
  onDeinit(env: TenEnv): void;

  onCmd(env: TenEnv, msg: TenMessage): void;
  onData(env: TenEnv, msg: TenMessage): void;
  onAudioFrame(env: TenEnv, frame: AudioFrameData): void;

  /** 数据面：上游 packet 同步推过来，不经过消息队列。 */
  onPacket(env: TenEnv, from: string, packet: PipelinePacket): void;
}

/** 基类只提供“有没有在运行”和配置读取，不替子类做路由判断。 */
export abstract class BaseExtension implements TenExtension {
  readonly name: string;
  protected properties: Record<string, Object>;
  protected running: boolean = false;

  constructor(name: string, properties: Record<string, Object>) {
    this.name = name;
    this.properties = properties;
  }

  onConfigure(env: TenEnv): void {
  }

  onInit(env: TenEnv): void {
  }

  onStart(env: TenEnv): void {
    this.running = true;
  }

  onStop(env: TenEnv): void {
    this.running = false;
  }

  onDeinit(env: TenEnv): void {
  }

  onCmd(env: TenEnv, msg: TenMessage): void {
  }

  onData(env: TenEnv, msg: TenMessage): void {
  }

  onAudioFrame(env: TenEnv, frame: AudioFrameData): void {
  }

  onPacket(env: TenEnv, from: string, packet: PipelinePacket): void {
  }

  isRunning(): boolean {
    return this.running;
  }

  protected getString(key: string, fallback: string): string {
    const value: Object | undefined = this.properties[key];
    return typeof value === 'string' ? value : fallback;
  }

  protected getNumber(key: string, fallback: number): number {
    const value: Object | undefined = this.properties[key];
    return typeof value === 'number' ? value : fallback;
  }

  protected getBoolean(key: string, fallback: boolean): boolean {
    const value: Object | undefined = this.properties[key];
    return typeof value === 'boolean' ? value : fallback;
  }
}
