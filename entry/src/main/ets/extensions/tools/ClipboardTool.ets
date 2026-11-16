import { pasteboard } from '@kit.BasicServicesKit';

import { TenTool } from '../../core/ToolRegistry';

/**
 * 剪贴板：复制/读取文字。
 * 无权限要求，Pi Agent 可以直接用。
 */
export class ClipboardTool implements TenTool {
  readonly name: string = 'clipboard';
  readonly description: string =
    '操作剪贴板。把文字复制到剪贴板（用户说"复制下来""记住这段"），' +
    '或者读出剪贴板当前内容（用户说"粘贴""我刚才复制了什么"）。';
  readonly keywords: Array<string> = ['复制', '拷贝', '粘贴', '剪贴板', '复制下来'];
  readonly parameters: Record<string, Object> = ClipboardTool.buildParameters();

  private static buildParameters(): Record<string, Object> {
    const action: Record<string, Object> = {};
    action['type'] = 'string';
    action['enum'] = ['copy', 'paste'];
    action['description'] = 'copy 表示写入剪贴板，paste 表示读取剪贴板';
    const text: Record<string, Object> = {};
    text['type'] = 'string';
    text['description'] = 'action=copy 时要写入的文字';
    const properties: Record<string, Object> = {};
    properties['action'] = action;
    properties['text'] = text;
    const required: Array<string> = ['action'];
    const params: Record<string, Object> = {};
    params['type'] = 'object';
    params['properties'] = properties;
    params['required'] = required;
    return params;
  }

  async execute(args: Record<string, Object>): Promise<string> {
    const actionValue: Object | undefined = args['action'];
    const action: string = typeof actionValue === 'string' ? actionValue : 'paste';

    if (action === 'copy') {
      const textValue: Object | undefined = args['text'];
      const text: string = typeof textValue === 'string' ? textValue : '';
      if (text.length === 0) {
        return '没有要复制的内容';
      }
      try {
        const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
        await pasteboard.getSystemPasteboard().setData(data);
        console.info(`[Clipboard] copied ${text.length} chars`);
        return `已经复制到剪贴板了`;
      } catch (err) {
        const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
        console.error(`[Clipboard] copy failed: ${reason}`);
        return `复制失败：${reason}`;
      }
    }

    try {
      const data: pasteboard.PasteData = await pasteboard.getSystemPasteboard().getData();
      const text: string = data.getPrimaryText();
      if (text.length === 0) {
        return '剪贴板里没有文字';
      }
      console.info(`[Clipboard] pasted ${text.length} chars`);
      return `剪贴板里是：${text}`;
    } catch (err) {
      const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
      console.error(`[Clipboard] paste failed: ${reason}`);
      return `读不到剪贴板：${reason}`;
    }
  }
}
