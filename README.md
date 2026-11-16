# ten-voice-ui

鸿蒙原生的实时语音 AI 助手。整体按 [ten4j](https://github.com/hanger-source/ten4j) 的思路组织：**图即配置、扩展即节点、流式优先**；底层尽量用系统能力，不重复造轮子。

## 能力

- **实时语音对话**：说完即停、可随时打断，双端流式气泡
- **在线 TTS**：DeepSeek 语音合成（stella / tide 音色，24kHz PCM）
- **在线 ASR**：Core Speech Kit 离线识别，蹦字中间结果
- **任务委托**：复杂任务派给 Pi Agent 后台执行，结果自然接回对话
- **脚本执行**：Pi Agent 可以现场写 JavaScript（JSVM），调 C 注入的 native 函数

## 架构

```
┌──────────────── 主图（快速对话链路） ────────────────┐
│  mic ──audio──▶ asr ──user_text──▶ llm ──text──▶ tts │
│                                    │                 │
│                                    │ text            │
│                                    ▼                 │
│                               ui_bridge              │
└────────────────────────────────────┬─────────────────┘
                                     │ task 控制面
                                     ▼
┌──────────────── Pi Agent（后台执行者） ───────────────┐
│  · 能力文档驱动的判断（can_handle）                    │
│  · 多轮 LLM + 工具循环                                │
│  · JSVM 脚本执行（native.battery() / fs / network…）   │
└──────────────────────────────────────────────────────┘
```

### 控制面 / 数据面分离

整个实现最关键的取舍，也是 ten4j 那套流式语义在单线程 ArkTS 里的落地方式。

| | 控制面 | 数据面 |
|---|---|---|
| 承载 | `TenMessage`（CMD / DATA / CMD_RESULT） | `PipelinePacket`（TEXT / AUDIO） |
| 通道 | 图路由 → 目标 group 的 Runloop | `GraphRuntime.deliverPacket` 同步直调 |
| 频率 | 低频（一句一次、一次打断一次） | 高频（采集 50 帧/秒、语音块） |
| 代价 | 一次队列调度 | **零调度**：不 new 消息、不进队列、不 postTask |

音频帧和 LLM 文本都走 `PipelinePacket`，所以“一个文本块的文字”和“它的音频”天然成组、按序到达。

### 图即配置

拓扑在 `entry/src/main/resources/rawfile/graph/*.json`，运行时由 `GraphLoader` 解析：

```json
{
  "nodes": [{ "name": "llm", "addon": "DeepSeekLLM", "group": "llm", "property": { ... } }],
  "connections": [{ "extension": "asr", "data": [{ "name": "user_text", "dest": ["llm", "ui_bridge"] }] }],
  "packet_links": [{ "src": "mic", "dest": ["asr"] }]
}
```

换场景 = 换一份 JSON：`voice.json`（中文助手）、`voice_english.json`（英文陪练）、`voice_service.json`（客服）。

### 与 ten4j 的对应

| ten4j | 这里 |
|---|---|
| `GraphDefinition` / `connections` | `GraphDef` / `ConnectionDef` + `PacketLink` |
| `Engine` | `GraphRuntime` |
| `Extension` + `BaseExtension` | `TenExtension` + `BaseExtension` |
| `Flowable<Flowable<PipelinePacket>> + concatMap` | `StreamPipeline`（`warmup()` 并发 + `start()` 串行） |
| `PathTable`（PathIn / PathOut） | `PathTable`（命令-结果配对） |
| `SentenceProcessor` | `SentenceSplitter`（同一套标点集合） |
| `InterruptionStateProvider` | `InterruptionState`（代次 + 同步切断） |

两处刻意不同：

1. **打断不做全图 dispose**：靠 generation 失效 + 同步切断（abort HTTP / stop TTS / clear 播放缓冲）。ArkTS 单线程，同步穿透比消息传播快一个数量级。
2. **流组区分 `warmup()` 和 `start()`**：`submit()` 时并发预热，`start()` 时按序消费——这是“流中流”真正要解决的问题。

## 目录

```
entry/src/main/
├── ets/
│   ├── core/        图运行时、PathTable、StreamPipeline、AgentRunner、ToolCatalog
│   ├── extensions/  节点实现（Mic / HarmonyASR / DeepSeekLLM / TTS / UIBridge / Task / Agent）
│   ├── service/     系统能力与外部服务封装
│   ├── runtime/     AppRuntime（组装 + 生命周期）
│   ├── components/  UI（CallView / MessageBubble / SiriWaveView / VoiceInput）
│   └── pages/       Index
├── cpp/             native：VAD/能量分析、播放环形缓冲、JSVM 脚本执行
└── resources/rawfile/
    ├── graph/       图配置（3 张）
    └── skills/      能力文档（判断任务用）
```

## 快速开始

### 环境

- DevEco Studio / 命令行工具，API 26（HarmonyOS 6.0）
- 一台真机（模拟器不支持部分音频/语音能力）

### 配置密钥

```bash
cp entry/src/main/ets/service/DeepSeekLocalConfig.example.ets \
   entry/src/main/ets/service/DeepSeekLocalConfig.ets
# 编辑该文件，填入 DeepSeek API key
```

`DeepSeekLocalConfig.ets` 已被 `.gitignore` 排除，不会进版本库。

### 构建与安装

```bash
devecocli build --build-mode debug
hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
```

需要先完成签名配置（DevEco 自动签名或手动配置 `build-profile.json5`）。

## 关键实现

### C 层职责

1. **采集帧分析**：`analyze(buffer)` 返回打包整数 `level*10+event`，零对象分配。实测 0.05ms/帧。
2. **播放环形缓冲**：`audioWrite` 写入、系统 `writeData` 回调里 `audioReadInto` 直接填系统 buffer。
3. **JSVM 脚本执行**：`runScript(code, sandboxRoot)` 用鸿蒙 JSVM-API 执行动态 JS，并把 C 能力注入成 `native.*` 函数。

### Pi Agent 的能力模型

```
能力文档（capabilities.md）  → 判断任务能不能办（can_handle）
工具（ToolCatalog）          → ArkTS 专属能力
脚本（run_script + native）  → 计算、组合、读写文件
```

判断和执行必须看同一份能力描述，否则会出现“答应能办、办的时候说不会”。

## 已知限制

- **端侧不能执行任意脚本**：`eval` / `new Function` 运行时被禁；脚本能力走 JSVM-API
- **ArkTS 专属 API 进不了脚本**：JSVM 同步执行，回调 ArkTS 会死锁。提醒/联系人这类只能走工具
- **受限权限做不了**：`READ_CONTACTS` 等受限权限需要正式签名，debug 签名装不上
- **VAD 打断当前关闭**：系统 AEC 压不干净自身播放声，打断走 ASR 文本路径（带回声过滤）

## 文档

- [架构说明](docs/ARCHITECTURE.md)
- [任务派发设计](docs/AGENT_TASK_DESIGN.md)
