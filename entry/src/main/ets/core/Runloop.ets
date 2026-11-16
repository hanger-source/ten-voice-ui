/**
 * Runloop：对齐 ten4j 的 `ten_runloop` 语义——逻辑单线程、任务保序、线程亲和。
 *
 * ArkTS 没有虚拟线程，但这里保留了它真正重要的两个性质：
 * 1. 同一个 Runloop 上的任务严格串行，顺序等于提交顺序；
 * 2. 任何组件只能在“自己的 Runloop”里改自己的状态，跨组件交互一律 postTask。
 *
 * 真正耗时的 I/O 交给系统异步能力（HTTP 流、AudioCapturer 回调），
 * 因此不需要 ten4j 里用虚拟线程卸载阻塞的那一层。
 */
let activeRunloop: Runloop | null = null;

export class Runloop {
  readonly name: string;

  private queue: Array<() => void> = [];
  private scheduled: boolean = false;
  private disposed: boolean = false;
  private readonly budgetMs: number = 8;

  constructor(name: string) {
    this.name = name;
  }

  get pending(): number {
    return this.queue.length;
  }

  postTask(task: () => void): void {
    if (this.disposed) {
      console.warn(`[Runloop:${this.name}] disposed, task dropped`);
      return;
    }
    this.queue.push(task);
    this.schedule();
  }

  postDelayed(task: () => void, delayMs: number): void {
    setTimeout(() => {
      this.postTask(task);
    }, delayMs);
  }

  isCurrentThread(): boolean {
    return activeRunloop === this;
  }

  shutdown(): void {
    this.disposed = true;
    this.queue.length = 0;
  }

  private currentTask: (() => void) | null = null;

  private schedule(): void {
    if (this.scheduled) {
      return;
    }
    this.scheduled = true;
    setTimeout(() => {
      this.scheduled = false;
      this.drain();
    }, 0);
  }

  private drain(): void {
    const start: number = Date.now();
    while (this.queue.length > 0) {
      const task: (() => void) | undefined = this.queue.shift();
      if (task === undefined) {
        break;
      }
      this.currentTask = task;
      activeRunloop = this;
      try {
        task();
      } catch (err) {
        console.error(`[Runloop:${this.name}] task failed: ${JSON.stringify(err)}`);
      } finally {
        activeRunloop = null;
        this.currentTask = null;
      }
      // 单轮不超过预算，避免长任务把 UI 帧挤掉
      if (Date.now() - start > this.budgetMs) {
        break;
      }
    }
    if (this.queue.length > 0) {
      this.schedule();
    }
  }
}
