import { speechRecognizer } from '@kit.CoreSpeechKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * 鸿蒙系统 ASR（Core Speech Kit，离线）的封装。
 *
 * recognitionMode = 1：由应用 writeAudio 喂音频。
 * 这样音频帧可以从图里的「音频输入扩展」流过来，而不是绕开图直接调 ASR。
 *
 * enablePartialResult：蹦字模式，onResult 持续给中间结果——
 * 它是"开口即打断"的判决源，不用等一整句识别完。
 */
export class HarmonyAsr {
  private engine: speechRecognizer.SpeechRecognitionEngine | null = null;
  private ready: boolean = false;
  private listening: boolean = false;
  private sessionId: string = '';
  private sessionSeq: number = 0;
  /** 连续出错次数：超过上限就停止重启，避免无限风暴。 */
  private errorStreak: number = 0;
  /** 最后一次拿到识别结果的时间；长语音会话静默失效时用来触发重建。 */
  private lastResultAt: number = 0;
  private watchdogTimer: number = -1;
  private restartTimer: number = -1;
  private stopped: boolean = false;
  private paused: boolean = false;

  private onPartial: ((text: string) => void) | null = null;
  private onFinal: ((text: string) => void) | null = null;
  private onError: ((reason: string) => void) | null = null;

  async init(onPartial: (text: string) => void, onFinal: (text: string) => void,
    onError: (reason: string) => void): Promise<boolean> {
    this.onPartial = onPartial;
    this.onFinal = onFinal;
    this.onError = onError;

    // 引擎创建可能因为系统侧临时资源不足超时，重试几次
    for (let attempt = 1; attempt <= 3; attempt++) {
      const ok: boolean = await this.createEngineOnce();
      if (ok) {
        return true;
      }
      console.warn(`[HarmonyASR] createEngine attempt ${attempt} failed, retrying`);
      await new Promise<void>((resolve: () => void) => {
        setTimeout(resolve, 1000 * attempt);
      });
    }
    return false;
  }

  private async createEngineOnce(): Promise<boolean> {
    try {
      const params: speechRecognizer.CreateEngineParams = {
        language: 'zh-CN',
        online: 1,
        extraParams: {
          'locate': 'CN',
          // 长语音模式：一次会话可持续 8 小时，不需要每句话结束就重启。
          // 短语音模式每句 onComplete 后都要重开会话，极易触发引擎侧异常。
          'recognizerMode': 'long'
        }
      };
      this.engine = await speechRecognizer.createEngine(params);
      this.engine.setListener({
        onStart: (sessionId: string, eventMessage: string) => {
          console.info(`[HarmonyASR] onStart ${sessionId}`);
        },
        onEvent: (sessionId: string, eventCode: number, eventMessage: string) => {
          console.debug(`[HarmonyASR] onEvent ${eventCode} ${eventMessage}`);
        },
        onResult: (sessionId: string, result: speechRecognizer.SpeechRecognitionResult) => {
          if (sessionId !== this.sessionId || !this.listening || this.paused || this.stopped) {
            return;
          }
          const text: string = result.result;
          if (text.length === 0) {
            return;
          }
          if (result.isFinal) {
            const handler = this.onFinal;
            if (handler !== null) {
              handler(text);
            }
          } else {
            const handler = this.onPartial;
            if (handler !== null) {
              handler(text);
            }
          }
        },
        onComplete: (sessionId: string, eventMessage: string) => {
          if (sessionId !== this.sessionId || this.paused || this.stopped) {
            return;
          }
          console.info(`[HarmonyASR] onComplete ${sessionId}`);
          this.listening = false;
          this.errorStreak = 0;
          this.lastResultAt = Date.now();
          // 短语音模式：一句说完会话结束，稍等一点再重开，保持"一直在听"
          this.scheduleRestart(120);
        },
        onError: (sessionId: string, errorCode: number, errorMessage: string) => {
          if (sessionId !== this.sessionId || this.paused || this.stopped) {
            return;
          }
          // 1002200010 = 音频先于 onStart 到达的首帧竞态：会话随后会正常起来，
          // 既不算失败也不能重启，否则又是一次无谓的重开会话。
          if (errorCode === 1002200010) {
            console.warn(`[HarmonyASR] early frame ignored: ${errorMessage}`);
            return;
          }
          this.listening = false;
          this.errorStreak += 1;
          console.error(`[HarmonyASR] onError ${errorCode} ${errorMessage} streak=${this.errorStreak}`);
          const handler = this.onError;
          if (handler !== null) {
            handler(`${errorCode}: ${errorMessage}`);
          }
          if (this.errorStreak > 5) {
            // 连续失败通常是引擎侧异常，继续重启只会把引擎打成 busy
            console.error('[HarmonyASR] too many consecutive errors, stop auto restart');
            return;
          }
          this.scheduleRestart(300 * this.errorStreak);
        }
      });
      this.ready = true;
    this.startWatchdog();
      console.info('[HarmonyASR] engine ready');
      return true;
    } catch (err) {
      const error = err as BusinessError;
      console.error(`[HarmonyASR] createEngine failed: ${error.code} ${error.message}`);
      this.ready = false;
      return false;
    }
  }

