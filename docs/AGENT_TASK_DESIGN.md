# 任务派发架构（主图 + Pi Agent）

## 1. 为什么要分两层

实时对话和任务执行是两种完全不同的负载：

| | 对话（主图） | 任务（Pi Agent） |
|---|---|---|
| 延迟要求 | 首字 < 1s | 数十秒到数分钟都能接受 |
| 工具数量 | 极少（2 个） | 多（手机 SDK 能力全开） |
| 推理轮次 | 一轮 | 多轮，可能反复调工具 |
| 出错处理 | 说"没听清"重来 | 重试、换路径、报告失败 |
| 上下文 | 完整对话历史 | 独立历史，只带任务相关上下文 |

把两者混在一个请求里，结果一定是"对话被长任务拖死"。所以：**主图只负责派活和收结果，活本身在 Agent 里干。**

## 2. 结构

```
┌──────────────────── 主图（快速对话链路） ────────────────────┐
│                                                              │
│  mic ──audio──▶ asr ──user_text──▶ llm ──text──▶ tts ──▶ 播放 │
│                                     │                        │
│                                     │ text                   │
│                                     ▼                        │
│                                ui_bridge                     │
│                                     │                        │
│                                     │ task 控制面             │
│                                     ▼                        │
│                              task 节点                        │
└─────────────────────────────────────┬────────────────────────┘
                                      │ task_request / task_result
                                      ▼
┌──────────────────────── Pi Agent（后台执行者） ───────────────┐
│  · 独立 LLM 会话（自己的 system prompt + 历史）                │
│  · 手机 SDK 工具集：时间/提醒/短信/电话/联系人/定位/OCR/搜索     │
│  · 多轮循环，可重试、可请求确认                                 │
└───────────────────────────────────────────────────────────────┘
```

## 3. 工具分层

### 主图工具（2 个，只有"派发"和"感知"）

| 工具 | 作用 | 返回 |
|---|---|---|
| `dispatch_task` | 把复杂任务派给 Agent | **立即返回**"已派发"，不阻塞 |
| `query_task_status` | 查任务进度/结果 | 当前状态或结果摘要 |

主图工具必须是**非阻塞**的。`dispatch_task` 如果等 Agent 跑完才返回，就退化成同步工具调用了，失去了分层的意义。

### Agent 工具（手机 SDK 能力，可扩展）

| 工具 | 能力 | 确认 |
|---|---|---|
| `get_current_time` | 本地时间 | 否 |
| `create_reminder` | 日历/提醒 | 否 |
| `send_sms` | 发送短信 | **是** |
| `make_call` | 拨打电话 | **是** |
| `search_contacts` | 查联系人 | 否 |
| `get_location` | 定位 | 否 |
| `ocr_image` | 图片文字识别 | 否 |
| `web_search` | 联网搜索 | 否 |

Agent 侧工具多没关系——它不是实时对话，模型有足够时间选择。

## 4. 消息协议（控制面）

### 主图 → Agent

```
task_request {
  taskId: string        // PathTable 的 key，全局唯一
  goal: string          // 自然语言任务描述
  context: string       // 必要的对话上下文（不是全部历史）
  timeoutMs: number     // 超时上限
}
```

### Agent → 主图

```
task_progress { taskId, stage: string, detail: string }   // 可选，低频
task_result   { taskId, status, summary, artifacts }      // 终态
task_confirm  { taskId, question, options }               // 需要用户确认
```

`status` 取值：

- `done`：完成，`summary` 可直接播报
- `failed`：失败，`summary` 说明原因
- `cancelled`：被取消
- `need_confirm`：停在确认点，等主图回 `task_confirm_reply`

### 确认回路（敏感操作）

```
Agent 决定发短信 → 发 task_confirm（"给张三发：明天不去了，确认吗"）
  → 主图：UI 显示确认气泡 + TTS 播报
  → 用户说"确认" → 主图发 task_confirm_reply { taskId, approved: true }
  → Agent 继续执行
```

## 5. PathTable：接在同一条消息链路上

这一层完全对齐 ten4j：**任务派发不是独立体系，就是发一条 Command**。

```java
// ten4j
class PathTable {
  ConcurrentMap<String, PathOut> pathOuts;   // 我发出去的、等结果的命令
  ConcurrentMap<String, PathIn>  inPaths;    // 我收到的、需要回结果的命令
  ConcurrentMap<String, PathGroup> pathGroups;
  PathTableAttachedTo attachedTo;            // APP / ENGINE / EXTENSION
}
record PathOut(PathBase base, CommandExecutionHandle<CommandResult> handle) { }
record PathIn(PathBase base, Command originalCommand, Connection sourceConnection) { }
```

