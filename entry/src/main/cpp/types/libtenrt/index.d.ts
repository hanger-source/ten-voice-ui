/**
 * libtenrt.so
 *
 * 采集侧：analyze 返回打包整数（level*10+event），零分配；
 * 播放侧：audioWrite / audioReadInto 就是 TTS 音频的环形缓冲，
 *         由系统 writeData 回调驱动取数，播放节奏不再跟网络到达节奏走。
 */
export declare function analyze(buffer: ArrayBuffer): number;
export declare function computeLevel(buffer: ArrayBuffer): number;
export declare function resetVad(): void;

export declare function audioWrite(buffer: ArrayBuffer): number;
export declare function audioReadInto(buffer: ArrayBuffer): number;
export declare function audioAvailable(): number;
export declare function audioClear(): void;
