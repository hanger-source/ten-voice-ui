import { reminderAgentManager } from '@kit.BackgroundTasksKit';

import { TenTool } from '../../core/ToolRegistry';

/**
 * 定时提醒 / 闹钟。
 * 用系统代理提醒（reminderAgentManager）：到点由系统拉响，不依赖应用存活。
 */
export class CreateReminderTool implements TenTool {
  readonly name: string = 'create_reminder';
  readonly description: string =
    '设定时提醒或闹钟。用户说"定个闹钟""提醒我几点做什么"时调用。' +
    '需要提供 24 小时制时间（如 12:00）和提醒内容；如果用户只说"一小时后"，' +
    '先结合当前时间换算成具体时刻再调用。';
  readonly keywords: Array<string> = ['闹钟', '提醒', '定时', '叫我', '喊我'];
  readonly parameters: Record<string, Object> = CreateReminderTool.buildParameters();

  /** 自己发布过的提醒 id：系统不提供查询 id 的接口，只能自己记。 */
  private static ownIds: Array<number> = [];
  /** 自己最多同时保留的提醒数，避免把系统配额占满。 */
  private static readonly MAX_OWN: number = 8;

  private static buildParameters(): Record<string, Object> {
    const at: Record<string, Object> = {};
    at['type'] = 'string';
    at['description'] = '提醒时刻，24 小时制 HH:MM，例如 12:00、07:30';
    const label: Record<string, Object> = {};
    label['type'] = 'string';
    label['description'] = '提醒内容，例如"开会""吃药"';
    const properties: Record<string, Object> = {};
    properties['at'] = at;
    properties['label'] = label;
    const required: Array<string> = ['at', 'label'];
    const params: Record<string, Object> = {};
    params['type'] = 'object';
    params['properties'] = properties;
    params['required'] = required;
    return params;
  }

  async execute(args: Record<string, Object>): Promise<string> {
    const atValue: Object | undefined = args['at'];
    const labelValue: Object | undefined = args['label'];
    const at: string = typeof atValue === 'string' ? atValue.trim() : '';
    const label: string = typeof labelValue === 'string' && labelValue.length > 0
      ? labelValue : '提醒';

    const parsed: Array<number> | null = CreateReminderTool.parseTime(at);
    if (parsed === null) {
      return `时间格式不对：${at}，需要用 24 小时制的 HH:MM`;
    }
    const hour: number = parsed[0];
    const minute: number = parsed[1];

    const now: Date = new Date();
    const target: Date = new Date(now.getFullYear(), now.getMonth(), now.getDate(), hour, minute, 0);
    let sameDay: boolean = true;
    if (target.getTime() <= now.getTime()) {
      // 这个点今天已经过了，顺延到明天
      target.setDate(target.getDate() + 1);
      sameDay = false;
    }
    const seconds: number = Math.round((target.getTime() - now.getTime()) / 1000);

    const request: reminderAgentManager.ReminderRequestTimer = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_TIMER,
      triggerTimeInSeconds: seconds,
      title: '提醒',
      content: label
    };

    const when: string = sameDay
      ? `${hour}点${minute === 0 ? '' : minute + '分'}` : `明天${hour}点`;

    // 控制自己的提醒数量：超过配额就先撤掉自己最旧的一条
    await CreateReminderTool.trimOwnReminders();

    try {
      const reminderId: number = await reminderAgentManager.publishReminder(request);
      CreateReminderTool.ownIds.push(reminderId);
      console.info(`[Reminder] published id=${reminderId} at=${hour}:${minute} in=${seconds}s own=${CreateReminderTool.ownIds.length}`);
      return `定好了，${when}提醒你${label}`;
    } catch (err) {
      const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
      console.error(`[Reminder] publish failed: ${reason}`);
      return `闹钟没定上：${reason}。可能是这台设备的提醒条数满了，你可以在系统时钟里删掉几个旧闹钟，我再帮你设。`;
    }
  }

  /** 自己发布的提醒超过配额时，撤掉最旧的。 */
  private static async trimOwnReminders(): Promise<void> {
    while (CreateReminderTool.ownIds.length >= CreateReminderTool.MAX_OWN) {
      const oldest: number | undefined = CreateReminderTool.ownIds.shift();
      if (oldest === undefined) {
        return;
      }
      try {
        await reminderAgentManager.cancelReminder(oldest);
        console.info(`[Reminder] cancelled own reminder id=${oldest}`);
      } catch (err) {
        console.warn(`[Reminder] cancel own ${oldest} failed: ${JSON.stringify(err)}`);
      }
    }
  }

  /** 解析 HH:MM，失败返回 null。 */
  private static parseTime(at: string): Array<number> | null {
    const parts: Array<string> = at.replace('：', ':').split(':');
    if (parts.length < 2) {
      return null;
    }
    const hour: number = Number(parts[0]);
    const minute: number = Number(parts[1]);
    if (Number.isNaN(hour) || Number.isNaN(minute)) {
      return null;
    }
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
      return null;
    }
    return [hour, minute];
  }
}
