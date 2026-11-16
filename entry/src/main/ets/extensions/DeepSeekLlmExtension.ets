import { SentenceSplitter } from '../common/SentenceSplitter';
import { TenTool, ToolCall, ToolRegistry } from '../core/ToolRegistry';
import { CurrentTimeTool } from './tools/CurrentTimeTool';
import { BaseExtension } from '../core/Extension';
import { InterruptionState } from '../core/InterruptionState';
import { PacketKind, PipelinePacket, StreamGroup } from '../core/PipelinePacket';
import { StreamPipeline } from '../core/StreamPipeline';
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
        const nextMessages: Array<ChatTurn> = messages.slice(0);
        const assistantTurn: ChatTurn = new ChatTurn('assistant', '');
        const defs: Array<Record<string, Object>> = [];
        for (const call of toolCalls) {
          // ArkTS 不允许无类型对象字面量，显式构造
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
        for (const call of toolCalls) {
          nextMessages.push(ChatTurn.toolResult(call.id, this.executeTool(call)));
        }
        this.runRound(nextMessages, sink, onDone, onError, depth + 1);
      },
      (reason: string) => {
        this.onFailed(reason);
        onError(reason);
      }
    );
  }

  private executeTool(call: ToolCall): string {
    const tool: TenTool | undefined = this.tools.get(call.name);
    if (tool === undefined) {
      return `没有名为 ${call.name} 的工具`;
    }
    try {
      const args: Record<string, Object> = JSON.parse(call.argumentsJson.length > 0
        ? call.argumentsJson : '{}') as Record<string, Object>;
      const result: string = tool.execute(args);
      console.info(`[DeepSeekLLM] tool ${call.name} -> ${result}`);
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

  constructor(name: string, properties: Record<string, Object>, interruption: InterruptionState) {
    super(name, properties);
    this.interruption = interruption;
  }

  onStart(env: TenEnv): void {
    super.onStart(env);
    this.envRef = env;
    // 工具是扩展点：注册即可被模型调用，LLM 扩展本身不需要知道工具细节
    this.tools.register(new CurrentTimeTool());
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

  isBusy(): boolean {
    return this.pipeline !== null && this.pipeline.isBusy;
  }

  /** 打断清理（同步调用）：停掉当前 LLM 请求并丢弃排队组。 */
  interruptNow(): void {
    if (this.pipeline !== null) {
      this.pipeline.dispose();
    }
  }

  onCmd(env: TenEnv, msg: TenMessage): void {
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
