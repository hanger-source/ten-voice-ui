import { TenTool } from '../../core/ToolRegistry';

/**
 * 示例工具：查当前时间。
 * 它的存在是为了证明"工具是扩展点"——加一个新工具不需要改 LLM 扩展。
 */
export class CurrentTimeTool implements TenTool {
  readonly name: string = 'get_current_time';
  readonly description: string = '获取当前日期和时间。用户问现在几点、今天几号时调用。';
  readonly keywords: Array<string> = ['时间', '几点', '日期', '现在', '今天', '星期'];
  readonly parameters: Record<string, Object> = CurrentTimeTool.buildParameters();

  /** ArkTS 不允许无类型对象字面量，这里显式构造。 */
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
    const now: Date = new Date();
    const hour: number = now.getHours();
    const minute: number = now.getMinutes();
    const time: string = `${hour < 10 ? '0' : ''}${hour}:${minute < 10 ? '0' : ''}${minute}`;
    return `当前时间 ${now.getFullYear()}年${now.getMonth() + 1}月${now.getDate()}日 ${time}`;
  }
}
