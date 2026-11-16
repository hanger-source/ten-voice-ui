import { TenTool, ToolCall, ToolRegistry } from './ToolRegistry';
import { ChatTurn } from '../service/DeepSeekConfig';
import { DeepSeekLlm, LlmStreamHandle } from '../service/DeepSeekLlm';

/** 一次 LLM 回合的结果。 */
class RoundResult {
  text: string;
  toolCalls: Array<ToolCall>;

  constructor(text: string, toolCalls: Array<ToolCall>) {
    this.text = text;
    this.toolCalls = toolCalls;
  }
}

/**
 * Agent 执行器：多轮 LLM + 工具循环。
 *
 * 和主图流组的区别：
 *   - 没有音频链路，只收集最终文本
 *   - 工具执行允许异步（搜索、发短信）
 *   - 有轮数上限，避免模型绕圈
 */
export class AgentRunner {
  private model: string;
  private tools: ToolRegistry;
  private systemPrompt: string;
  private handle: LlmStreamHandle | null = null;
  private cancelled: boolean = false;
  /** 执行过程的简短记录：查了哪些东西，用于让主图能衔接着说。 */
  private trace: Array<string> = [];

  constructor(model: string, tools: ToolRegistry, systemPrompt: string) {
    this.model = model;
    this.tools = tools;
    this.systemPrompt = systemPrompt;
  }

  /** 跑完整个任务，返回可直接朗读的结果摘要。 */
  async run(goal: string): Promise<string> {
    const messages: Array<ChatTurn> = [
      new ChatTurn('system', this.systemPrompt),
      new ChatTurn('user', goal)
    ];
    let accumulated: string = '';

    for (let depth = 0; depth < 4; depth++) {
      if (this.cancelled) {
        return '任务已取消';
      }
      const round: RoundResult = await this.requestOnce(messages);
      accumulated += round.text;

      if (round.toolCalls.length === 0) {
        const body: string = accumulated.trim().length > 0 ? accumulated.trim() : '任务已处理';
        return this.withTrace(body);
      }

      // 模型要调工具：执行后把结果回填，再进下一轮
      const next: Array<ChatTurn> = messages.slice(0);
      const assistant: ChatTurn = new ChatTurn('assistant', '');
      const defs: Array<Record<string, Object>> = [];
      for (const call of round.toolCalls) {
        const fn: Record<string, Object> = {};
        fn['name'] = call.name;
        fn['arguments'] = call.argumentsJson;
        const def: Record<string, Object> = {};
        def['id'] = call.id;
        def['type'] = 'function';
        def['function'] = fn;
        defs.push(def);
      }
      assistant.toolCalls = defs;
      next.push(assistant);

      for (const call of round.toolCalls) {
        const output: string = await this.executeTool(call);
        next.push(ChatTurn.toolResult(call.id, output));
      }
      messages.length = 0;
      for (const turn of next) {
        messages.push(turn);
      }
    }

    console.warn('[AgentRunner] tool rounds exceeded, stop');
    return this.withTrace(accumulated.trim().length > 0 ? accumulated.trim() : '任务处理轮数超限');
  }

  /** 把执行过程和结论拼一起，让主图知道"查了什么、得到什么"，衔接才自然。 */
  private withTrace(body: string): string {
    if (this.trace.length === 0) {
      return body;
    }
    return `${body}（执行过程：${this.trace.join(' → ')}）`;
  }

  cancel(): void {
    this.cancelled = true;
    if (this.handle !== null) {
      this.handle.abort();
      this.handle = null;
    }
  }

  private requestOnce(messages: Array<ChatTurn>): Promise<RoundResult> {
    return new Promise<RoundResult>((resolve: (value: RoundResult) => void,
      reject: (reason: Error) => void) => {
      let text: string = '';
      this.handle = DeepSeekLlm.request(
        messages,
        this.model,
        this.tools.toPrompt(),
        (delta: string) => {
          text += delta;
        },
        (toolCalls: Array<ToolCall>) => {
          this.handle = null;
          resolve(new RoundResult(text, toolCalls));
        },
        (reason: string) => {
          this.handle = null;
          reject(new Error(reason));
        }
      );
    });
  }

  private async executeTool(call: ToolCall): Promise<string> {
    const tool: TenTool | undefined = this.tools.get(call.name);
    if (tool === undefined) {
      return `没有名为 ${call.name} 的工具`;
    }
    try {
      const args: Record<string, Object> = JSON.parse(call.argumentsJson.length > 0
        ? call.argumentsJson : '{}') as Record<string, Object>;
      this.trace.push(`${call.name}(${args['query'] !== undefined ? args['query'] : ''})`);
      const result: string = await tool.execute(args);
      console.info(`[AgentRunner] tool ${call.name} -> ${result.substring(0, 80)}`);
      return result;
    } catch (err) {
      const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
      console.error(`[AgentRunner] tool ${call.name} failed: ${reason}`);
      return `工具执行失败: ${reason}`;
    }
  }
}
