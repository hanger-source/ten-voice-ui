import { http } from '@kit.NetworkKit';

import { DeepSeekConfig } from './DeepSeekConfig';

/** 一条搜索结果。 */
export class SearchResult {
  title: string;
  url: string;
  summary: string;

  constructor(title: string, url: string, summary: string) {
    this.title = title;
    this.url = url;
    this.summary = summary;
  }
}

/**
 * DeepSeek 联网搜索（https://api-docs.deepseek.com/zh-cn/guides/search）。
 *
 * POST /v1/tools/search，返回结构化结果。
 * 给 Agent 用的场景只需要 title + summary，正文按需再取。
 */
export class DeepSeekSearch {
  static search(query: string, count: number): Promise<Array<SearchResult>> {
    return new Promise<Array<SearchResult>>((resolve: (value: Array<SearchResult>) => void,
      reject: (reason: Error) => void) => {
      const request: http.HttpRequest = http.createHttp();
      const body: Record<string, Object> = {};
      body['query'] = query;
      body['count'] = count;
      body['need_content'] = false;

      const startedAt: number = Date.now();
      request.request(DeepSeekConfig.searchUrl(), {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${DeepSeekConfig.API_KEY}`
        },
        extraData: JSON.stringify(body),
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: DeepSeekConfig.CONNECT_TIMEOUT_MS,
        readTimeout: DeepSeekConfig.READ_TIMEOUT_MS
      }).then((response: http.HttpResponse) => {
        request.destroy();
        console.info(`[DeepSeekSearch] q="${query}" code=${response.responseCode} cost=${Date.now() - startedAt}ms`);
        if (response.responseCode !== 200) {
          reject(new Error(`http ${response.responseCode}`));
          return;
        }
        try {
          const text: string = typeof response.result === 'string'
            ? response.result as string : JSON.stringify(response.result);
          const parsed: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
          resolve(DeepSeekSearch.parseResults(parsed['results']));
        } catch (err) {
          const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
          reject(new Error(`parse failed: ${reason}`));
        }
      }).catch((err: Error) => {
        request.destroy();
        reject(new Error(err.message));
      });
    });
  }

  private static parseResults(value: Object | undefined): Array<SearchResult> {
    const out: Array<SearchResult> = [];
    if (!(value instanceof Array)) {
      return out;
    }
    for (const item of value as Array<Object>) {
      const record: Record<string, Object> = item as Record<string, Object>;
      const title: string = typeof record['title'] === 'string' ? record['title'] as string : '';
      const url: string = typeof record['url'] === 'string' ? record['url'] as string : '';
      // summary 更适合给模型读；没有就退回 snippet
      const summaryRaw: Object | undefined = record['summary'];
      const snippetRaw: Object | undefined = record['snippet'];
      const summary: string = typeof summaryRaw === 'string' && (summaryRaw as string).length > 0
        ? summaryRaw as string
        : (typeof snippetRaw === 'string' ? snippetRaw as string : '');
      if (title.length > 0 || summary.length > 0) {
        out.push(new SearchResult(title, url, summary));
      }
    }
    return out;
  }
}
