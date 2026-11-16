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

  execute(args: Record<string, Object>): string;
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
