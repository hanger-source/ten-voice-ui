import { http } from '@kit.NetworkKit';

import { ToolCall } from '../core/ToolRegistry';
import { ChatTurn, DeepSeekConfig } from './DeepSeekConfig';
import { SseParser } from './SseParser';

interface StreamDelta {
  content?: string;
}

interface StreamChoice {
  delta?: StreamDelta;
  finish_reason?: string;
}

interface StreamChunk {
  choices?: Array<StreamChoice>;
}

/** 一次 LLM 流式请求的句柄，打断就是 abort 它。 */
export class LlmStreamHandle {
  private request: http.HttpRequest | null = null;
  private aborted: boolean = false;

  attach(request: http.HttpRequest): void {
    this.request = request;
  }

  isAborted(): boolean {
    return this.aborted;
  }

  abort(): void {
    if (this.aborted) {
      return;
    }
    this.aborted = true;
    if (this.request !== null) {
      try {
        this.request.off('dataReceive');
        this.request.off('dataEnd');
        this.request.destroy();
      } catch (err) {
        console.warn(`[DeepSeekLlm] abort failed: ${JSON.stringify(err)}`);
      }
      this.request = null;
    }
  }
}

/**
 * DeepSeek Chat Completions 的流式客户端。
 * 只负责把 SSE 增量变成 onDelta 回调，不关心图、不关心 UI。
 */
export class DeepSeekLlm {
  /** 内部消息模型 → API 需要的 snake_case 结构。 */
  private static toApiMessages(turns: Array<ChatTurn>): Array<Record<string, Object>> {
    const out: Array<Record<string, Object>> = [];
    for (const turn of turns) {
      const msg: Record<string, Object> = { 'role': turn.role, 'content': turn.content };
      if (turn.toolCalls !== null) {
        msg['tool_calls'] = turn.toolCalls;
      }
      if (turn.toolCallId.length > 0) {
        msg['tool_call_id'] = turn.toolCallId;
      }
      out.push(msg);
    }
    return out;
  }

  /**
   * 发起一次流式请求。
   *
   * onDone 会把本次聚合出的工具调用一起带出去：没有工具调用时是空数组，
   * 调用方据此决定"直接收尾"还是"执行工具后再来一轮"。
   */
  static request(turns: Array<ChatTurn>, model: string, tools: Array<Record<string, Object>>,
    onDelta: (text: string) => void,
    onDone: (toolCalls: Array<ToolCall>) => void,
    onError: (reason: string) => void): LlmStreamHandle {
    const handle: LlmStreamHandle = new LlmStreamHandle();
    const request: http.HttpRequest = http.createHttp();
    handle.attach(request);

    const parser: SseParser = new SseParser();
    let finished: boolean = false;
    let requestStartAt: number = Date.now();
    let firstTokenAt: number = 0;
    /** 工具调用是分片下发的，按 index 聚合。 */
    const toolCallAcc: Map<number, ToolCall> = new Map<number, ToolCall>();

    const finishOnce = (): void => {
      if (finished || handle.isAborted()) {
        return;
      }
      finished = true;
      const calls: Array<ToolCall> = [];
      toolCallAcc.forEach((call: ToolCall) => {
        calls.push(call);
      });
      if (calls.length > 0) {
        console.info(`[DeepSeekLlm] tool calls=${calls.length} names=${calls.map((c: ToolCall) => c.name).join(',')}`);
      }
      onDone(calls);
    };

    request.on('dataReceive', (chunk: ArrayBuffer) => {
      if (handle.isAborted()) {
        return;
      }
      const events: Array<string> = parser.feed(chunk);
      for (const block of events) {
        const payload: string | null = SseParser.extractData(block);
        if (payload === null) {
          continue;
        }
        if (payload === '[DONE]') {
          finishOnce();
          return;
        }
        try {
          const parsed: Record<string, Object> = JSON.parse(payload) as Record<string, Object>;
          const choices: Object | undefined = parsed['choices'];
          if (!(choices instanceof Array)) {
            continue;
          }
          const list: Array<Object> = choices as Array<Object>;
          if (list.length === 0) {
            continue;
          }
          const firstRecord: Record<string, Object> = list[0] as Record<string, Object>;
          const deltaValue: Object | undefined = firstRecord['delta'];
          if (deltaValue === undefined) {
            continue;
          }
          const deltaRecord: Record<string, Object> = deltaValue as Record<string, Object>;

          const content: Object | undefined = deltaRecord['content'];
          if (typeof content === 'string' && content.length > 0) {
            if (firstTokenAt === 0) {
              firstTokenAt = Date.now();
              console.info(`[DeepSeekLlm] first token after ${firstTokenAt - requestStartAt}ms`);
            }
            onDelta(content);
          }

          // 工具调用分片
          const rawCalls: Object | undefined = deltaRecord['tool_calls'];
          if (rawCalls instanceof Array) {
            for (const raw of rawCalls as Array<Object>) {
              const call: Record<string, Object> = raw as Record<string, Object>;
              const idxValue: Object | undefined = call['index'];
              const index: number = typeof idxValue === 'number' ? idxValue : 0;
              let entry: ToolCall | undefined = toolCallAcc.get(index);
              if (entry === undefined) {
                entry = new ToolCall('', '', '');
                toolCallAcc.set(index, entry);
              }
              const idValue: Object | undefined = call['id'];
              if (typeof idValue === 'string' && idValue.length > 0) {
                entry.id = idValue;
              }
              const fnValue: Object | undefined = call['function'];
              if (fnValue !== undefined) {
                const fn: Record<string, Object> = fnValue as Record<string, Object>;
                const nameValue: Object | undefined = fn['name'];
                if (typeof nameValue === 'string' && nameValue.length > 0) {
                  entry.name = nameValue;
                }
                const argValue: Object | undefined = fn['arguments'];
                if (typeof argValue === 'string') {
                  entry.argumentsJson += argValue;
                }
              }
            }
          }
        } catch (err) {
          const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
          console.warn(`[DeepSeekLlm] chunk parse failed (${reason}): ${payload.substring(0, 80)}`);
        }
      }
    });

    request.on('dataEnd', () => {
      finishOnce();
    });

    const body: Record<string, Object> = {
      'model': model,
      'messages': DeepSeekLlm.toApiMessages(turns),
      'stream': true,
      'temperature': 0.8,
      // 实时语音对话必须关掉思考：默认思考会产生 reasoning_content，
      // 正文要等它想完才出，首字直接慢几百毫秒到几秒
      'reasoning_effort': 'none'
    };
    if (tools.length > 0) {
      body['tools'] = tools;
      body['tool_choice'] = 'auto';
    }

    requestStartAt = Date.now();
    console.info(`[DeepSeekLlm] request start turns=${turns.length} tools=${tools.length}`);
    request.requestInStream(DeepSeekConfig.chatUrl(), {
      method: http.RequestMethod.POST,
      header: {
        'Content-Type': 'application/json',
        'Authorization': `Bearer ${DeepSeekConfig.API_KEY}`
      },
      extraData: JSON.stringify(body),
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: DeepSeekConfig.CONNECT_TIMEOUT_MS,
      readTimeout: DeepSeekConfig.READ_TIMEOUT_MS
    }).then((code: number) => {
      console.info(`[DeepSeekLlm] request done code=${code}`);
      if (code !== 200 && !handle.isAborted()) {
        onError(`http ${code}`);
      }
    }).catch((err: Error) => {
      console.error(`[DeepSeekLlm] request failed: ${err.message}`);
      if (!handle.isAborted()) {
        onError(err.message);
      }
    });

    return handle;
  }
}