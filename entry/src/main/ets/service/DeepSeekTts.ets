import { http } from '@kit.NetworkKit';

import { DeepSeekConfig } from './DeepSeekConfig';

/** 一次合成请求的句柄，用于打断。 */
export class DeepSeekTtsHandle {
  private request: http.HttpRequest | null = null;
  private aborted: boolean = false;

  attach(request: http.HttpRequest): void {
    this.request = request;
  }

  abort(): void {
    if (this.aborted) {
      return;
    }
    this.aborted = true;
    const request: http.HttpRequest | null = this.request;
    this.request = null;
    if (request !== null) {
      try {
        request.destroy();
      } catch (err) {
        console.info(`[DeepSeekTTS] destroy ignored: ${JSON.stringify(err)}`);
      }
    }
  }

  isAborted(): boolean {
    return this.aborted;
  }
}

/**
 * DeepSeek 官方语音合成（https://api-docs.deepseek.com/zh-cn/guides/tts/）。
 *
 * 整段合成：文本一次发完，音频边合成边在响应体里流式返回。
 * format=pcm 时输出 **24kHz / 16bit / 单声道** 裸 PCM。
 * 音色：stella（女声）/ tide（男声）。
 */
export class DeepSeekTts {
  static synthesize(text: string, voiceId: string,
    onAudio: (pcm: ArrayBuffer) => void,
    onDone: () => void,
    onError: (reason: string) => void): DeepSeekTtsHandle {
    const handle: DeepSeekTtsHandle = new DeepSeekTtsHandle();
    const request: http.HttpRequest = http.createHttp();
    handle.attach(request);

    let finished: boolean = false;
    let firstChunkAt: number = 0;
    const startedAt: number = Date.now();

    const finish = (): void => {
      if (finished || handle.isAborted()) {
        return;
      }
      finished = true;
      onDone();
    };

    request.on('dataReceive', (chunk: ArrayBuffer) => {
      if (handle.isAborted()) {
        return;
      }
      if (chunk.byteLength === 0) {
        return;
      }
      if (firstChunkAt === 0) {
        firstChunkAt = Date.now();
        console.info(`[DeepSeekTTS] first audio after ${firstChunkAt - startedAt}ms`);
      }
      onAudio(chunk);
    });

    request.on('dataEnd', () => {
      finish();
    });

    const body: Record<string, Object> = {};
    body['text'] = text;
    body['voice_id'] = voiceId;
    body['format'] = 'pcm';
    body['filter_markdown'] = true;

    console.info(`[DeepSeekTTS] request chars=${text.length} voice=${voiceId}`);
    request.requestInStream(DeepSeekConfig.ttsUrl(), {
      method: http.RequestMethod.POST,
      header: {
        'Content-Type': 'application/json',
        'Authorization': `Bearer ${DeepSeekConfig.API_KEY}`
      },
      extraData: JSON.stringify(body),
      // 音频是二进制，必须用 ARRAY_BUFFER，否则会按字符串解码把数据毁掉
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: DeepSeekConfig.CONNECT_TIMEOUT_MS,
      readTimeout: DeepSeekConfig.READ_TIMEOUT_MS
    }).then((code: number) => {
      if (handle.isAborted()) {
        return;
      }
      console.info(`[DeepSeekTTS] done code=${code} cost=${Date.now() - startedAt}ms`);
      if (code !== 200) {
        onError(`http ${code}`);
      }
    }).catch((err: Error) => {
      if (handle.isAborted()) {
        return;
      }
      if (finished) {
        return;
      }
      console.error(`[DeepSeekTTS] request failed: ${err.message}`);
      onError(err.message);
    });

    return handle;
  }
}
