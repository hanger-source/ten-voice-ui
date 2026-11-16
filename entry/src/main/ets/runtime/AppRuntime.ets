import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';

import { GraphDef, GraphRuntime } from '../core/GraphRuntime';
import { GraphLoader } from '../core/GraphLoader';
import { InterruptionState } from '../core/InterruptionState';
import { TenExtension } from '../core/Extension';
import { DeepSeekLlmExtension } from '../extensions/DeepSeekLlmExtension';
import { HarmonyAsrExtension } from '../extensions/HarmonyAsrExtension';
import { AgentExtension } from '../extensions/AgentExtension';
import { DeepSeekTtsExtension } from '../extensions/DeepSeekTtsExtension';
import { TaskExtension } from '../extensions/TaskExtension';
import { RunScriptTool } from '../extensions/tools/RunScriptTool';
import { TenTool } from '../core/ToolRegistry';
import { ToolCatalog } from '../core/ToolCatalog';
import { TenScript } from '../service/TenScript';
import { AgentCapability } from '../core/AgentCapability';
import { HarmonyTtsExtension } from '../extensions/HarmonyTtsExtension';
import { TtsExtensionLike } from '../core/TtsExtensionLike';
import { MicExtension } from '../extensions/MicExtension';
import { UiBridgeExtension, UiSink } from '../extensions/UiBridgeExtension';
import { AudioPlayer } from '../service/AudioPlayer';

/**
 * 应用运行时：组装图、注册扩展、持有扬声器与打断状态。
 * 对外只暴露 sendUserText / interrupt。
 */
export class AppRuntime {
  /** 进行中的委托任务数（供 query_task 工具读取，避免跨对象依赖）。 */
  private static pendingTasks: number = 0;

  static taskPendingCount(): number {
    return AppRuntime.pendingTasks;
  }

  static setTaskPendingCount(count: number): void {
    AppRuntime.pendingTasks = count;
  }
  private static instance: AppRuntime | null = null;

  private graph: GraphRuntime | null = null;
  private bridge: UiBridgeExtension | null = null;
  private llm: DeepSeekLlmExtension | null = null;
  private tts: TtsExtensionLike | null = null;
  private mic: MicExtension | null = null;
  private asr: HarmonyAsrExtension | null = null;
  private lastAutoInterruptAt: number = 0;
  private userLevel: number = 0;
  private userLevelAt: number = 0;
  private waveTimer: number = -1;
  private smoothedLevel: number = 0;
  private sink: UiSink | null = null;
  private player: AudioPlayer = new AudioPlayer();
  private interruption: InterruptionState = new InterruptionState();
  private started: boolean = false;
  private uiContext: common.UIAbilityContext | null = null;

  static get(): AppRuntime {
    if (AppRuntime.instance === null) {
      AppRuntime.instance = new AppRuntime();
    }
    return AppRuntime.instance;
  }

  /**
   * 启动图：拓扑来自 rawfile/graph/voice.json，改图不改代码。
   */
  start(context: common.UIAbilityContext, graphPath: string): boolean {
    if (this.started) {
      return true;
    }
    this.uiContext = context;
    this.registerAgentTools();
    // 脚本引擎自检：JSVM 在部分设备/版本上可能不可用，先确认再让模型依赖它
    console.info(`[AppRuntime] script engine: ${TenScript.run('return "bat=" + native.battery() + ",chg=" + native.charging() + ",net=" + native.network() + ",free=" + native.storage() + "MB,file=" + native.fs.read("probe.txt")', context.filesDir)}`);
    this.loadCapabilityDocument(context);
    this.player.init().then((ok: boolean) => {
      console.info(`[AppRuntime] audio renderer ready=${ok}`);
    });

    let def: GraphDef;
    try {
      def = GraphLoader.loadFromRawfile(context, graphPath);
    } catch (err) {
      console.error(`[AppRuntime] load graph failed: ${JSON.stringify(err)}`);
      return false;
    }
    this.graph = new GraphRuntime(def, (addon: string, name: string, props: Record<string, Object>) =>
    this.createExtension(addon, name, props));
    const ok: boolean = this.graph.start();
    this.started = ok;

    // 60ms 发布一次输入电平到 AppStorage：只有 VoiceInput 订阅它，
    // 不会把消息列表一起带着重渲染。
    this.waveTimer = setInterval(() => {
      const target: number = this.getWaveLevel();
      this.smoothedLevel = this.smoothedLevel * 0.82 + target * 0.18;
      AppStorage.setOrCreate('waveLevel', this.smoothedLevel);
    }, 60);

    console.info(`[AppRuntime] started=${ok} graph=${graphPath}`);
    return ok;
  }