  isReady(): boolean {
    return this.ready;
  }

  isListening(): boolean {
    return this.listening;
  }

  /**
   * 长语音会话会在多次识别后静默失效（没有 onComplete、没有 onError，
   * 但也不再产生 partial/final）。超过 20 秒没有任何结果就重建会话。
   */
  private startWatchdog(): void {
    if (this.watchdogTimer !== -1) {
      return;
    }
    this.lastResultAt = Date.now();
    this.watchdogTimer = setInterval(() => {
      if (!this.listening || this.engine === null || this.stopped) {
        return;
      }
      const idleMs: number = Date.now() - this.lastResultAt;
      if (idleMs > 20000) {
        console.warn(`[HarmonyASR] session silent for ${Math.round(idleMs / 1000)}s, rebuild`);
        this.lastResultAt = Date.now();
        this.restartSession();
      }
    }, 8000);
  }

  /** 强制重建当前会话（保留引擎）。 */
  private restartSession(): void {
    const engine: speechRecognizer.SpeechRecognitionEngine | null = this.engine;
    if (engine === null) {
      return;
    }
    this.listening = false;
    try {
      engine.finish(this.sessionId);
      console.info('[HarmonyASR] session finished for rebuild');
    } catch (err) {
      console.info(`[HarmonyASR] rebuild finish threw: ${JSON.stringify(err)}`);
    }
    this.scheduleRestart(300);
  }

  /** 延迟重启，避免在错误回调里同步递归。 */
  private scheduleRestart(delayMs: number): void {
    if (this.stopped || this.paused) {
      return;
    }
    if (this.restartTimer !== -1) {
      clearTimeout(this.restartTimer);
    }
    this.restartTimer = setTimeout(() => {
      this.restartTimer = -1;
      this.startSession();
    }, delayMs);
  }

  startSession(): void {
    if (!this.ready || this.engine === null || this.listening || this.stopped || this.paused) {
      return;
    }
    this.sessionSeq += 1;
    this.sessionId = `asr-${this.sessionSeq}`;
    try {
      this.engine.startListening({
        sessionId: this.sessionId,
        audioInfo: {
          audioType: 'pcm',
          sampleRate: 16000,
          soundChannel: 1,
          sampleBit: 16
        },
        extraParams: {
          // 1 = 由应用 writeAudio 喂音频（音频帧来自图里的音频输入扩展）
          'recognitionMode': 1,
          'vadBegin': 2000,
          'maxAudioDuration': 8 * 60 * 60 * 1000,
          'recognizerOption': {
            'enablePartialResult': true
          }
        }
      });
      this.listening = true;
      this.errorStreak = 0;
      console.info(`[HarmonyASR] listening ${this.sessionId}`);
    } catch (err) {
      const error = err as BusinessError;
      console.error(`[HarmonyASR] startListening failed: ${error.code} ${error.message}`);
    }
  }

  pauseSession(): void {
    this.paused = true;
    if (this.restartTimer !== -1) {
      clearTimeout(this.restartTimer);
      this.restartTimer = -1;
    }
    const sessionId: string = this.sessionId;
    const wasListening: boolean = this.listening;
    this.sessionId = '';
    this.listening = false;
    if (this.engine !== null && wasListening) {
      this.engine.cancel(sessionId);
    }
    console.info(`[HarmonyASR] paused ${sessionId}`);
  }

  resumeSession(): void {
    this.paused = false;
    this.startSession();
  }

  /** 图里流下来的音频帧直接喂给引擎。 */
  writeAudio(pcm: Uint8Array): void {
    if (this.engine === null || !this.listening) {
      return;
    }
    try {
      this.engine.writeAudio(this.sessionId, pcm);
    } catch (err) {
      console.warn(`[HarmonyASR] writeAudio failed: ${JSON.stringify(err)}`);
    }
  }

  /** 丢弃当前会话并重开（用于打断后清掉半句上下文）。 */
  cancelAndRestart(): void {
    if (this.engine !== null && this.listening) {
      try {
        this.engine.cancel(this.sessionId);
      } catch (err) {
        console.warn(`[HarmonyASR] cancel failed: ${JSON.stringify(err)}`);
      }
    }
    this.listening = false;
    this.startSession();
  }

  shutdown(): void {
    this.stopped = true;
    if (this.watchdogTimer !== -1) {
      clearInterval(this.watchdogTimer);
      this.watchdogTimer = -1;
    }
    if (this.restartTimer !== -1) {
      clearTimeout(this.restartTimer);
      this.restartTimer = -1;
    }
    if (this.engine !== null) {
      try {
        if (this.listening) {
          this.engine.cancel(this.sessionId);
        }
        this.engine.shutdown();
      } catch (err) {
        console.warn(`[HarmonyASR] shutdown failed: ${JSON.stringify(err)}`);
      }
      this.engine = null;
    }
    this.ready = false;
    this.listening = false;
  }
}
