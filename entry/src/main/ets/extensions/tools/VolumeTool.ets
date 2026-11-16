import { audio } from '@kit.AudioKit';

import { TenTool } from '../../core/ToolRegistry';

/**
 * 媒体音量：查询和调节。
 * 不需要权限，Pi Agent 可以直接用。
 */
export class VolumeTool implements TenTool {
  readonly name: string = 'volume_control';
  readonly description: string =
    '查询或调节媒体音量。用户说"声音大一点""调小点声""现在音量多少"时调用。' +
    '音量范围 0 到 15，0 是静音。';
  readonly keywords: Array<string> = ['音量', '声音', '大点声', '小点声', '静音', '大声', '小声'];
  readonly parameters: Record<string, Object> = VolumeTool.buildParameters();

  private static buildParameters(): Record<string, Object> {
    const action: Record<string, Object> = {};
    action['type'] = 'string';
    action['enum'] = ['get', 'set'];
    action['description'] = 'get 查询当前音量，set 调整音量';
    const level: Record<string, Object> = {};
    level['type'] = 'number';
    level['description'] = 'action=set 时目标音量，0-15';
    const properties: Record<string, Object> = {};
    properties['action'] = action;
    properties['level'] = level;
    const required: Array<string> = ['action'];
    const params: Record<string, Object> = {};
    params['type'] = 'object';
    params['properties'] = properties;
    params['required'] = required;
    return params;
  }

  async execute(args: Record<string, Object>): Promise<string> {
    const actionValue: Object | undefined = args['action'];
    const action: string = typeof actionValue === 'string' ? actionValue : 'get';
    try {
      const audioManager: audio.AudioManager = audio.getAudioManager();
      const current: number = await audioManager.getVolume(audio.AudioVolumeType.MEDIA);
      const max: number = await audioManager.getMaxVolume(audio.AudioVolumeType.MEDIA);

      if (action === 'set') {
        const levelValue: Object | undefined = args['level'];
        const target: number = typeof levelValue === 'number' ? Math.round(levelValue) : current;
        const clamped: number = Math.max(0, Math.min(max, target));
        await audioManager.setVolume(audio.AudioVolumeType.MEDIA, clamped);
        console.info(`[Volume] set ${current} -> ${clamped}/${max}`);
        if (clamped === 0) {
          return '已经静音了';
        }
        return `音量调到 ${clamped} 了`;
      }

      console.info(`[Volume] current ${current}/${max}`);
      return `当前媒体音量是 ${current}（最大 ${max}）`;
    } catch (err) {
      const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
      console.error(`[Volume] failed: ${reason}`);
      return `调不了音量：${reason}`;
    }
  }
}
