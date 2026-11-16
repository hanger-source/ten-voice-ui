import { TenTool } from '../../core/ToolRegistry';

/** 判断回调：由运行时注入，负责把原话经图转发给 Pi Agent 并等它给出结论。 */
export type CapabilityJudge = (goal: string) => Promise<string>;

/**
 * 判断任务：委托前先问"这活能不能接"。
 *
 * 工具本身不判断——只把用户原话经图转发给 Pi Agent，
 * 由它用自己的模型给出"能 / 不能"，再把结论带回来。
 */
export class CanHandleTool implements TenTool {
  readonly name: string = 'can_handle';
  readonly description: string =
    '判断某件事执行者能不能办。委托任何任务之前必须先调用；' +
    '返回"能做到"才可以说你会去办，返回"做不到"就直接告诉用户办不了，不要承诺。';
  readonly keywords: Array<string> = ['能不能', '可以吗', '行不行'];
  readonly parameters: Record<string, Object> = CanHandleTool.buildParameters();

  private judge: CapabilityJudge;

  constructor(judge: CapabilityJudge) {
    this.judge = judge;
  }

  private static buildParameters(): Record<string, Object> {
    const goal: Record<string, Object> = {};
    goal['type'] = 'string';
    goal['description'] = '用户原话，不要改写';
    const properties: Record<string, Object> = {};
    properties['goal'] = goal;
    const required: Array<string> = ['goal'];
    const params: Record<string, Object> = {};
    params['type'] = 'object';
    params['properties'] = properties;
    params['required'] = required;
    return params;
  }

  async execute(args: Record<string, Object>): Promise<string> {
    const goalValue: Object | undefined = args['goal'];
    const goal: string = typeof goalValue === 'string' ? goalValue.trim() : '';
    if (goal.length === 0) {
      return '做不到';
    }
    const startedAt: number = Date.now();
    const verdict: string = await this.judge(goal);
    console.info(`[CanHandle] "${goal}" -> ${verdict} (${Date.now() - startedAt}ms)`);
    return verdict;
  }
}
