import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * 麦克风采集：只负责拿 16k/16bit/mono PCM，不做判断。
 * 采集是图里的一个节点，帧从它流向 ASR 节点。
 */
export class AudioCapture {
  private capturer: audio.AudioCapturer | null = null;
  private running: boolean = false;

  async start(onFrame: (pcm: ArrayBuffer) => void): Promise<boolean> {
    if (this.running) {
      return true;
    }
    try {
      const options: audio.AudioCapturerOptions = {
        streamInfo: {
          samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
          channels: audio.AudioChannel.CHANNEL_1,
          sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
        },
        capturerInfo: {
          // 必须是 VOICE_COMMUNICATION：只有通话场景系统才启用 AEC/ANS/AGC，
          // 否则会把自己的播报收回来，触发自激打断
          source: audio.SourceType.SOURCE_TYPE_VOICE_COMMUNICATION,
          capturerFlags: 0
        }
      };
      this.capturer = await audio.createAudioCapturer(options);
      this.capturer.on('readData', (buffer: ArrayBuffer) => {
        if (buffer.byteLength > 0) {
          onFrame(buffer);
        }
      });
      await this.capturer.start();
      this.running = true;
      console.info('[AudioCapture] started 16k/mono');
      return true;
    } catch (err) {
      const error = err as BusinessError;
      console.error(`[AudioCapture] start failed: ${error.code} ${error.message}`);
      this.running = false;
      return false;
    }
  }

  isRunning(): boolean {
    return this.running;
  }

  async pause(): Promise<void> {
    if (this.capturer === null || !this.running) {
      return;
    }
    await this.capturer.stop();
    this.running = false;
    console.info(`[AudioCapture] paused state=${this.capturer.state}`);
  }

  async resume(): Promise<void> {
    if (this.capturer === null) {
      throw new Error('AudioCapturer has not been created');
    }
    if (this.running) {
      return;
    }
    await this.capturer.start();
    this.running = true;
    console.info(`[AudioCapture] resumed state=${this.capturer.state}`);
  }

  async stop(): Promise<void> {
    if (this.capturer === null) {
      return;
    }
    try {
      await this.capturer.stop();
      await this.capturer.release();
    } catch (err) {
      console.warn(`[AudioCapture] stop failed: ${JSON.stringify(err)}`);
    }
    this.capturer = null;
    this.running = false;
  }
}
