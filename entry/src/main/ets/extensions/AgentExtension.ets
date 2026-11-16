import { common } from '@kit.AbilityKit';

import { BaseExtension } from '../core/Extension';
import { CommandStatus, PathIn, PathTable } from '../core/PathTable';
import { TenEnv } from '../core/TenEnv';
import { TenMessage, TenMsgType } from '../core/TenMessage';
import { AgentCapability } from '../core/AgentCapability';
import { AgentRunner } from '../core/AgentRunner';
import { ToolCatalog } from '../core/ToolCatalog';
import { ChatTurn } from '../service/DeepSeekConfig';
import { DeepSeekLlm } from '../service/DeepSeekLlm';
import { TenTool } from '../core/ToolRegistry';
import { ToolRegistry } from '../core/ToolRegistry';

/**
 * 后台 Agent：主图把复杂任务派给它，它独立跑完再回结果。
 *
 * 和主对话的区别：
 *   - 有独立的对话历史（不污染主对话）
 *   - 不产出给 TTS 的 TEXT packet，只在结束时回一条 command_result
 *   - 可以多轮、可以失败重试（这里先按单轮实现，工具循环后续接）
 */
export class AgentExtension extends BaseExtension {
  private pathTable: PathTable;
  private envRef: TenEnv | null = null;
  private model: string;
  private tools: ToolRegistry | null = null;
  private systemPrompt: string = '';
  /** 每个任务独立的执行器：并发任务各有自己的 LLM 会话，互不覆盖。 */
  private runners: Map<string, AgentRunner> = new Map<string, AgentRunner>();

  private context: common.UIAbilityContext | null;

  constructor(name: string, properties: Record<string, Object>, context: common.UIAbilityContext | null = null) {
    super(name, properties);
    this.context = context;
    this.pathTable = new PathTable(name);
    this.model = this.getString('model', 'deepseek-flash');
  }

  onStart(env: TenEnv): void {
    super.onStart(env);
    this.envRef = env;
    // Pi Agent 的全量能力来自工具目录（应用启动时统一注册），不在这里 new
    const tools: ToolRegistry = new ToolRegistry();
    const allTools: Array<TenTool> = ToolCatalog.all(this.context);
    for (const tool of allTools) {
      tools.register(tool);
    }
    console.info(`[Agent] capabilities: ${allTools.length}`);
    this.tools = tools;
    // 注入能力文档（含 native 函数清单），而不是工具描述——
    // 否则它只知道"有个 run_script"，不知道脚本里能调 native.battery()
    const capability: string = AgentCapability.describe();
    const systemPrompt: string = this.getString('system_prompt', '') +
      '\n\n你手头有这些能力，能办就用工具办，不要声称能做清单外的事：\n' + capability +
      '\n\n最后用一到两句话说结论，不超过 60 个字，不要罗列数据、不要分点、不要 Markdown。' +
      '清单里的工具确实办不成时，直接说办不成并告诉用户该怎么做。';
    this.systemPrompt = systemPrompt.trim();
    console.info(`[Agent] extension started model=${this.model} tools=${tools.size}`);
  }

  onStop(env: TenEnv): void {
    super.onStop(env);
    this.runners.forEach((runner: AgentRunner) => {
      runner.cancel();
    });
    this.runners.clear();
  }

  /** 命令面：收到任务就异步开跑，立刻返回（不阻塞发命令的一方）。 */
  onCmd(env: TenEnv, msg: TenMessage): void {
    if (msg.type === TenMsgType.CMD && msg.name === 'judge_task') {
      this.judge(env, msg);
      return;
    }
    if (msg.type !== TenMsgType.CMD || msg.name !== 'task_request') {
      return;
    }
    const pathIn: PathIn | null = this.pathTable.createInPath(msg);
    if (pathIn === null) {
      return;
    }
    const goal: string = msg.getString('goal');
    const replyTo: string = msg.srcExtension;
    console.info(`[Agent] task ${msg.commandId} start: ${goal}`);
    this.runTask(env, goal, msg.commandId, replyTo);
  }

  /**
   * 判断任务能不能办：由 Pi Agent 自己的模型回答。
   * 只一轮、极短，主图会阻塞等这个结论。
   */
  private judge(env: TenEnv, msg: TenMessage): void {
    const goal: string = msg.getString('goal');
    const capability: string = AgentCapability.describe();
    const messages: Array<ChatTurn> = [
      new ChatTurn('system',
        '你负责判断任务能否完成。只依据给出的能力清单判断，不要脑补能力。' +
        '能完成只回复"能"，不能完成只回复"不能"，不要有任何其他文字。'),
      new ChatTurn('user', `能力清单：\n${capability}\n\n任务：${goal}`)
    ];
    let text: string = '';
    DeepSeekLlm.request(
      messages,
      this.model,
      [],
      (delta: string) => {
        text += delta;
      },
      () => {
        const verdict: string = text.includes('不能') || !text.includes('能') ? '做不到' : '能做到';
        console.info(`[Agent] judge "${goal}" -> ${verdict} (raw=${text.trim()})`);
        this.reply(env, msg.commandId, msg.srcExtension, CommandStatus.DONE, verdict);
      },
      (reason: string) => {
        console.error(`[Agent] judge failed: ${reason}`);
        this.reply(env, msg.commandId, msg.srcExtension, CommandStatus.FAILED, '做不到');
      }
    );
  }

  /** 后台执行：多轮 LLM + 工具循环，完成后回 command_result。 */
  private runTask(env: TenEnv, goal: string, commandId: string, replyTo: string): void {
    if (this.tools === null) {
      this.reply(env, commandId, replyTo, CommandStatus.FAILED, '暂时没法处理');
      return;
    }
    const runner: AgentRunner = new AgentRunner(this.model, this.tools, this.systemPrompt);
    this.runners.set(commandId, runner);
    runner.run(goal).then((summary: string) => {
      this.runners.delete(commandId);
      const spoken: string = AgentExtension.shorten(summary);
      console.info(`[Agent] task ${commandId} done: ${spoken} (raw=${summary.length}字)`);
      this.reply(env, commandId, replyTo, CommandStatus.DONE, spoken);
    }).catch((err: Error) => {
      this.runners.delete(commandId);
      console.error(`[Agent] task ${commandId} failed: ${err.message}`);
      this.reply(env, commandId, replyTo, CommandStatus.FAILED, `这件事没办成，${err.message}`);
    });
  }

  /** 语音播报上限：超过就截到最后一个句读，不硬切字。 */
  private static shorten(text: string): string {
    const limit: number = 120;
    const trimmed: string = text.trim();
    if (trimmed.length <= limit) {
      return trimmed;
    }
    const head: string = trimmed.substring(0, limit);
    const cut: number = Math.max(head.lastIndexOf('。'), head.lastIndexOf('！'),
      head.lastIndexOf('？'), head.lastIndexOf('；'));
    if (cut > 20) {
      return head.substring(0, cut + 1);
    }
    return `${head}…`;
  }

  /** 回结果：显式指定目的地，走图路由回到发起方。 */
  private reply(env: TenEnv, commandId: string, replyTo: string,
    status: CommandStatus, summary: string): void {
    const result: TenMessage = TenMessage.commandResult(this.name, commandId, status, summary);
    result.destExtensions = [replyTo];
    env.sendMessage(result);
    this.pathTable.closeInPath(commandId);
  }
}
