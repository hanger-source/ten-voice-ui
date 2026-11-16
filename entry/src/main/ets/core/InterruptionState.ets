/**
 * 打断状态：对齐 ten4j 的 InterruptionStateProvider。
 *
 * ten4j 里打断靠一个共享的 AtomicBoolean + 管道上的 takeWhile 立即生效，
 * 而不是"发一条 flush 消息等它走完图"。这里的 generation 是同一件事：
 * 打断一次就换一代，任何旧代次的流在下一个 item 处立刻失效，
 * 不需要等 flush 传播到它。
 */
/** 能被主动打断的资源（HTTP 句柄、当前流组、扬声器缓冲）。 */
export interface Interruptible {
  handleInterrupt(): void;
}

export class InterruptionState {
  private generation: number = 0;
  private interrupted: boolean = false;
  private active: Array<Interruptible> = [];

  /**
   * 打断 = 主动切断，不是通知。
   *
   * 遍历当前所有"正在等待异步结果"的资源，同步调用它们的 handleInterrupt()：
   * HTTP abort、流组 cancel、扬声器 flush。这一步不依赖任何后续数据到达。
   *
   * 代次递增用于兜底：abort 之后仍可能有迟到的回调，用 isStale() 丢弃。
   */
  interrupt(): number {
    this.interrupted = true;
    this.generation += 1;
    const snapshot: Array<Interruptible> = this.active.slice();
    this.active.length = 0;
    for (const item of snapshot) {
      try {
        item.handleInterrupt();
      } catch (err) {
        console.warn(`[InterruptionState] handleInterrupt failed: ${JSON.stringify(err)}`);
      }
    }
    return this.generation;
  }

  /** 注册"正在等待"的资源；结束时必须注销。 */
  register(item: Interruptible): void {
    if (!this.active.includes(item)) {
      this.active.push(item);
    }
  }

  unregister(item: Interruptible): void {
    const index: number = this.active.indexOf(item);
    if (index >= 0) {
      this.active.splice(index, 1);
    }
  }

  get activeCount(): number {
    return this.active.length;
  }

  /** 新回合开始时复位；代次不回退。 */
  resume(): void {
    this.interrupted = false;
  }

  isInterrupted(): boolean {
    return this.interrupted;
  }

  currentGeneration(): number {
    return this.generation;
  }

  /** 流组启动时记住自己的代次，emit 前用它判断是否已被打断。 */
  isStale(generation: number): boolean {
    return generation !== this.generation;
  }
}