  stop(): void {
    this.userLevel = 0;
    this.userLevelAt = 0;
    this.smoothedLevel = 0;
    AppStorage.setOrCreate('waveLevel', 0);
    if (this.waveTimer !== -1) {
      clearInterval(this.waveTimer);
      this.waveTimer = -1;
    }
    if (this.graph !== null) {
      this.graph.stop();
    }
    this.graph = null;
    this.bridge = null;
    this.llm = null;
    this.tts = null;
    this.mic = null;
    this.asr = null;
    this.started = false;
    this.player.release().then(() => {
      console.info('[AppRuntime] audio released');
    });
  }

  /** 同时控制系统采集器与识别会话，关闭后不再接受旧会话的结果。 */
  async setMicMuted(muted: boolean): Promise<void> {
    if (this.mic === null || this.asr === null) {
      throw new Error('Voice graph has not started');
    }
    if (muted) {
      this.userLevel = 0;
      this.userLevelAt = 0;
      this.smoothedLevel = 0;
      AppStorage.setOrCreate('waveLevel', 0);
      try {
        this.asr.setMuted(true);
      } finally {
        await this.mic.setMuted(true);
      }
      return;
    }
    await this.mic.setMuted(false);
    this.asr.setMuted(false);
  }

  isMicMuted(): boolean {
    return this.mic !== null && this.mic.isMuted();
  }

  /** 载入能力文档（判断任务时用这份摘要，不用工具 schema）。 */
  private loadCapabilityDocument(context: common.UIAbilityContext): void {
    try {
      const bytes: Uint8Array = context.resourceManager.getRawFileContentSync('skills/capabilities.md');
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
      AgentCapability.setDocument(decoder.decodeToString(bytes));
    } catch (err) {
      console.error(`[AppRuntime] load capabilities failed: ${JSON.stringify(err)}`);
    }
  }

  /**
   * Pi Agent 的能力在应用启动时统一注册。
   * 新增一个工具只需要在这里加一行，Agent 自动就能用。
   */
  /**
   * Pi Agent 的能力来自脚本环境里的 native 函数，不再注册一堆写死的工具。
   * 这里只保留一个入口：跑脚本。
   */
  private registerAgentTools(): void {
    if (ToolCatalog.names().length > 0) {
      return;
    }
    ToolCatalog.register('run_script', (ctx: common.UIAbilityContext | null): TenTool => {
      return new RunScriptTool(ctx);
    });
    console.info(`[AppRuntime] agent tools registered: ${ToolCatalog.names().join(',')}`);
  }

  setSink(sink: UiSink): void {
    this.sink = sink;
  }

  sendUserText(text: string): void {
    if (this.graph === null || this.bridge === null) {
      return;
    }
    const env = this.graph.getEnv(this.bridge.name);
    if (env === undefined) {
      return;
    }
    this.interruption.resume();
    this.bridge.sendUserText(env, text);
  }

  /**
   * 打断：同步切断，不依赖消息传播。
   *
   * 1. 代次递增（兜底丢弃 abort 后迟到的回调）
   * 2. 清扬声器缓冲（用户听到的立刻停）
   * 3. abort LLM 请求、停系统 TTS 合成、dispose 两条管道
   * 4. 同步通知 UI
   */
  /** 采集侧音量（用户说话）。 */
  private noteUserLevel(level: number): void {
    this.userLevel = level;
    this.userLevelAt = Date.now();
  }

  private aiLevelLogs: number = 0;

  /** 播放侧音量（AI 说话）。 */
  private noteAiLevel(level: number): void {
    if (this.aiLevelLogs < 5) {
      console.info(`[AppRuntime] ai level=${level.toFixed(3)}`);
      this.aiLevelLogs++;
    }
  }

  /**
   * 波形仅表示麦克风输入，超过220ms没有输入帧就归零。
   * AI播放电平只用于头像呼吸，不参与输入波形。
   */
  getWaveLevel(): number {
    return Date.now() - this.userLevelAt <= 220 ? this.userLevel : 0;
  }

  isPlaying(): boolean {
    return this.player.isPlaying();
  }

  getPlaybackLevel(): number {
    return this.player.getLevel();
  }

  hasSpeechOutput(): boolean {
    return this.isReplying() && this.player.hasRecentSound();
  }

  /** AI 是否正在输出（LLM 生成中 / TTS 合成中 / 扬声器还有未播完的帧）。 */
  isReplying(): boolean {
    if (this.player.isPlaying()) {
      return true;
    }
    if (this.llm !== null && this.llm.isBusy()) {
      return true;
    }
    if (this.tts !== null && this.tts.isBusy()) {
      return true;
    }
    return false;
  }

