import { InterruptionState } from './InterruptionState';
import { PipelinePacket, StreamGroup } from './PipelinePacket';

/** 管道消费者：所有 packet 按序同步 push 到这里。 */
export type PacketSink = (packet: PipelinePacket) => void;

class QueuedGroup {
  group: StreamGroup;
  generation: number;

  constructor(group: StreamGroup, generation: number) {
    this.group = group;
    this.generation = generation;
  }
}

/**
 * StreamPipeline：对齐 ten4j 的 `Flowable<Flowable<PipelinePacket>> + concatMap`。
 *
 * 三个性质：
 * 1. 并发生产：submit 时对每个组 warmup()，请求立刻上路；
 * 2. 顺序消费：同一时刻只 start() 一个组，组内 packet 直接 push 给 sink；
 * 3. 零调度：push 是同步调用栈，不 new 消息、不进队列、不 postTask。
 *
 * 打断靠 dispose()：同步取消当前组（abort 底层请求）、丢弃排队组，
 * 代次同时递增，用于丢弃 abort 之后迟到的回调。
 */
export class StreamPipeline {
  private readonly name: string;
  private readonly sink: PacketSink;
  private readonly interruption: InterruptionState;

  private queue: Array<QueuedGroup> = [];
  private active: QueuedGroup | null = null;
  private disposed: boolean = false;

  private droppedGroups: number = 0;
  private completedGroups: number = 0;
  private pushedPackets: number = 0;

  constructor(name: string, sink: PacketSink, interruption: InterruptionState) {
    this.name = name;
    this.sink = sink;
    this.interruption = interruption;
  }

  get pending(): number {
    return this.queue.length;
  }

  get dropped(): number {
    return this.droppedGroups;
  }

  get completed(): number {
    return this.completedGroups;
  }

  get packets(): number {
    return this.pushedPackets;
  }

  /** 是否还有组在执行或排队（用于判断 AI 是否正在输出）。 */
  get isBusy(): boolean {
    return this.active !== null || this.queue.length > 0;
  }

  /** 提交一个组：立刻 warmup（并发），消费时机由 pump 串行控制。 */
  submit(group: StreamGroup): void {
    if (this.disposed) {
      return;
    }
    this.queue.push(new QueuedGroup(group, this.interruption.currentGeneration()));
    group.warmup();
    this.pump();
  }

  /** 打断：同步切断当前组 + 丢弃排队组。不依赖任何后续数据到达。 */
  dispose(): void {
    const droppedQueued: number = this.queue.length;
    this.queue.length = 0;
    this.droppedGroups += droppedQueued;
    if (this.active !== null) {
      const activeGroup: StreamGroup = this.active.group;
      this.active = null;
      activeGroup.cancel();
      this.droppedGroups++;
    }
    console.info(`[Pipeline:${this.name}] disposed queued=${droppedQueued}`);
  }

  private pump(): void {
    if (this.active !== null || this.queue.length === 0) {
      return;
    }
    const queued: QueuedGroup | undefined = this.queue.shift();
    if (queued === undefined) {
      return;
    }
    // 排队期间已被打断的组：从未执行，直接丢弃
    if (this.interruption.isStale(queued.generation)) {
      this.droppedGroups++;
      this.pump();
      return;
    }

    this.active = queued;
    queued.group.start(
      (packet: PipelinePacket) => {
        if (this.interruption.isStale(queued.generation)) {
          return;
        }
        this.pushedPackets++;
        this.sink(packet);
      },
      () => {
        this.completedGroups++;
        this.active = null;
        this.pump();
      },
      (reason: string) => {
        console.error(`[Pipeline:${this.name}] group ${queued.group.id} error: ${reason}`);
        this.active = null;
        this.pump();
      }
    );
  }
}
