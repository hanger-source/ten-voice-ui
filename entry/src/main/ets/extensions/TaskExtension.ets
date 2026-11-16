import { BaseExtension } from '../core/Extension';
import { AppRuntime } from '../runtime/AppRuntime';
import { CommandResult, CommandStatus, PathTable } from '../core/PathTable';
import { PacketKind, PipelinePacket } from '../core/PipelinePacket';
import { TenEnv } from '../core/TenEnv';
import { TenMessage, TenMsgType } from '../core/TenMessage';

/** 任务状态上报（给 UI）。 */
export type TaskReporter = (taskId: string, status: string, summary: string) => void;

/**
 * 任务节点：主图和后台 Agent 之间的派发口。
 *
 * 它本身不执行任务，只做三件事：
 *   1. 收到 LLM 派发的 task_request → 登记 PathOut → 转发给 agent
 *   2. 收到 agent 的 command_result → 按 commandId 配对 → 回调
 *   3. 把状态报给 UI
 */
export class TaskExtension extends BaseExtension {
  private pathTable: PathTable;
  private reporter: TaskReporter | null = null;
  private envRef: TenEnv | null = null;
  private agentName: string;


  constructor(name: string, properties: Record<string, Object>, agentName: string) {
    super(name, properties);
    this.pathTable = new PathTable(name);
    this.agentName = agentName;
  }

  setReporter(reporter: TaskReporter): void {
    this.reporter = reporter;
  }

  onStart(env: TenEnv): void {
    super.onStart(env);
    this.envRef = env;
    console.info(`[Task] extension started, routes to ${this.agentName}`);
  }

  onStop(env: TenEnv): void {
    super.onStop(env);
  }

  onCmd(env: TenEnv, msg: TenMessage): void {
    if (msg.name === 'task_request') {
      this.dispatch(env, msg);
      return;
    }
    if (msg.type === TenMsgType.CMD_RESULT) {
      this.onResult(msg);
    }
  }

  /** 派发：登记 PathOut，然后把命令转给 agent。 */
  private dispatch(env: TenEnv, msg: TenMessage): void {
    const goal: string = msg.getString('goal');
    if (goal.length === 0) {
      console.warn('[Task] empty goal, ignored');
      return;
    }

    // 复用原 commandId 作为 PathTable key，agent 回结果时能配对
    const forward: TenMessage = TenMessage.command(this.name, 'task_request', msg.commandId);
    forward.commandId = msg.commandId.length > 0
      ? msg.commandId
      : `task-${Date.now()}-${Math.floor(Math.random() * 100000)}`;
    forward.withProperty('goal', goal);
    forward.destExtensions = [this.agentName];

    this.pathTable.createOutPath(forward, (result: CommandResult) => {
      console.info(`[Task] result ${result.commandId} status=${result.status}`);
      AppRuntime.setTaskPendingCount(this.pathTable.pendingOutCount);
      if (this.reporter !== null) {
        this.reporter(result.commandId, result.status, result.summary);
      }
      // 结果作为 TEXT packet 推进图：llm 用它生成衔接回复，ui_bridge 显示卡片。
      // 两条路的输入是同一个帧，不存在"卡片和对话不同步"。
      if (this.envRef !== null) {
        // 成功和失败都走同一个帧链路，区别只在内容和标记
        const text: string = result.status === CommandStatus.DONE
          ? result.summary : `（没办成）${result.summary}`;
        const packet: PipelinePacket = PipelinePacket.text(result.commandId, 0, text, true);
        this.envRef.emitPacket(packet);
        console.info(`[Task] emit result frame ${result.commandId} status=${result.status}`);
      }
    });

    AppRuntime.setTaskPendingCount(this.pathTable.pendingOutCount);
    if (this.reporter !== null) {
      this.reporter(forward.commandId, CommandStatus.NEED_CONFIRM, '已派发');
    }
    env.sendMessage(forward);
  }

  /** 结果回来：按 commandId 找到出向路径并回调。 */
  private onResult(msg: TenMessage): void {
    const statusValue: Object | undefined = msg.properties['status'];
    const status: string = typeof statusValue === 'string' ? statusValue : CommandStatus.DONE;
    const result: CommandResult = new CommandResult(
      msg.commandId,
      TaskExtension.toStatus(status),
      msg.getString('summary')
    );
    this.pathTable.resolve(result);
  }

  private static toStatus(value: string): CommandStatus {
    if (value === CommandStatus.FAILED) {
      return CommandStatus.FAILED;
    }
    if (value === CommandStatus.CANCELLED) {
      return CommandStatus.CANCELLED;
    }
    if (value === CommandStatus.NEED_CONFIRM) {
      return CommandStatus.NEED_CONFIRM;
    }
    return CommandStatus.DONE;
  }

  pendingCount(): number {
    return this.pathTable.pendingOutCount;
  }
}
