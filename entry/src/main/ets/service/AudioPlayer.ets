import { audio } from '@kit.AudioKit';

import { TenNativeAudio } from './TenNativeAudio';

/**
 * PCM 播放器。
 *
 * 数据路径全部在 C 里：
 *   TTS chunk → audioWrite（写环形缓冲，立即返回）
 *   系统 writeData 回调 → audioReadInto（直接从缓冲填进系统 buffer）
 *
 * 好处：播放节奏由系统回调驱动，不再跟着网络 chunk 的到达节奏走；
 * 打断只需要 audioClear（清缓冲）+ pause，都是纯内存/单次系统调用。
 */
export class AudioPlayer {
  private renderer: audio.AudioRenderer | null = null;
  private ready: boolean = false;
  private playingUntil: number = 0;
  private generation: number = 0;
  /** pause 之后渲染器停在 PAUSED，下次播放前必须重新 start，否则永远不出声。 */
  private paused: boolean = false;
  private native: TenNativeAudio = TenNativeAudio.get();
  private playbackLevel: number = 0;
  private lastSoundAt: number = 0;

  private onWriteData = (buffer: ArrayBuffer): void => {
    this.native.audioReadInto(buffer);
    this.playbackLevel = this.native.computeLevel(buffer);
    if (this.playbackLevel > 0) {
      this.lastSoundAt = Date.now();
    }
  };

  async init(): Promise<boolean> {
    if (this.ready) {
      return true;
    }
    try {
      const streamInfo: audio.AudioStreamInfo = {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_24000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      };
      const rendererInfo: audio.AudioRendererInfo = {
        usage: audio.StreamUsage.STREAM_USAGE_VOICE_COMMUNICATION,
        rendererFlags: 0
      };
      const options: audio.AudioRendererOptions = {
        streamInfo: streamInfo,
        rendererInfo: rendererInfo
      };
      this.renderer = await audio.createAudioRenderer(options);
      // 由系统节奏驱动取数：缓冲空了就自动填静音，不会断音
      this.renderer.on('writeData', this.onWriteData);
      await this.renderer.start();
      this.ready = true;
      console.info('[AudioPlayer] renderer ready (writeData mode)');
      return true;
    } catch (err) {
      console.error(`[AudioPlayer] create renderer failed: ${JSON.stringify(err)}`);
      this.ready = false;
      return false;
    }
  }

  isReady(): boolean {
    return this.ready;
  }

  getLevel(): number {
    return this.playbackLevel;
  }

  /** 连接语句中的短静音，不把每个音节都当成一次播放的开始和结束。 */
  hasRecentSound(): boolean {
    return !this.paused && Date.now() - this.lastSoundAt < 800;
  }

  /** 缓冲里还有多少未播字节。 */
  get buffered(): number {
    return this.native.audioAvailable();
  }

  /** 是否还在出声：按已写入音频的时长推算。 */
  isPlaying(): boolean {
    return Date.now() < this.playingUntil || this.buffered > 0;
  }

  /** 写入待播 PCM：纯 C 环形缓冲，立即返回；必要时把暂停的渲染器拉起来。 */
  play(pcm: ArrayBuffer): void {
    if (!this.ready || pcm.byteLength === 0) {
      return;
    }
    this.resumeIfPaused();
    const written: number = this.native.audioWrite(pcm);
    if (written === 0) {
      console.warn('[AudioPlayer] playback buffer full, frame dropped');
      return;
    }
    const durationMs: number = (pcm.byteLength / 2 / 24000) * 1000;
    const base: number = Math.max(Date.now(), this.playingUntil);
    this.playingUntil = base + durationMs;
  }

  /** 打断：清空 C 缓冲 + 暂停渲染器。下次 play 会自动恢复。 */
  interrupt(): void {
    this.generation += 1;
    this.playingUntil = 0;
    this.playbackLevel = 0;
    this.lastSoundAt = 0;
    this.native.audioClear();
    if (this.renderer !== null && !this.paused) {
      this.paused = true;
      this.renderer.pause().catch((err: Object) => {
        // 已经是暂停态时会返回 Illegal state，属于预期，不重复打日志
        console.info(`[AudioPlayer] paused (${JSON.stringify(err)})`);
      });
    }
  }

  /** 从暂停态恢复：写数据前调用，保证渲染器在 running。 */
  private resumeIfPaused(): void {
    if (!this.paused || this.renderer === null) {
      return;
    }
    this.paused = false;
    this.renderer.start().then(() => {
      console.info('[AudioPlayer] resumed');
    }).catch((err: Object) => {
      console.error(`[AudioPlayer] resume failed: ${JSON.stringify(err)}`);
    });
  }

  async release(): Promise<void> {
    this.ready = false;
    this.generation += 1;
    this.playingUntil = 0;
    this.playbackLevel = 0;
    this.lastSoundAt = 0;
    this.native.audioClear();
    if (this.renderer !== null) {
      try {
        this.renderer.off('writeData');
        await this.renderer.stop();
        await this.renderer.release();
      } catch (err) {
        console.warn(`[AudioPlayer] release failed: ${JSON.stringify(err)}`);
      }
      this.renderer = null;
    }
  }
}
