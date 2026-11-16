import { runScript } from 'libtenrt.so';

/**
 * JSVM 脚本执行（C 层实现）。
 *
 * 这是端侧真正的动态执行能力：模型可以现场写一段 JS 完成计算、
 * 文本处理、逻辑编排，而不是只能调预定义工具。
 */
export class TenScript {
  /** 执行 JS，返回结果字符串；失败返回 "ERR: ..."。 */
  static run(code: string, sandboxRoot: string = ''): string {
    try {
      const result: string = runScript(code, sandboxRoot);
      console.info(`[TenScript] ran ${code.length} chars -> ${result.length} chars`);
      return result;
    } catch (err) {
      const reason: string = err instanceof Error ? err.message : JSON.stringify(err);
      console.error(`[TenScript] failed: ${reason}`);
      return `ERR: ${reason}`;
    }
  }
}
