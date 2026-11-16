import { ToolCatalog } from './ToolCatalog';
import { TenTool } from './ToolRegistry';

/**
 * Pi Agent 的能力描述。
 *
 * 能力清单来自 resources/rawfile/skills/capabilities.md：
 * 一行一个能力，判断任务时整份喂给模型。
 * 不用工具定义（那些带参数 schema，判断时纯属浪费上下文）。
 */
export class AgentCapability {
  private static document: string = '';

  /** 应用启动时载入能力文档。 */
  static setDocument(text: string): void {
    AgentCapability.document = text;
    console.info(`[AgentCapability] loaded ${text.split('\n').length} lines`);
  }

  /** 能力清单：优先用文档，没有则退回工具描述。 */
  static describe(): string {
    if (AgentCapability.document.length > 0) {
      return AgentCapability.document;
    }
    const lines: Array<string> = [];
    for (const tool of ToolCatalog.all(null)) {
      lines.push(`- ${tool.description}`);
    }
    return lines.length > 0 ? lines.join('\n') : '当前没有任何可执行能力';
  }
}
