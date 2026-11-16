/**
 * libtenrt.so
 *
 * 采集侧：analyze 返回打包整数（level*10+event），零分配；
 * 播放侧：audioWrite / audioReadInto 是 TTS 音频的环形缓冲；
 * 脚本侧：runScript 用 JSVM 执行动态 JS（Pi Agent 的脚本能力）。
 */
export declare function analyze(buffer: ArrayBuffer): number;
export declare function computeLevel(buffer: ArrayBuffer): number;
export declare function resetVad(): void;

export declare function audioWrite(buffer: ArrayBuffer): number;
export declare function audioReadInto(buffer: ArrayBuffer): number;
export declare function audioAvailable(): number;
export declare function audioClear(): void;

/** 执行一段 JS，返回结果字符串；出错返回 "ERR: ..."。 */
export declare function runScript(code: string, sandboxRoot: string): string;
