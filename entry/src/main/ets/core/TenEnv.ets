import { Runloop } from './Runloop';
import { PipelinePacket } from './PipelinePacket';
import { TenMessage } from './TenMessage';

/**
 * 出站消息的唯一出口。由 GraphRuntime 注入，TenEnv 因此不依赖图实现，
 * 与 ten4j 中 TenEnvProxy 只持有一个 submitter 的做法一致。
 */
export type MessageSender = (msg: TenMessage) => void;
export type PacketSender = (from: string, packet: PipelinePacket) => void;

/**
 * 扩展的运行环境：线程亲和 + 出站通道。
 * 组件只能通过它改自己的状态、发自己的消息，拿不到别人的 Runloop。
 */
export class TenEnv {
  readonly extensionName: string;
  readonly runloop: Runloop;
  private readonly sender: MessageSender;
  private readonly packetSender: PacketSender;

  constructor(extensionName: string, runloop: Runloop, sender: MessageSender, packetSender: PacketSender) {
    this.extensionName = extensionName;
    this.runloop = runloop;
    this.sender = sender;
    this.packetSender = packetSender;
  }

  postTask(task: () => void): void {
    this.runloop.postTask(task);
  }

  postDelayed(task: () => void, delayMs: number): void {
    this.runloop.postDelayed(task, delayMs);
  }

  isCurrentThread(): boolean {
    return this.runloop.isCurrentThread();
  }

  /**
   * 数据面出口：同步交给图并直接调用下游 onPacket。
   * 不 postTask、不 new 消息——高频帧走这里。
   */
  emitPacket(packet: PipelinePacket): void {
    this.packetSender(this.extensionName, packet);
  }

  /** 控制面：出站消息回到自己的 Runloop 再交给图，保证顺序与线程亲和。 */
  sendMessage(msg: TenMessage): void {
    this.runloop.postTask(() => {
      this.sender(msg);
    });
  }
}
