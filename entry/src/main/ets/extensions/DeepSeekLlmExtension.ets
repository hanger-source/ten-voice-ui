import { SentenceSplitter } from '../common/SentenceSplitter';
import { TenTool, ToolCall, ToolRegistry } from '../core/ToolRegistry';
import { CurrentTimeTool } from './tools/CurrentTimeTool';
import { CanHandleTool } from './tools/CanHandleTool';
import { DispatchTaskTool } from './tools/DispatchTaskTool';
import { ListCapabilitiesTool } from './tools/ListCapabilitiesTool';
import { QueryTaskTool } from './tools/QueryTaskTool';
import { BaseExtension } from '../core/Extension';
import { InterruptionState } from '../core/InterruptionState';
import { CommandResult, CommandStatus, PathTable } from '../core/PathTable';
import { PacketKind, PipelinePacket, StreamGroup } from '../core/PipelinePacket';
import { StreamPipeline } from '../core/StreamPipeline';
import { AppRuntime } from '../runtime/AppRuntime';
import { TenEnv } from '../core/TenEnv';
import { TenMessage, TenMsgType } from '../core/TenMessage';
import { ChatTurn } from '../service/DeepSeekConfig';
import { DeepSeekLlm, LlmStreamHandle } from '../service/DeepSeekLlm';

/**
 * 一次“用户一句话 → 一段回复”的流组。
 *
 * 组内每个句子是一个 TEXT packet。如果模型决定调用工具，
 * 组内会自动完成"执行工具 → 带结果再来一轮"的循环（最多 3 轮，防死循环）。
 */
class LlmStreamGroup implements StreamGroup {
  readonly id: string;

  private messages: Array<ChatTurn>;
  private model: string;
  private tools: ToolRegistry;
  private splitter: SentenceSplitter = new SentenceSplitter();
  private handle: LlmStreamHandle | null = null;
  private sequence: number = 0;
  private onComplete: (fullText: string) => void;
  private onFailed: (reason: string) => void;
  private fullText: string = '';

  constructor(id: string, messages: Array<ChatTurn>, model: string, tools: ToolRegistry,
    onComplete: (fullText: string) => void, onFailed: (reason: string) => void) {
    this.id = id;
    this.messages = messages;
    this.model = model;
    this.tools = tools;
    this.onComplete = onComplete;
    this.onFailed = onFailed;
  }

  warmup(): void {
    // 一轮对话只有一个请求，没有并发收益
  }

  start(sink: (packet: PipelinePacket) => void, onDone: () => void, onError: (reason: string) => void): void {
    this.runRound(this.messages, sink, onDone, onError, 0);
  }

  private runRound(messages: Array<ChatTurn>, sink: (packet: PipelinePacket) => void,
    onDone: () => void, onError: (reason: string) => void, depth: number): void {
    if (depth > 3) {
      console.warn('[DeepSeekLLM] tool call depth exceeded, stop');
      this.finish(sink, onDone);
      return;
    }

    this.handle = DeepSeekLlm.request(
      messages,
      this.model,
      this.tools.toPrompt(),
      (delta: string) => {
        this.fullText += delta;
        const sentences: Array<string> = this.splitter.push(delta);
        for (const sentence of sentences) {
          sink(PipelinePacket.text(this.id, this.sequence, sentence, false));
          this.sequence++;
        }
      },
      (toolCalls: Array<ToolCall>) => {
        if (toolCalls.length === 0) {
          this.finish(sink, onDone);
          return;
        }
        // dispatch_task 是 fire-and-forget：发出即结束本轮，
        // 否则工具返回值会被回填、模型再复述一次“我去查一下”
        const isDispatch: boolean = toolCalls.some((call: ToolCall): boolean =>
        call.name === 'dispatch_task');
        this.collectToolResults(toolCalls).then((outputs: Array<string>) => {
          if (isDispatch) {
            if (this.fullText.trim().length === 0) {
              // 模型这一轮没说话就派发了，补一句自然的话术
              sink(PipelinePacket.text(this.id, this.sequence, '好的，我去看一下。', false));
              this.sequence++;
            }
            this.finish(sink, onDone);
            return;
          }
          const nextMessages: Array<ChatTurn> = messages.slice(0);
          const assistantTurn: ChatTurn = new ChatTurn('assistant', '');
          const defs: Array<Record<string, Object>> = [];
          for (const call of toolCalls) {
            const fn: Record<string, Object> = {};
            fn['name'] = call.name;
            fn['arguments'] = call.argumentsJson;
            const def: Record<string, Object> = {};
            def['id'] = call.id;
            def['type'] = 'function';
            def['function'] = fn;
            defs.push(def);
          }
          assistantTurn.toolCalls = defs;
          nextMessages.push(assistantTurn);
          for (let i = 0; i < toolCalls.length; i++) {
            nextMessages.push(ChatTurn.toolResult(toolCalls[i].id, outputs[i]));
          }
          this.runRound(nextMessages, sink, onDone, onError, depth + 1);
        });
      },
      (reason: string) => {
        this.onFailed(reason);
        onError(reason);
      }
    );
  }

