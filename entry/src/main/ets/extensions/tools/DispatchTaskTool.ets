import { TenTool } from '../../core/ToolRegistry';

/**
 * 派发任务工具。
 *
 * 关键语义：**立即返回**，不等任务执行完。
 * 如果它阻塞等待，任务派发就退化成了同步工具调用，后台 Agent 也就没有意义了。
 */
export class DispatchTaskTool implements TenTool {
  readonly name: string = 'dispatch_task';
  readonly description: string =
    '把需要多步操作的事交给执行者：联网查资料、查实时信息、查手机状态（电量/网络）、' +
    '设定时提醒或闹钟。调用后立刻返回，先对用户说一句"我去看一下"，办完会再回来告诉用户。' +
    '简单闲聊和不需要外部信息的问题不要用它。';
  readonly keywords: Array<string> = ['委托', '派发', '安排'];
  readonly parameters: Record<string, Object> = DispatchTaskTool.buildParameters();

  private dispatch: (goal: string) => string;

  constructor(dispatch: (goal: string) => string) {
    this.dispatch = dispatch;
  }

  private static buildParameters(): Record<string, Object> {
    const goal: Record<string, Object> = {};
    goal['type'] = 'string';
    goal['description'] = '要完成的任务目标，用一句话描述清楚';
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
    const goal: string = typeof goalValue === 'string' ? goalValue : '';
    if (goal.length === 0) {
      return '没有要做的事';
    }
    return this.dispatch(goal);
  }
}