  /**
   * 回声兜底：AEC 之后仍可能有残留，若识别文本与刚合成的句子重叠，
   * 判定为喇叭回灌，不当作"用户开口"。
   */
  private isEcho(text: string): boolean {
    if (this.tts === null) {
      return false;
    }
    const spoken: string = this.tts.getSpokenText();
    if (spoken.length === 0) {
      return false;
    }
    // 太短的识别结果（"说了""嗯""好"）必然与任意回复重叠，不能据此判回声
    if (text.length < 5) {
      return false;
    }
    return spoken.includes(text) || spoken.includes(text.substring(0, 5));
  }

  /**
   * 能量级开口 → 最快一级的打断判决。
   * 系统 ASR 出字要几百毫秒，VAD 只要一两帧（20~40ms）。
   */
  private vadLogs: number = 0;

  private handleVadSpeechStart(): void {
    // 诊断：播放期间采集到的能量有多少，用来判断系统 AEC 是否真的生效。
    // 如果播放时 userLevel 持续偏高，说明回声没被消掉，能量级判决必然误伤自己。
    if (this.vadLogs < 20) {
      console.info(`[AppRuntime] vad start: speaking=${this.isReplying()} userLevel=${this.userLevel.toFixed(3)}`);
      this.vadLogs++;
    }
    if (!this.isReplying()) {
      return;
    }
    // 回声未消除前，能量级判决不作为打断依据——否则会自己打断自己。
    // 真正生效的是 ASR 中间结果那条路（带文本回声过滤）。
    return;
  }

  /**
   * ASR 中间结果 → 开口即打断。
   * 两道闸：AI 没在输出就不打断；识别内容像是自己的回声也不打断。
   */
  private handleSpeechDetected(text: string): void {
    if (!this.isReplying()) {
      return;
    }
    if (this.isEcho(text)) {
      console.info(`[AppRuntime] ignore echo: ${text}`);
      return;
    }
    const now: number = Date.now();
    if (now - this.lastAutoInterruptAt < 300) {
      return;
    }
    this.lastAutoInterruptAt = now;
    console.info(`[AppRuntime] barge-in detected, interrupt for: ${text}`);
    this.interrupt();
  }

  interrupt(): void {
    const t0: number = Date.now();
    this.interruption.interrupt();
    this.player.interrupt();
    if (this.llm !== null) {
      this.llm.interruptNow();
    }
    if (this.tts !== null) {
      this.tts.interruptNow();
    }
    console.info(`[AppRuntime] interrupt took ${Date.now() - t0}ms`);
  }

  stats(): string {
    if (this.graph === null) {
      return 'graph=off';
    }
    return `routed=${this.graph.routedCount} dropped=${this.graph.droppedCount} audio=${this.player.buffered}`;
  }

  private createExtension(addon: string, name: string, props: Record<string, Object>): TenExtension | null {
    if (addon === 'UIBridge') {
      const bridge: UiBridgeExtension = new UiBridgeExtension(name, props);
      bridge.setSink((role: string, text: string, isFinal: boolean) => {
        if (this.sink !== null) {
          this.sink(role, text, isFinal);
        }
      });
      bridge.setPlayer(this.player);
      bridge.setAiLevelHandler((level: number) => {
        this.noteAiLevel(level);
      });
      this.bridge = bridge;
      return bridge;
    }
    if (addon === 'DeepSeekLLM') {
      const llm: DeepSeekLlmExtension = new DeepSeekLlmExtension(name, props, this.interruption);
      this.llm = llm;
      return llm;
    }
    if (addon === 'Task') {
      const agentName: string = typeof props['agent'] === 'string' ? props['agent'] as string : 'agent';
      const task: TaskExtension = new TaskExtension(name, props, agentName);
      task.setReporter((taskId: string, status: string, summary: string) => {
        console.info(`[AppRuntime] task ${taskId} -> ${status}`);
      });
      return task;
    }
    if (addon === 'Agent') {
      // 联系人工具需要 UIAbilityContext
      return new AgentExtension(name, props, this.uiContext);
    }
    if (addon === 'DeepSeekTTS') {
      const tts: DeepSeekTtsExtension = new DeepSeekTtsExtension(name, props, this.interruption);
      this.tts = tts;
      return tts;
    }
    if (addon === 'HarmonyTTS') {
      const tts: HarmonyTtsExtension = new HarmonyTtsExtension(name, props, this.interruption);
      this.tts = tts;
      return tts;
    }
    if (addon === 'Mic') {
      const mic: MicExtension = new MicExtension(name, props,
        (level: number) => {
          this.noteUserLevel(level);
        },
        () => {
          this.handleVadSpeechStart();
        });
      this.mic = mic;
      return mic;
    }
    if (addon === 'HarmonyASR') {
      const asr: HarmonyAsrExtension = new HarmonyAsrExtension(name, props, (text: string) => {
        this.handleSpeechDetected(text);
      });
      this.asr = asr;
      return asr;
    }
    console.error(`[AppRuntime] unknown addon: ${addon}`);
    return null;
  }
}
