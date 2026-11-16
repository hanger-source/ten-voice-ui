# 架构说明

一个鸿蒙原生（ArkTS + C）的实时语音对话 App。整体按 [ten4j](https://github.com/hanger-source/ten4j) 的思路组织：**图即配置、扩展即节点、流式优先**；底层尽量用鸿蒙系统能力，不自己造轮子。

本机配置不进入版本库。首次检出后，复制 `build-profile.example.json5` 为 `build-profile.json5`，按本机账号和设备配置调试签名；复制 `entry/src/main/ets/service/DeepSeekLocalConfig.example.ets` 为同目录下的 `DeepSeekLocalConfig.ets`，填入自己的 API 密钥。工程使用 API 26.0.0，通过 `devecocli check arkts`、`devecocli build` 检查和构建，连接真机后用 `devecocli run` 安装运行。

## 1. 分层

```
┌─────────────────────────────────────────────┐
│ UI（ArkUI）                                   │
│  Index → HomeView / CallView → MessageBubble │
│  VoiceInput（文字/输入波形切换，独立重建）      │
└───────────────┬─────────────────────────────┘
                │ sendUserText / interrupt / setMicMuted
┌───────────────▼─────────────────────────────┐
│ AppRuntime                                    │
│  · 图运行时组装（GraphLoader + GraphRuntime）  │
│  · 打断状态（InterruptionState）               │
│  · 扬声器 / 麦克风开关                         │
└───────────────┬─────────────────────────────┘
                │
┌───────────────▼─────────────────────────────┐
│ 图运行时（core）                               │
│  GraphRuntime  节点实例化 / 消息路由 / packet 投递 │
│  StreamPipeline 流组队列（并发预热 + 串行消费）  │
│  Runloop       每个 group 一条逻辑单线程        │
│  TenEnv        线程亲和 + 出站通道              │
└───────────────┬─────────────────────────────┘
                │ onPacket(同步) / onData(消息)
┌───────────────▼─────────────────────────────┐
│ 扩展节点（extensions）                         │
│  Mic / HarmonyASR / DeepSeekLLM / HarmonyTTS / UIBridge │
└───────────────┬─────────────────────────────┘
                │
┌───────────────▼─────────────────────────────┐
│ service：系统能力封装                          │
│  AudioCapture  AudioPlayer  HarmonyAsr       │
│  HarmonyTts    DeepSeekLlm  SseParser        │
└───────────────┬─────────────────────────────┘
                │ N-API
┌───────────────▼─────────────────────────────┐
│ native（libtenrt.so，C/C++）                   │
│  analyze       采集帧能量 + VAD 端点（零分配）   │
│  computeLevel  播放侧能量（无状态）              │
│  audioWrite / audioReadInto  播放环形缓冲       │
└─────────────────────────────────────────────┘
```

## 2. 控制面 / 数据面分离

这是整个实现里最关键的取舍。ten4j 用 RxJava 的调度能力把两类流量混在一条链上，鸿蒙这边明确拆成两层：

| | 控制面 | 数据面 |
|---|---|---|
| 承载 | `TenMessage`（CMD / DATA） | `PipelinePacket`（TEXT / AUDIO） |
| 通道 | 图路由 → 目标 group 的 Runloop | `GraphRuntime.deliverPacket` 同步直调 |
| 频率 | 低频（一句一次、一次打断一次） | 高频（采集 50 帧/秒、语音块） |
| 代价 | 一次队列调度 | **零调度**：不 new 消息、不进队列、不 postTask |

音频帧和 LLM 文本都走 `PipelinePacket`，所以“一个文本块的文字”和“它的音频”天然成组、按序到达。

## 3. 图即配置

图是 `rawfile/graph/*.json`，运行时由 `GraphLoader` 解析：

```json
{
  "nodes": [{ "name": "llm", "addon": "DeepSeekLLM", "group": "llm", "property": { ... } }],
  "connections": [{ "extension": "asr", "data": [{ "name": "user_text", "dest": ["llm", "ui_bridge"] }] }],
  "packet_links": [{ "src": "mic", "dest": ["asr"] }]
}
```

- `nodes`：节点名、addon（扩展类型）、所属 group、节点属性（提示词 / 语种 / 语速）
- `connections`：控制面路由（按消息类型 + 名称 → 目的地列表）
- `packet_links`：数据面连接（源的 packet 直接推给谁）

**换场景 = 换一份 JSON**：`voice.json`（中文助手）、`voice_english.json`（英文陪练）、`voice_service.json`（客服），映射在 `common/SceneGraph.ets`。

## 4. 与 ten4j 的对应关系

| ten4j | 本项目 |
|---|---|
| `GraphDefinition` / `connections` | `GraphDef` / `ConnectionDef` + `PacketLink` |
| `Engine` | `GraphRuntime` |
| `Extension` + `BaseExtension` | `TenExtension` + `BaseExtension` |
| `Runloop`（线程 + 队列） | `Runloop`（逻辑单线程，setTimeout 调度） |
| `Flowable<Flowable<PipelinePacket>> + concatMap` | `StreamPipeline`（`warmup()` 并发 + `start()` 串行） |
| `InterruptionStateProvider` + `takeWhile` | `InterruptionState`（代次 + 主动切断） |
| `SentenceProcessor` | `SentenceSplitter`（同一套标点集合） |
| `StreamOutputBlockConsumer` | `UIPacketConsumer`（UIBridge.onPacket） |
| `PathTable` | 未实现（当前没有需要回执的命令链路） |

**两处刻意不同**：

1. **打断不做全图 dispose**。ten4j 靠重建订阅链；这里 `InterruptionState` 递增代次（旧流在下个 packet 处失效）**加上**同步切断（abort HTTP / stop TTS / clear 播放缓冲）。原因是 ArkTS 单线程，同步穿透比消息传播快一个数量级。
2. **流组区分 `warmup()` 和 `start()`**。`submit()` 时就发起请求（并发），`start()` 时才按序消费——这是 ten4j “流中流”真正要解决的问题：并发生产、顺序消费。

## 5. 鸿蒙能力映射

| 用途 | 能力 |
|---|---|
| 语音识别 | Core Speech Kit `SpeechRecognizer`（离线、长语音模式、蹦字中间结果） |
| 语音合成 | Core Speech Kit `TextToSpeech`（`playType=0` 只合成、`onData` 流式 PCM） |
| 麦克风 | `AudioCapturer`（16k/16bit/mono，`SOURCE_TYPE_VOICE_COMMUNICATION` 启 AEC） |
| 扬声器 | `AudioRenderer`（`writeData` 回调模式，由系统节奏驱动） |
| 网络 | `@ohos.net.http` `requestInStream`（SSE 流式） |
| 长连接 | `@kit.NetworkKit` WebSocket（预留） |
| 沉浸式 | 全屏窗口 + Index 统一安全区 + Navigation/Tabs 槽内系统材质 |
| 存储 | `AppStorage`（电平）/ rawfile（图配置） |

窗口在加载页面前初始化避让区，并监听 `avoidAreaChange`。状态栏取 `TYPE_SYSTEM` 的顶部，底部手势条取 `TYPE_NAVIGATION_INDICATOR` 的底部；Index 统一将像素转换后的避让数据用于内容布局，背景独立铺满窗口。键盘使用 RESIZE，显示期间不重复添加底部手势条间距。HomeView、CallView 不再自行添加系统栏高度。

CallView 的自定义标题置于 Navigation 标题槽，底部操作行置于横向 Tabs 的底部 TabBar 槽；两者分别对自身设置 `systemMaterial`，开启 `interactive` 和 `lightEffect`。应用级材质采用 default，由组件明确开启；`barOverlap(true)` 会自动开启整条 TabBar 的模糊，必须显式设置 `barBackgroundBlurStyle(BlurStyle.NONE)`，只留下操作行自身的材质。上下栏背后是同一层页面背景。消息列表用 `contentStartOffset` / `contentEndOffset` 设置首尾停靠位置，滚动视口延伸至栏下方。

输入波形高度为28vp，只读取麦克风输入电平。VoiceInput 在原文字输入位检测到归一化音量达到0.06时切换为波形，停止说话满3秒后恢复输入框；点击波形立即恢复并聚焦输入框，手动编辑期间不会被语音抢占，已输入的文字保留。关闭麦克风立即恢复文字输入。采集电平超过220ms没有新帧就失效，AI输出不参与输入波形。AI头像呼吸由实际播放触发，不跟随文本生成或打字机。右侧按钮在播放时显示终止方块，点击后打断运行时和文字输出并保持连接；未播放时显示紫色发送箭头。左上角返回箭头弹出退出确认，确认后停止图运行时并返回首页。输入框、AI气泡和关闭状态的麦克风按钮共用偏白淡粉 `AppTheme.SOFT_PINK`。

麦克风节点默认关闭并显示淡粉色，首次点击开启时才创建系统采集器；开启后按钮显示绿色。按钮同时控制 AudioCapturer 与 ASR 会话：关闭时取消当前识别、停止系统采集，开启时恢复采集并启动新识别会话。识别结果必须属于当前有效会话；静音和已取消会话的迟到结果不会进入消息流。切换期间按钮禁用，UI 在切换完成后读取采集节点状态。AI头像在实际开始出声后以4秒一轮、最多25%的幅度缓慢呼吸，输出尚未结束时跨过800毫秒内的短静音，不按音节重新开始动画；输出结束、点击终止或离开页面后使旧动画回调失效，180毫秒内回到原始大小。

## 5.1 工具调用（扩展点的第二个实例）

工具是**独立注册的扩展**，对应 ten4j 的 `LLMToolOrchestrator` / `ToolCallOutputBlock`：

```ts
export interface TenTool {
  readonly name: string;
  readonly description: string;
  readonly parameters: Record<string, Object>;  // JSON Schema
  execute(args: Record<string, Object>): string;
}
```

加一个工具 = 实现 `TenTool` + `registry.register(...)`，LLM 扩展不需要改。

一次工具调用的数据流：

```
请求带 tools + tool_choice=auto
  → SSE delta 里出现 tool_calls 分片（按 index 聚合 id/name/arguments 片段）
  → finish_reason=tool_calls → onDone 带出聚合结果
  → 执行工具（ToolRegistry 查找）
  → 构造 assistant(tool_calls) + tool(结果) 两条消息
  → 再发一轮 → 模型用结果生成自然语言回答
```

三个实现要点：

1. **分片聚合**：`tool_calls` 是分段下发的（第一片给 id+name，后续只给 arguments 片段），必须按 `index` 累积，取最后一片会得到半截 JSON。
2. **多轮上限 3 轮**：防止模型反复调用同一工具把会话卡死。
3. **协议已离线验证**：round1 返回 `text='' + tool_calls=[get_current_time]`，round2 返回自然语言答案，与实现一致。

## 6. C 层的职责

只做两件主线程不该做的事：

1. **采集帧分析**：`analyze(buffer)` 返回打包整数 `level*10000*10 + event`，每帧零对象分配。实测 **0.05ms/帧**（50 帧/秒占用约 0.25% CPU）。
2. **播放环形缓冲**：`audioWrite` 写入、系统 `writeData` 回调里 `audioReadInto` 直接填系统 buffer。播放节奏由系统驱动，不受网络到达节奏影响。

## 7. 实测数据（真机 nova 15 Ultra / API 26）

| 指标 | 数值 | 来源 |
|---|---|---|
| LLM 首 token | ~485ms | `[DeepSeekLlm] first token after` |
| 首块切分 + TTS 启动 | 8ms | `first token` → `HarmonyTTS onStart` |
| 单句合成 | 66~163ms | `HarmonyTTS onStart` → `onComplete` |
| 打断同步切断 | 0~1ms | `[AppRuntime] interrupt took` |
| native 帧分析 | 0.05ms/帧 | `[TenNativeAudio] avgCost` |
| 播放静音 | 一次 `audioClear` + `pause` | — |

## 8. 已知限制

1. **VAD 打断当前关闭**。系统 AEC 在真机上压不干净自身播放声，能量级判决会误伤自己，目前只做诊断记录；打断走 ASR 文本路径（带回声过滤）。
2. **TTS 引擎单请求**，多句只能串行合成（系统能力限制）。本地合成无网络 RTT，串行代价可接受。
3. **ASR 语种仅中文普通话**，且仅中国境内可用（Core Speech Kit 限制）。
4. **PathTable 未实现**，没有命令-结果关联机制。
5. **多线程未展开**：所有 group 跑在主线程的逻辑单线程调度上。主线程当前不饱和（最大的周期任务是指打字机 120ms 一次），跨线程迁移收益低于复杂度。

## 9. 目录

```
entry/src/main/
├── ets/
│   ├── core/        图运行时（GraphRuntime / StreamPipeline / Runloop / Extension / TenEnv / InterruptionState / GraphLoader）
│   ├── extensions/  节点实现（Mic / HarmonyASR / DeepSeekLLM / HarmonyTTS / UIBridge）
│   ├── service/     系统能力与外部服务封装
│   ├── runtime/     AppRuntime（组装 + 生命周期）
│   ├── components/  UI（HomeView / CallView / MessageBubble / SiriWaveView / VoiceInput）
│   ├── common/      主题、类型、句子切分、场景映射
│   └── pages/       Index（页面状态机）
├── cpp/             native：能量/VAD + 播放缓冲
└── resources/rawfile/graph/  图配置（3 张）
```
