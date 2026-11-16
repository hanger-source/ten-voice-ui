import { TenTool } from '../../core/ToolRegistry';
import { common } from '@kit.AbilityKit';

import { TenScript } from '../../service/TenScript';

/**
 * 脚本执行：现场写一段 JS 跑。
 *
 * 这是 Pi Agent 的"通用手脚"——计算、文本处理、逻辑判断、
 * 多步数据变换都不需要预定义工具，直接写代码算。
 */
export class RunScriptTool implements TenTool {
  readonly name: string = 'run_script';
  readonly description: string =
    '执行一段 JavaScript 来完成计算、文本处理、格式转换、逻辑判断。' +
    '可以自由用 Math、JSON、字符串/数组方法。脚本必须用 return 返回结果，' +
    '返回的字符串会被念给用户。适合"算一下""整理成什么格式""判断一下"这类事。';
  readonly keywords: Array<string> = ['算', '计算', '统计', '处理', '格式', '整理', '脚本'];
  readonly parameters: Record<string, Object> = RunScriptTool.buildParameters();

  private context: common.UIAbilityContext | null;

  constructor(context: common.UIAbilityContext | null) {
    this.context = context;
  }

  private static buildParameters(): Record<string, Object> {
    const code: Record<string, Object> = {};
    code['type'] = 'string';
    code['description'] = '要执行的 JS 代码，最后用 return 返回结果字符串';
    const properties: Record<string, Object> = {};
    properties['code'] = code;
    const required: Array<string> = ['code'];
    const params: Record<string, Object> = {};
    params['type'] = 'object';
    params['properties'] = properties;
    params['required'] = required;
    return params;
  }

  async execute(args: Record<string, Object>): Promise<string> {
    const codeValue: Object | undefined = args['code'];
    const code: string = typeof codeValue === 'string' ? codeValue : '';
    if (code.trim().length === 0) {
      return '没有要执行的代码';
    }
    const root: string = this.context !== null ? this.context.filesDir : '';
    const result: string = TenScript.run(code, root);
    if (result.startsWith('ERR:')) {
      return `脚本执行失败：${result.substring(4)}`;
    }
    return result;
  }
}