对应到 ArkTS：

| ten4j | 这里 |
|---|---|
| `Command` | `TenMessage(CMD, commandId, parentCommandId)` |
| `CommandResult` | `TenMessage(CMD_RESULT, commandId, status, summary)` |
| `PathOut(commandId → handle)` | 同 |
| `PathIn(commandId → source)` | 同 |
| `PathTableAttachedTo.EXTENSION` | 每个扩展节点持有自己的 PathTable |
| `PathGroup` | 任务拆成多个子命令时的分组 |
| `expiredTimeUs` | 任务超时 |

**一张表跟着一个扩展走**，不是全局单例。扩展发命令时 `createOutPath`，收命令时 `createInPath`，结果按 `commandId` 匹配回调。

### 派发一条任务 = 发一条 Command

```
dispatch_task(goal)
  → new TenMessage(CMD, name='task_request', commandId=taskId)
  → taskExtension.pathTable.createOutPath(cmd, handle)
  → 图路由到 agent 扩展
  → agent: pathTable.createInPath(cmd) → 异步执行（不阻塞）
  → 完成: new TenMessage(CMD_RESULT, commandId=taskId, status, summary)
  → 图路由回 taskExtension
  → pathTable 按 commandId 找到 PathOut → handle.resolve
```

所以：

- **不需要**独立的 `TaskManager`
- **不需要**另立一套任务状态机
- 任务超时由 `PathOut.expiredTimeUs` 决定
- 任务完成回调、进度上报、确认回路，全部是 Command / CommandResult 的变体（`task_progress`、`task_confirm` 是带不同 name 的 CMD）

## 6. 生命周期与打断

| 场景 | 主图 | Agent 任务 |
|---|---|---|
| 用户开口打断 | 立即切断 LLM/TTS（已有能力） | **继续执行** |
| 用户切场景/挂断 | 图停止 | **继续**（TaskManager 独立于图） |
| 任务完成时用户在说话 | — | **排队播报**，等主图空闲 |
| 用户说"别办了" | — | 发 `task_cancel`，Agent 中止 |
| App 退后台 | 采集/播放可能挂起 | 任务继续（同进程） |

"任务完成但要排队播报"是必须的一环：用户正在对话时突然插一句"提醒已经设好了"会打断对话。

## 7. 落地结构

```
core/
  TaskTypes.ets        TaskRequest / TaskResult / TaskStatus / TaskRecord
  PathTable.ets        taskId → 等待者
  TaskManager.ets      任务生命周期（创建/运行/完成/取消/列表）
extensions/
  TaskExtension.ets    图内任务节点：派发、感知、回调
  agent/
    PiAgent.ets        后台多轮 LLM + 工具循环
    AgentTools.ets     手机 SDK 工具集实现
```

## 8. 完整数据流

```
用户："帮我把明天下午的会议推迟一小时"
  │
  ▼ ASR
主图 LLM 判断：这是任务，不是聊天
  │ tool call: dispatch_task({ goal: "把明天下午的会议推迟一小时" })
  ▼
TaskExtension → TaskManager.create() → PathTable.register(taskId)
              → PiAgent.start(goal)                    ← 异步，不阻塞
  │ 立即返回 "已派发"
  ▼
主图 LLM 生成回复："好的，我这就去改"
  ▼ TTS 播报
（主图回到闲聊状态，可以继续对话）

          …… 后台并行 ……

PiAgent：
  查日历 → 找到"产品评审 15:00" → 改到 16:00 → 校验成功
  │
  ▼ task_result { status: 'done', summary: '已把"产品评审"从15点改到16点' }
PathTable.resolve(taskId)
  │
  ▼ TaskExtension → ui_bridge（任务气泡更新）
  │
  ▼ 主图空闲 → TTS 播报："已经改好了，产品评审挪到四点了"
```

## 9. 待定决策

1. **并发任务数**：先做单任务队列（一次一个），第二个任务进来排队。多任务并发要处理播报顺序和上下文混淆。
2. **Agent 的模型**：和主对话同一个 `deepseek-flash`，但 system prompt 完全不同（任务执行者，不是聊天对象）。
3. **任务持久化**：任务就是一条 Command，超时由 `PathOut.expiredTimeUs` 管；App 重启后 PathTable 丢失、任务作废，先接受。
4. **Agent 运行位置**：同进程异步（ArkTS Promise）足够。真要做重计算再考虑 Worker。
5. **主图怎么判断"这是任务"**：靠 LLM 自己选 `dispatch_task`（工具描述里写清楚"复杂、多步、需要外部操作"的判定标准），不写关键词规则。