  private async collectToolResults(calls: Array<ToolCall>): Promise<Array<string>> {
    const outputs: Array<string> = [];
    for (const call of calls) {
      outputs.push(await this.executeTool(call));
    }
    return outputs;
  }

  private async executeTool(call: ToolCall): Promise<string> {
    const tool: TenTool | undefined = this.tools.get(call.name);
    if (tool === undefined) {
      return `没有名为 ${call.name} 的工具`;
    }
    try {
      const args: Record<string, Object> = JSON.parse(call.argumentsJson.length > 0
        ? call.argumentsJson : '{}') as Record<string, Object>;
      const result: string = await tool.execute(args);
      console.info(`[DeepSeekLLM] tool ${call.name} -> ${result.substring(0, 80)}`);
      return result;
    } catch (err) {
      const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
      console.error(`[DeepSeekLLM] tool ${call.name} failed: ${reason}`);
      return `工具执行失败: ${reason}`;
    }
  }

  private finish(sink: (packet: PipelinePacket) => void, onDone: () => void): void {
    const rest: string = this.splitter.flush();
    if (rest.length > 0) {
      sink(PipelinePacket.text(this.id, this.sequence, rest, false));
      this.sequence++;
    }
    sink(PipelinePacket.text(this.id, this.sequence, '', true));
    this.onComplete(this.fullText);
    onDone();
  }

  cancel(): void {
    if (this.handle !== null) {
      this.handle.abort();
      this.handle = null;
    }
  }
}

/**
 * DeepSeek LLM 扩展：控制面收 user_text，数据面把句子作为 TEXT packet 推进管道。
 */
export class DeepSeekLlmExtension extends BaseExtension {
  private pipeline: StreamPipeline | null = null;
  private history: Array<ChatTurn> = [];
  private groupSeq: number = 0;
  private interruption: InterruptionState;
  private envRef: TenEnv | null = null;
  private tools: ToolRegistry = new ToolRegistry();
  /** 委托判断也是命令-结果配对，用同一套 PathTable。 */
  private pathTable: PathTable = new PathTable('llm');

  constructor(name: string, properties: Record<string, Object>, interruption: InterruptionState) {
    super(name, properties);
    this.interruption = interruption;
  }

  onStart(env: TenEnv): void {
    super.onStart(env);
    this.envRef = env;
    // 工具是扩展点：注册即可被模型调用，LLM 扩展本身不需要知道工具细节
    this.tools.register(new CurrentTimeTool());
    // 委托链路的四个工具，职责分开：
    //   感知能力 → 判断可行性 → 委托 → 查询进度
    this.tools.register(new ListCapabilitiesTool());
    this.tools.register(new CanHandleTool((goal: string): Promise<string> => {
      return this.judgeCapability(goal);
    }));
    this.tools.register(new DispatchTaskTool((goal: string): string => {
      return this.dispatchTask(goal);
    }));
    this.tools.register(new QueryTaskTool((): string => this.queryTaskStatus()));
    console.info(`[DeepSeekLLM] tools=${this.tools.size}`);
    const systemPrompt: string = this.getString('system_prompt',
      '你是一个实时语音助手。回答简短、口语化，一次说一到三句，不要用列表和 Markdown。');
    if (this.history.length === 0) {
      this.history.push(new ChatTurn('system', systemPrompt));
    }
    this.pipeline = new StreamPipeline('llm', (packet: PipelinePacket) => {
      env.emitPacket(packet);
    }, this.interruption);
  }

  onData(env: TenEnv, msg: TenMessage): void {
    if (msg.name !== 'user_text' || !this.isRunning()) {
      return;
    }
    const text: string = msg.getString('text');
    if (text.length === 0) {
      return;
    }
    this.history.push(new ChatTurn('user', text));
    this.trimHistory();
    this.reply();
  }

