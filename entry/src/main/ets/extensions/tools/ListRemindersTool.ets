import { reminderAgentManager } from '@kit.BackgroundTasksKit';

import { TenTool } from '../../core/ToolRegistry';

/**
 * 查看已有的提醒/闹钟。
 *
 * 系统只允许查列表、不允许查每条提醒的 id（拿不到 id 就删不了），
 * 但"有几条、都是什么内容"是查得到的。
 */
export class ListRemindersTool implements TenTool {
  readonly name: string = 'list_reminders';
  readonly description: string =
    '查看当前设备上已经设了多少条提醒/闹钟，以及它们的内容。' +
    '用户问"有多少旧闹钟""都设了什么"时调用。注意：只能查看，不能删除。';
  readonly keywords: Array<string> = ['闹钟', '提醒', '旧的', '列表', '几条'];
  readonly parameters: Record<string, Object> = ListRemindersTool.buildParameters();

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
    try {
      const valid: Array<reminderAgentManager.ReminderRequest> = await reminderAgentManager.getValidReminders();
      if (valid.length === 0) {
        return '当前没有任何提醒或闹钟';
      }
      const titles: Array<string> = [];
      for (const item of valid) {
        const title: string | undefined = item.title;
        const content: string | undefined = item.content;
        titles.push(content !== undefined && content.length > 0
          ? content : (title !== undefined && title.length > 0 ? title : '未命名提醒'));
      }
      console.info(`[ListReminders] count=${valid.length}`);
      return `当前有 ${valid.length} 条提醒：${titles.join('、')}`;
    } catch (err) {
      const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
      console.error(`[ListReminders] failed: ${reason}`);
      return `查不到提醒列表：${reason}`;
    }
  }
}
