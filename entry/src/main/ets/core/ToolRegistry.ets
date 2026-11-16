/**
 * 工具扩展点：对齐 ten4j 的 LLMTool / LLMToolOrchestrator。
 *
 * 工具是独立注册的扩展，LLM 只决定"调用谁、传什么参数"，
 * 执行与结果回填由运行时负责。
 */
export interface TenTool {
  readonly name: string;
  readonly description: string;
  /** JSON Schema 形式的参数描述。 */
  readonly parameters: Record<string, Object>;

  /** 能力关键词：用于委托前判断"这活能不能接"，纯本地匹配。 */
  readonly keywords: Array<string>;

  /** 工具执行。允许异步（搜索、发短信等），同步工具返回 Promise.resolve 即可。 */
  execute(args: Record<string, Object>): Promise<string>;
}

/** LLM 流式返回的一次工具调用（分片聚合后的完整结果）。 */
export class ToolCall {
  id: string;
  name: string;
  argumentsJson: string;

  constructor(id: string, name: string, argumentsJson: string) {
    this.id = id;
    this.name = name;
    this.argumentsJson = argumentsJson;
  }
}

/**
 * 工具注册表：只做注册与查找，不关心执行时机。
 * 新增工具 = 实现 TenTool + 注册一行，不改 LLM 扩展。
 */
export class ToolRegistry {
  private tools: Map<string, TenTool> = new Map();

  register(tool: TenTool): void {
    this.tools.set(tool.name, tool);
    console.info(`[ToolRegistry] registered tool: ${tool.name}`);
  }

  get(name: string): TenTool | undefined {
    return this.tools.get(name);
  }

  /** 工具列表（用于把能力清单注入 prompt）。 */
  list(): Array<TenTool> {
    const out: Array<TenTool> = [];
    this.tools.forEach((tool: TenTool) => {
      out.push(tool);
    });
    return out;
  }

  /** 能力清单文本：让模型知道自己能做什么，避免它说"我做不到"。 */
  describe(): string {
    const lines: Array<string> = [];
    this.list().forEach((tool: TenTool) => {
      lines.push(`- ${tool.name}：${tool.description}`);
    });
    return lines.join('\n');
  }

  /** 转成 OpenAI/DeepSeek 兼容的 tools 定义。 */
  toPrompt(): Array<Record<string, Object>> {
    const out: Array<Record<string, Object>> = [];
    this.tools.forEach((tool: TenTool) => {
      const fn: Record<string, Object> = {};
      fn['name'] = tool.name;
      fn['description'] = tool.description;
      fn['parameters'] = tool.parameters;
      const def: Record<string, Object> = {};
      def['type'] = 'function';
      def['function'] = fn;
      out.push(def);
    });
    return out;
  }

  get size(): number {
    return this.tools.size;
  }
}
