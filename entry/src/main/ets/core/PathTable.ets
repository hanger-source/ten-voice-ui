import { TenMessage } from './TenMessage';

/** 命令结果状态。 */
export enum CommandStatus {
  DONE = 'done',
  FAILED = 'failed',
  CANCELLED = 'cancelled',
  NEED_CONFIRM = 'need_confirm'
}

/** 一条命令的结果，回传给发起方。 */
export class CommandResult {
  commandId: string;
  status: CommandStatus;
  summary: string;
  /** 附加数据（结构化结果，不进 TTS）。 */
  data: Record<string, Object>;

  constructor(commandId: string, status: CommandStatus, summary: string) {
    this.commandId = commandId;
    this.status = status;
    this.summary = summary;
    this.data = {};
  }
}

/** 路径公共信息，对齐 ten4j 的 PathBase。 */
export class PathBase {
  commandId: string;
  parentCommandId: string;
  commandName: string;
  /** 发出命令的扩展。 */
  sourceExtension: string;
  /** 超时时刻（毫秒时间戳）。 */
  expiredAt: number;

  constructor(commandId: string, parentCommandId: string, commandName: string,
    sourceExtension: string, expiredAt: number) {
    this.commandId = commandId;
    this.parentCommandId = parentCommandId;
    this.commandName = commandName;
    this.sourceExtension = sourceExtension;
    this.expiredAt = expiredAt;
  }
}

/**
 * 出向路径：我发出的、等结果的命令。
 * 对齐 ten4j 的 PathOut(commandId → CommandExecutionHandle)。
 */
export class PathOut {
  base: PathBase;
  /** 结果到达时的回调；一条命令只能被 resolve 一次。 */
  onResult: (result: CommandResult) => void;
  private resolved: boolean = false;

  constructor(base: PathBase, onResult: (result: CommandResult) => void) {
    this.base = base;
    this.onResult = onResult;
  }

  isResolved(): boolean {
    return this.resolved;
  }

  resolve(result: CommandResult): boolean {
    if (this.resolved) {
      return false;
    }
    this.resolved = true;
    this.onResult(result);
    return true;
  }
}

/**
 * 入向路径：我收到的、需要回结果的命令。
 * 对齐 ten4j 的 PathIn(commandId → 原始命令 + 来源连接)。
 */
export class PathIn {
  base: PathBase;
  originalMessage: TenMessage;
  /** 结果要回给谁（扩展名），由命令的 src 决定。 */
  replyTo: string;

  constructor(base: PathBase, originalMessage: TenMessage, replyTo: string) {
    this.base = base;
    this.originalMessage = originalMessage;
    this.replyTo = replyTo;
  }
}

/**
 * 路径表：命令与结果的配对。
 *
 * 完全对齐 ten4j 的做法——任务派发不是独立体系，而是发一条命令；
 * 表跟着扩展走（每个扩展持有自己的 PathTable），不是全局单例。
 */
export class PathTable {
  private pathOuts: Map<string, PathOut> = new Map<string, PathOut>();
  private inPaths: Map<string, PathIn> = new Map<string, PathIn>();
  /** 默认超时：任务可能跑很久，给 5 分钟。 */
  private timeoutMs: number;
  private ownerName: string;

  constructor(ownerName: string, timeoutMs: number = 5 * 60 * 1000) {
    this.ownerName = ownerName;
    this.timeoutMs = timeoutMs;
  }

  /** 发命令时登记：等这个 commandId 的结果。 */
  createOutPath(message: TenMessage, onResult: (result: CommandResult) => void): PathOut {
    const base: PathBase = new PathBase(
      message.commandId,
      message.parentCommandId,
      message.name,
      message.srcExtension,
      Date.now() + this.timeoutMs
    );
    const path: PathOut = new PathOut(base, onResult);
    this.pathOuts.set(base.commandId, path);
    console.info(`[PathTable:${this.ownerName}] out path ${base.commandId} ${base.commandName}`);
    return path;
  }

  /** 收到命令时登记：之后要按 commandId 回结果。 */
  createInPath(message: TenMessage): PathIn | null {
    if (message.commandId.length === 0) {
      console.warn(`[PathTable:${this.ownerName}] inbound command without commandId, ignored`);
      return null;
    }
    const base: PathBase = new PathBase(
      message.commandId,
      message.parentCommandId,
      message.name,
      message.srcExtension,
      Date.now() + this.timeoutMs
    );
    const path: PathIn = new PathIn(base, message, message.srcExtension);
    this.inPaths.set(base.commandId, path);
    console.info(`[PathTable:${this.ownerName}] in path ${base.commandId} from=${base.sourceExtension}`);
    return path;
  }

  /** 结果回来：按 commandId 找到出向路径并回调。 */
  resolve(result: CommandResult): boolean {
    const path: PathOut | undefined = this.pathOuts.get(result.commandId);
    if (path === undefined) {
      console.warn(`[PathTable:${this.ownerName}] no out path for ${result.commandId} (expired or unknown)`);
      return false;
    }
    this.pathOuts.delete(result.commandId);
    console.info(`[PathTable:${this.ownerName}] resolve ${result.commandId} status=${result.status}`);
    return path.resolve(result);
  }

  /** 完成一条入向命令后清理。 */
  closeInPath(commandId: string): void {
    this.inPaths.delete(commandId);
  }

  /** 清理超时的出向路径。 */
  expire(): void {
    const now: number = Date.now();
    const stale: Array<string> = [];
    this.pathOuts.forEach((path: PathOut, commandId: string) => {
      if (now > path.base.expiredAt && !path.isResolved()) {
        stale.push(commandId);
      }
    });
    for (const commandId of stale) {
      const path: PathOut | undefined = this.pathOuts.get(commandId);
      this.pathOuts.delete(commandId);
      if (path !== undefined) {
        console.warn(`[PathTable:${this.ownerName}] out path expired ${commandId}`);
        path.resolve(new CommandResult(commandId, CommandStatus.FAILED, '任务超时'));
      }
    }
    const staleIn: Array<string> = [];
    this.inPaths.forEach((path: PathIn, commandId: string) => {
      if (now > path.base.expiredAt) {
        staleIn.push(commandId);
      }
    });
    for (const commandId of staleIn) {
      this.inPaths.delete(commandId);
      console.warn(`[PathTable:${this.ownerName}] in path expired ${commandId}`);
    }
  }

  get pendingOutCount(): number {
    return this.pathOuts.size;
  }

  get pendingInCount(): number {
    return this.inPaths.size;
  }
}
