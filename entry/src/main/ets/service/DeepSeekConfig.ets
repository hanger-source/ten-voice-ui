import { DeepSeekLocalConfig } from './DeepSeekLocalConfig';

/**
 * DeepSeek 接入配置。
 * 端侧直接把 key 写在包里只能用于演示；正式产品必须走服务端换票。
 */
export class DeepSeekConfig {
  static readonly BASE_URL: string = 'https://api.deepseek.com';
  static readonly API_KEY: string = DeepSeekLocalConfig.API_KEY;

  static readonly CHAT_PATH: string = '/v1/chat/completions';
  static readonly TTS_PATH: string = '/v1/tools/tts';
  static readonly ASR_PATH: string = '/v1/tools/asr';
  static readonly SEARCH_PATH: string = '/v1/tools/search';

  /** 实测该 key 可用 deepseek-flash；另一档是 deepseek-v4-pro。 */
  static readonly DEFAULT_MODEL: string = 'deepseek-flash';
  static readonly TTS_VOICE: string = 'stella';

  static readonly CONNECT_TIMEOUT_MS: number = 15000;
  static readonly READ_TIMEOUT_MS: number = 120000;

  static chatUrl(): string {
    return `${DeepSeekConfig.BASE_URL}${DeepSeekConfig.CHAT_PATH}`;
  }

  static ttsUrl(): string {
    return `${DeepSeekConfig.BASE_URL}${DeepSeekConfig.TTS_PATH}`;
  }

  static searchUrl(): string {
    return `${DeepSeekConfig.BASE_URL}${DeepSeekConfig.SEARCH_PATH}`;
  }

  static asrUrl(): string {
    return `${DeepSeekConfig.BASE_URL}${DeepSeekConfig.ASR_PATH}`;
  }
}

export class ChatTurn {
  role: string;
  content: string;
  /** assistant 消息里的工具调用定义（OpenAI 兼容格式）。 */
  toolCalls: Array<Record<string, Object>> | null;
  /** role='tool' 时对应的调用 id。 */
  toolCallId: string;

  constructor(role: string, content: string) {
    this.role = role;
    this.content = content;
    this.toolCalls = null;
    this.toolCallId = '';
  }

  static toolResult(toolCallId: string, content: string): ChatTurn {
    const turn: ChatTurn = new ChatTurn('tool', content);
    turn.toolCallId = toolCallId;
    return turn;
  }
}
