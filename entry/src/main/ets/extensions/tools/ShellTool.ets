import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';

import { TenTool } from '../../core/ToolRegistry';

/**
 * 受限文件 shell：在应用沙箱内读写文件。
 *
 * 鸿蒙应用不能执行系统命令，但文件系统在沙箱内是可用的。
 * 这样 Pi Agent 可以做"记下来""看一眼那个文件"这类事。
 */
export class ShellTool implements TenTool {
  readonly name: string = 'file_shell';
  readonly description: string =
    '在应用自己的目录里读写文件。可以列目录、读文件、写文件、删除文件。' +
    '用户说"记下来""存一下""看看之前记的"时用它。只能访问应用自己的目录。';
  readonly keywords: Array<string> = ['记下来', '存一下', '记事', '文件', '保存', '笔记'];
  readonly parameters: Record<string, Object> = ShellTool.buildParameters();

  private context: common.UIAbilityContext | null;

  constructor(context: common.UIAbilityContext | null) {
    this.context = context;
  }

  private static buildParameters(): Record<string, Object> {
    const action: Record<string, Object> = {};
    action['type'] = 'string';
    action['enum'] = ['ls', 'read', 'write', 'rm'];
    action['description'] = 'ls 列文件、read 读文件、write 写文件、rm 删除';
    const path: Record<string, Object> = {};
    path['type'] = 'string';
    path['description'] = '文件名，相对应用目录，不能包含 / 或 ..';
    const content: Record<string, Object> = {};
    content['type'] = 'string';
    content['description'] = 'action=write 时要写入的内容';
    const properties: Record<string, Object> = {};
    properties['action'] = action;
    properties['path'] = path;
    properties['content'] = content;
    const required: Array<string> = ['action'];
    const params: Record<string, Object> = {};
    params['type'] = 'object';
    params['properties'] = properties;
    params['required'] = required;
    return params;
  }

  async execute(args: Record<string, Object>): Promise<string> {
    if (this.context === null) {
      return '文件目录还不可用';
    }
    const actionValue: Object | undefined = args['action'];
    const action: string = typeof actionValue === 'string' ? actionValue : 'ls';
    const dir: string = this.context.filesDir;

    if (action === 'ls') {
      return ShellTool.list(dir);
    }

    const pathValue: Object | undefined = args['path'];
    const name: string = typeof pathValue === 'string' ? pathValue.trim() : '';
    if (!ShellTool.isSafeName(name)) {
      return '文件名不合法，只能写在本应用目录里';
    }
    const fullPath: string = `${dir}/${name}`;

    if (action === 'read') {
      return ShellTool.read(fullPath, name);
    }
    if (action === 'write') {
      const contentValue: Object | undefined = args['content'];
      const content: string = typeof contentValue === 'string' ? contentValue : '';
      return ShellTool.write(fullPath, name, content);
    }
    if (action === 'rm') {
      return ShellTool.remove(fullPath, name);
    }
    return `不认识的操作：${action}`;
  }

  private static isSafeName(name: string): boolean {
    return name.length > 0 && !name.includes('/') && !name.includes('..') && name.length <= 100;
  }

  private static list(dir: string): string {
    try {
      const files: Array<string> = fs.listFileSync(dir);
      const visible: Array<string> = files.filter((item: string): boolean => !item.startsWith('.'));
      if (visible.length === 0) {
        return '应用目录里还没有文件';
      }
      console.info(`[Shell] ls ${visible.length}`);
      return `应用目录里有：${visible.join('、')}`;
    } catch (err) {
      const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
      return `列目录失败：${reason}`;
    }
  }

  private static read(fullPath: string, name: string): string {
    try {
      if (!fs.accessSync(fullPath)) {
        return `没有名为「${name}」的文件`;
      }
      const content: string = fs.readTextSync(fullPath);
      const clipped: string = content.length > 800 ? `${content.substring(0, 800)}…` : content;
      return `「${name}」的内容是：${clipped}`;
    } catch (err) {
      const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
      return `读文件失败：${reason}`;
    }
  }

  private static write(fullPath: string, name: string, content: string): string {
    try {
      const file = fs.openSync(fullPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, content);
      fs.closeSync(file);
      console.info(`[Shell] write ${name} ${content.length} chars`);
      return `已经写进「${name}」了`;
    } catch (err) {
      const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
      return `写文件失败：${reason}`;
    }
  }

  private static remove(fullPath: string, name: string): string {
    try {
      if (!fs.accessSync(fullPath)) {
        return `没有名为「${name}」的文件`;
      }
      fs.unlinkSync(fullPath);
      return `已删除「${name}」`;
    } catch (err) {
      const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
      return `删除失败：${reason}`;
    }
  }
}