  /** 基于当前历史生成一轮回复。 */
  private reply(): void {
    if (this.pipeline === null) {
      return;
    }

    this.groupSeq++;
    const group: LlmStreamGroup = new LlmStreamGroup(
      `llm-${this.groupSeq}`,
      this.history.slice(0),
      this.getString('model', 'deepseek-flash'),
      this.tools,
      (fullText: string) => {
        if (fullText.length > 0) {
          this.history.push(new ChatTurn('assistant', fullText));
          this.trimHistory();
        }
      },
      (reason: string) => {
        // 失败要让用户看到，而不是只留在日志里
        const msg: TenMessage = new TenMessage(TenMsgType.DATA, 'assistant_text', this.name);
        msg.withProperty('text', reason.length > 0 ? '网络异常，请再说一次' : '网络异常，请再说一次');
        msg.withProperty('role', 'system');
        msg.withProperty('is_final', true);
        if (this.envRef !== null) {
          this.envRef.sendMessage(msg);
        }
      }
    );
    this.pipeline.submit(group);
  }

  /**
   * 判断能力：把原话经图发给 agent，由它用自己的模型判断。
   * 这里只负责发命令 + 等结果，不在本地调模型。
   */
  private judgeCapability(goal: string): Promise<string> {
    return new Promise<string>((resolve: (value: string) => void,
      reject: (reason: Error) => void) => {
      if (this.envRef === null) {
        resolve('做不到');
        return;
      }
      const cmd: TenMessage = TenMessage.command(this.name, 'judge_task', '');
      cmd.withProperty('goal', goal);
      cmd.destExtensions = ['agent'];
      this.pathTable.createOutPath(cmd, (result: CommandResult) => {
        resolve(result.summary);
      });
      this.envRef.sendMessage(cmd);
    });
  }

  /** 查询委托出去的活现在怎么样（由 AppRuntime 维护的任务状态）。 */
  private queryTaskStatus(): string {
    const pending: number = AppRuntime.taskPendingCount();
    if (pending === 0) {
      return '目前没有在办的事';
    }
    return `还有 ${pending} 件事在办，办完会马上告诉你`;
  }

  /** 把任务目标发进图，由 task 节点转给 agent；立刻返回。 */
  private dispatchTask(goal: string): string {
    if (this.envRef === null) {
      return '现在没法处理';
    }
    const cmd: TenMessage = TenMessage.command(this.name, 'task_request', '');
    cmd.withProperty('goal', goal);
    this.envRef.sendMessage(cmd);
    console.info(`[DeepSeekLLM] dispatch task: ${goal}`);
    // 不要让模型把"派发/后台"这些实现细节说给用户
    return '好的，我先去查一下，有结果再跟你说';
  }

  isBusy(): boolean {
    return this.pipeline !== null && this.pipeline.isBusy;
  }

  /** 打断清理（同步调用）：停掉当前 LLM 请求并丢弃排队组。 */
  interruptNow(): void {
    if (this.pipeline !== null) {
      this.pipeline.dispose();
    }
  }

  /**
   * 数据面：任务结果帧到达。
   * 注入上下文后生成回复——StreamPipeline 本身串行，所以它会等当前回答说完再开口，
   * 不需要额外的队列。
   */
  onPacket(env: TenEnv, from: string, packet: PipelinePacket): void {
    if (from !== 'task' || packet.kind !== PacketKind.TEXT || !packet.endOfGroup) {
      return;
    }
    if (!this.isRunning()) {
      return;
    }
    const summary: string = packet.text;
    console.info(`[DeepSeekLLM] task result frame in: ${summary.substring(0, 60)}`);
    this.history.push(new ChatTurn('system',
      `（你之前替用户留意的事有结果了：${summary}。` +
      `用一句很自然的话把结论告诉用户，可以提一句查了什么，` +
      `不要说"后台""任务""系统通知""已完成"这类词。）`));
    this.trimHistory();
    this.reply();
  }

  onCmd(env: TenEnv, msg: TenMessage): void {
    if (msg.type === TenMsgType.CMD_RESULT) {
      this.pathTable.resolve(new CommandResult(msg.commandId, CommandStatus.DONE, msg.getString('summary')));
      return;
    }
    if (msg.name !== 'flush') {
      return;
    }
    this.interruptNow();
    env.sendMessage(TenMessage.flush(this.name));
  }

  private trimHistory(): void {
    const maxTurns: number = 21;
    if (this.history.length <= maxTurns) {
      return;
    }
    const system: ChatTurn = this.history[0];
    const tail: Array<ChatTurn> = this.history.slice(this.history.length - (maxTurns - 1));
    this.history = [system];
    for (const turn of tail) {
      this.history.push(turn);
    }
  }
}
