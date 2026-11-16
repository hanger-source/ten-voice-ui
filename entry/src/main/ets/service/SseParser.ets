import { util } from '@kit.ArkTS';

/**
 * SSE 增量解析：处理跨 chunk 的半个事件和多字节字符。
 * 只做协议层，不认识业务字段。
 */
export class SseParser {
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });
  private buffer: string = '';
  private finished: boolean = false;

  reset(): void {
    this.buffer = '';
    this.finished = false;
    this.decoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });
  }

  isFinished(): boolean {
    return this.finished;
  }

  /** 喂入一段字节，返回本次解析出的完整 SSE 事件块。 */
  feed(chunk: ArrayBuffer): Array<string> {
    const bytes: Uint8Array = new Uint8Array(chunk);
    let text: string = '';
    try {
      text = this.decoder.decodeToString(bytes, { stream: true });
    } catch (err) {
      console.error(`[SseParser] decode failed: ${JSON.stringify(err)}`);
      return [];
    }
    this.buffer += text;

    const events: Array<string> = [];
    let idx: number = this.findBoundary();
    while (idx >= 0) {
      const block: string = this.buffer.substring(0, idx);
      this.buffer = this.buffer.substring(idx + 2);
      if (block.length > 0) {
        events.push(block);
      }
      idx = this.findBoundary();
    }
    return events;
  }

  private findBoundary(): number {
    const lf: number = this.buffer.indexOf('\n\n');
    const crlf: number = this.buffer.indexOf('\r\n\r\n');
    if (lf < 0 && crlf < 0) {
      return -1;
    }
    if (lf < 0) {
      return crlf;
    }
    if (crlf < 0) {
      return lf;
    }
    return Math.min(lf, crlf) === lf ? lf : crlf;
  }

  /** 从事件块里取 data 负载；遇到 [DONE] 置结束位。 */
  static extractData(block: string): string | null {
    const lines: Array<string> = block.split('\n');
    const payload: Array<string> = [];
    for (const raw of lines) {
      const line: string = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
      if (line.startsWith('data:')) {
        payload.push(line.substring(5).trim());
      }
    }
    if (payload.length === 0) {
      return null;
    }
    return payload.join('\n');
  }

  markFinished(): void {
    this.finished = true;
  }
}
