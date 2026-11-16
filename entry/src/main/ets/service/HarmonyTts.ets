import { textToSpeech } from '@kit.CoreSpeechKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * 鸿蒙系统 TTS 的流式封装（Core Speech Kit）。
 *
 * 用系统的离线合成，而不是云 TTS：本地合成没有网络 RTT，
 * onData 逐块返回 PCM，正好是数据面里的 AUDIO packet 来源。
 *
 * playType=1 表示"只合成不播放"，音频交回应用自己播——
 * 这样打断时能同时停合成（stop）和清播放缓冲，粒度更细。
 */
export class HarmonyTts {
  private engine: textToSpeech.TextToSpeechEngine | null = null;
  private ready: boolean = false;
  private currentRequestId: string = '';
  private seq: number = 0;
  private audioChunks: number = 0;
  /** 连续合成失败次数：超过阈值就重建引擎（引擎进了坏状态不会自己好）。 */
  private errorStreak: number = 0;
  private rebuilding: boolean = false;
  private stopped: boolean = false;
  /** 合成语种，由图的节点属性决定。 */
  private language: string = 'zh-CN';

  private onAudio: ((pcm: ArrayBuffer) => void) | null = null;
  private onDone: (() => void) | null = null;
  private onError: ((reason: string) => void) | null = null;

  async init(language: string): Promise<boolean> {
    if (this.ready) {
      return true;
    }
    this.language = language;
    try {
      const params: textToSpeech.CreateEngineParams = {
        language: this.language,
        person: 0,
        online: 1,
        extraParams: {
          'style': 'interaction-broadcast',
          'locate': 'CN',
          'name': 'HarmonyTTS'
        }
      };
      this.engine = await textToSpeech.createEngine(params);
      this.engine.setListener({
        onStart: (requestId: string, response: textToSpeech.StartResponse) => {
          console.info(`[HarmonyTTS] onStart ${requestId}`);
        },
        onData: (requestId: string, audio: ArrayBuffer, response: textToSpeech.SynthesisResponse) => {
          if (this.audioChunks < 3) {
            console.info(`[HarmonyTTS] onData ${requestId} bytes=${audio.byteLength} ` +
              `seq=${response.sequence} type=${response.audioType}`);
            this.audioChunks++;
          }
          const target = this.onAudio;
          if (target !== null && audio.byteLength > 0) {
            target(audio);
          }
        },
        onComplete: (requestId: string, response: textToSpeech.CompleteResponse) => {
          console.info(`[HarmonyTTS] onComplete ${requestId}`);
          this.errorStreak = 0;
          const done = this.onDone;
          this.onAudio = null;
          this.onDone = null;
          this.onError = null;
          this.currentRequestId = '';
          if (done !== null) {
            done();
          }
        },
        onStop: (requestId: string, response: textToSpeech.StopResponse) => {
          console.info(`[HarmonyTTS] onStop ${requestId}`);
        },
        onError: (requestId: string, errorCode: number, errorMessage: string) => {
          this.errorStreak += 1;
          console.error(`[HarmonyTTS] onError ${requestId} ${errorCode} ${errorMessage} streak=${this.errorStreak}`);
          const handler = this.onError;
          this.onAudio = null;
          this.onDone = null;
          this.onError = null;
          this.currentRequestId = '';
          if (handler !== null) {
            handler(`${errorCode}: ${errorMessage}`);
          }
          // 连续失败说明引擎状态已经坏了，重建一次
          if (this.errorStreak >= 3) {
            this.rebuildEngine();
          }
        }
      });
      this.ready = true;
      console.info('[HarmonyTTS] engine ready');
      return true;
    } catch (err) {
      const error = err as BusinessError;
      console.error(`[HarmonyTTS] createEngine failed: ${error.code} ${error.message}`);
      this.ready = false;
      return false;
    }
  }

  isReady(): boolean {
    return this.ready;
  }

  /**
   * 引擎进了坏状态时重建。
   * 对应 ASR 那边的退避重启——TTS 不会自己恢复，只能换一个引擎实例。
   */
  private async rebuildEngine(): Promise<void> {
    if (this.rebuilding || this.stopped) {
      return;
    }
    this.rebuilding = true;
    console.warn('[HarmonyTTS] engine looks broken, rebuilding');
    this.shutdown();
    this.stopped = false;
    this.errorStreak = 0;
    const ok: boolean = await this.init(this.language);
    this.rebuilding = false;
    console.info(`[HarmonyTTS] rebuild ${ok ? 'succeeded' : 'failed'}`);
  }

  /**
   * 合成一句话并把音频块逐个交出去。
   * 系统引擎一次只能处理一个请求，所以这里天然串行——但它是本地合成，
   * 没有网络 RTT，串行代价远小于云 TTS。
   */
  speak(text: string, onAudio: (pcm: ArrayBuffer) => void, onDone: () => void,
    onError: (reason: string) => void): void {
    if (!this.ready || this.engine === null) {
      onError('tts engine not ready');
      return;
    }
    this.seq += 1;
    this.currentRequestId = `req-${this.seq}`;
    this.onAudio = onAudio;
    this.onDone = onDone;
    this.onError = onError;
    try {
      this.engine.speak(text, {
        requestId: this.currentRequestId,
        extraParams: {
          'queueMode': 1,
          'speed': 1.0,
          'volume': 2.0,
          'pitch': 1.0,
          'languageContext': 'zh-CN',
          'audioType': 'pcm',
          // 0 = 仅合成、通过 onData 返回音频流（走管道自己播）
          // 1 = 合成并播报、不返回音频流（默认值，会把帧挡在应用之外）
          'playType': 0,
          // 1 = 抢占模式：新请求立即打断正在播的旧请求
          'soundChannel': 3
        }
      });
    } catch (err) {
      const error = err as BusinessError;
      this.onAudio = null;
      this.onDone = null;
      this.onError = null;
      onError(`${error.code}: ${error.message}`);
    }
  }

  /** 打断：系统同时停止合成与播报。 */
  stop(): void {
    if (this.engine !== null) {
      try {
        this.engine.stop();
      } catch (err) {
        console.warn(`[HarmonyTTS] stop failed: ${JSON.stringify(err)}`);
      }
    }
    this.onAudio = null;
    this.onDone = null;
    this.onError = null;
    this.currentRequestId = '';
  }

  shutdown(): void {
    this.stopped = true;
    this.stop();
    if (this.engine !== null) {
      try {
        this.engine.shutdown();
      } catch (err) {
        console.warn(`[HarmonyTTS] shutdown failed: ${JSON.stringify(err)}`);
      }
      this.engine = null;
    }
    this.ready = false;
  }
}
