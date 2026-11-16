import { TenTool } from '../../core/ToolRegistry';
import { DeepSeekSearch, SearchResult } from '../../service/DeepSeekSearch';

/**
 * 联网搜索工具（Agent 侧）。
 * 用于实时信息、新闻、模型自己不知道的事实。
 */
export class WebSearchTool implements TenTool {
  readonly name: string = 'web_search';
  readonly description: string =
    '联网搜索实时信息。当问题涉及新闻、近期事件、实时数据，或你不确定的事实时调用。' +
    '返回若干条结果的标题和摘要。';
  readonly keywords: Array<string> = ['查', '搜', '新闻', '天气', '股价', '最新', '实时', '怎么样', '近况', '比赛'];
  readonly parameters: Record<string, Object> = WebSearchTool.buildParameters();

  private static buildParameters(): Record<string, Object> {
    const query: Record<string, Object> = {};
    query['type'] = 'string';
    query['description'] = '搜索关键词，尽量具体';
    const properties: Record<string, Object> = {};
    properties['query'] = query;
    const required: Array<string> = ['query'];
    const params: Record<string, Object> = {};
    params['type'] = 'object';
    params['properties'] = properties;
    params['required'] = required;
    return params;
  }

  async execute(args: Record<string, Object>): Promise<string> {
    const queryValue: Object | undefined = args['query'];
    const query: string = typeof queryValue === 'string' ? queryValue : '';
    if (query.length === 0) {
      return '搜索关键词为空';
    }
    try {
      const results: Array<SearchResult> = await DeepSeekSearch.search(query, 5);
      if (results.length === 0) {
        return `没有搜到关于「${query}」的结果`;
      }
      let text: string = `关于「${query}」的搜索结果：`;
      for (let i = 0; i < results.length; i++) {
        text += `\n${i + 1}. ${results[i].title}：${results[i].summary}`;
      }
      return text;
    } catch (err) {
      const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
      return `搜索失败：${reason}`;
    }
  }
}
