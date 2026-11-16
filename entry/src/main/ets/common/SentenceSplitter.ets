/**
 * 句子切分：对齐 ten4j 的 `SentenceProcessor`。
 *
 * 关键在标点集合——连逗号、冒号、分号都算切分点，所以每块都很短，
 * 首块能立刻送去合成，不需要任何"字数阈值"之类的兜底。
 */
export class SentenceSplitter {
  private static readonly PUNCTUATION: Array<string> = [
    ',', '，', ';', '；', ':', '：',
    '.', '。', '!', '！', '?', '？',
    '~', '～'
  ];

  private buffer: string = '';

  static isPunctuation(ch: string): boolean {
    return SentenceSplitter.PUNCTUATION.includes(ch);
  }

  /** 是否是纯标点（没有语义字符）。 */
  static isPurePunctuation(text: string): boolean {
    const trimmed: string = text.trim();
    if (trimmed.length === 0) {
      return true;
    }
    for (let i = 0; i < trimmed.length; i++) {
      if (!SentenceSplitter.isPunctuation(trimmed.charAt(i))) {
        return false;
      }
    }
    return true;
  }

  /** 灌入增量文本，返回本次能切出的完整句子。 */
  push(fragment: string): Array<string> {
    this.buffer += fragment;
    const sentences: Array<string> = [];
    let start: number = 0;

    for (let i = 0; i < this.buffer.length; i++) {
      const ch: string = this.buffer.charAt(i);
      if (!SentenceSplitter.isPunctuation(ch)) {
        continue;
      }
      const sentence: string = this.buffer.substring(start, i + 1).trim();
      if (sentence.length > 0) {
        sentences.push(sentence);
      }
      start = i + 1;
    }

    this.buffer = this.buffer.substring(start);
    return sentences;
  }

  /** 流结束时交出残留片段。 */
  flush(): string {
    const rest: string = this.buffer.trim();
    this.buffer = '';
    return rest;
  }

  reset(): void {
    this.buffer = '';
  }
}
