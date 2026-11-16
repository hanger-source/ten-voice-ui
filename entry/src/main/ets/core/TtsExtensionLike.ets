/**
 * TTS 扩展契约：系统 TTS 和云端 TTS 都实现它，运行时只依赖这组行为。
 */
export interface TtsExtensionLike {
  /** 是否还有未合成完的文本。 */
  isBusy(): boolean;

  /** 最近一次送去合成的文本，供回声判定用。 */
  getSpokenText(): string;

  /** 同步打断：丢弃排队组并终止在途请求。 */
  interruptNow(): void;
}
