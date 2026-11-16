import { AgentCapability } from '../../core/AgentCapability';
import { TenTool } from '../../core/ToolRegistry';

/**
 * 感知工具：让主图知道执行者到底能做什么。
 * 用户问"你能干什么"，或者主图拿不准某件事该不该委托时调用。
 */
export class ListCapabilitiesTool implements TenTool {
  readonly name: string = 'list_capabilities';
  readonly description: string =
    '查看执行者当前具备哪些能力。用户问"你能做什么"，或你不确定某件事能不能办时先调用它。';
  readonly keywords: Array<string> = ['能做什么', '会什么', '能力'];
  readonly parameters: Record<string, Object> = ListCapabilitiesTool.buildParameters();

  private static buildParameters(): Record<string, Object> {
    const properties: Record<string, Object> = {};
    const required: Array<string> = [];
    const params: Record<string, Object> = {};
    params['type'] = 'object';
    params['properties'] = properties;
    params['required'] = required;
    return params;
  }

  async execute(args: Record<string, Object>): Promise<string> {
    return AgentCapability.describe();
  }
}
