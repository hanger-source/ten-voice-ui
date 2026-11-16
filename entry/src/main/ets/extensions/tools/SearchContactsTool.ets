import { contact } from '@kit.ContactsKit';
import { common } from '@kit.AbilityKit';

import { TenTool } from '../../core/ToolRegistry';

/**
 * 联系人搜索：只读。
 * 系统没有"按名字搜索"的接口，只能全量取回后本地过滤。
 */
export class SearchContactsTool implements TenTool {
  readonly name: string = 'search_contacts';
  readonly description: string =
    '按名字查找联系人，返回匹配的人名和电话。用户说"给张三打电话/发短信"时先用它确认号码。';
  readonly keywords: Array<string> = ['联系人', '电话', '号码', '找谁'];
  readonly parameters: Record<string, Object> = SearchContactsTool.buildParameters();

  private context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  private static buildParameters(): Record<string, Object> {
    const name: Record<string, Object> = {};
    name['type'] = 'string';
    name['description'] = '要查找的联系人姓名或其中一部分';
    const properties: Record<string, Object> = {};
    properties['name'] = name;
    const required: Array<string> = ['name'];
    const params: Record<string, Object> = {};
    params['type'] = 'object';
    params['properties'] = properties;
    params['required'] = required;
    return params;
  }

  async execute(args: Record<string, Object>): Promise<string> {
    const nameValue: Object | undefined = args['name'];
    const keyword: string = typeof nameValue === 'string' ? nameValue.trim() : '';
    if (keyword.length === 0) {
      return '没有提供要查找的名字';
    }

    try {
      const contacts: Array<contact.Contact> = await contact.queryContacts(this.context);
      const matched: Array<string> = [];
      for (const person of contacts) {
        const displayName: string = SearchContactsTool.displayName(person);
        if (displayName.length === 0 || !displayName.includes(keyword)) {
          continue;
        }
        const numbers: string = SearchContactsTool.phoneNumbers(person);
        matched.push(numbers.length > 0 ? `${displayName}（${numbers}）` : displayName);
        if (matched.length >= 5) {
          break;
        }
      }
      if (matched.length === 0) {
        return `通讯录里没有找到「${keyword}」`;
      }
      return `找到这些联系人：${matched.join('；')}`;
    } catch (err) {
      const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
      console.error(`[SearchContacts] failed: ${reason}`);
      return '读不到通讯录，可能没有授予联系人权限';
    }
  }

  private static displayName(person: contact.Contact): string {
    const name: contact.Name | undefined = person.name;
    if (name === undefined || name === null) {
      return '';
    }
    const full: string | undefined = name.fullName;
    return typeof full === 'string' ? full : '';
  }

  private static phoneNumbers(person: contact.Contact): string {
    const numbers: Array<contact.PhoneNumber> | undefined = person.phoneNumbers;
    if (numbers === undefined || numbers === null) {
      return '';
    }
    const out: Array<string> = [];
    for (const item of numbers) {
      const value: string | undefined = item.phoneNumber;
      if (typeof value === 'string' && value.length > 0) {
        out.push(value);
      }
    }
    return out.join('、');
  }
}
