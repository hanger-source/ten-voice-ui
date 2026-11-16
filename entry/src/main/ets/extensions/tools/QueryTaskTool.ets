import { TenTool } from '../../core/ToolRegistry';

/** 任务状态查询回调，由运行时注入。 */
export type TaskStatusQuery = () => string;

/** 查询任务：用户追问"办好了吗""还要多久"时调用。 */
export class QueryTaskTool implements TenTool {
  readonly name: string = 'query_task';
  readonly description: string =
    '查询已经委托出去的任务现在进展如何。用户问"办好了吗""还要多久"时调用。';
  readonly keywords: Array<string> = ['办好了吗', '进度', '还要多久', '怎么样了'];
  readonly parameters: Record<string, Object> = QueryTaskTool.buildParameters();

  private query: TaskStatusQuery;

  constructor(query: TaskStatusQuery) {
    this.query = query;
  }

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
    return this.query();
  }
}
