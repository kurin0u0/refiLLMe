# Codex 自动继续：概要设计（Opus）

结构图和一次中断的完整过程见[技术方案](../02-design/backend/codex-auto-continue-proposal-opus.md#2-结构)，这里只写边界。

## 五层

| 层 | 知道什么 | 不许做什么 |
| --- | --- | --- |
| `RefillCore` | 等待列表、规则、时间常数。收到一件事，返回要做的几件事 | 不碰文件、网络、进程和系统时间，不出现 Codex 的字段名 |
| `RefillRuntime` | 怎么把决定变成动作：先存盘，再动手，再把结果交回去；定时；两个本机文件 | 不改决定，不出现 Codex 的字段名 |
| `RefillPanel` | 界面上写什么：把列表变成图标的状态、每一行的文字和按钮、通知的内容，中英文都有 | 不碰苹果的界面框架，不改决定 |
| `CodexAgent` | Codex 的日志、命令和协议 | 不决定发不发，不碰界面 |
| `refiLLMe` | 界面、通知、电源、睡眠、登录启动，把前四层接起来 | 不做判断，只照 `RefillCore` 说的做 |

以后接 Antigravity，照 `AgentConnector` 再写一个模块，前三行不变。除了 `refiLLMe`，都不依赖苹果的界面框架，在 Linux 上也能测。

## 数据流

1. `CodexAgent` 发现日志变了，读出「哪个对话、停在哪个回合、什么时候」，再问一次额度，交给 `RefillCore`。
2. `RefillCore` 按规则决定等、只提醒还是停下，返回一串动作。
3. `RefillRuntime` 先把新状态写进 `state.json`，**写成功了才执行动作**：查额度、核对、发送、唤起、撤回、发通知。
4. 每个动作的结果再作为一件事交回 `RefillCore`，直到有结果。

一切决定都从第 2 步出来，所以重复发、漏发都能用单元测试查，不用真的等几个小时。

## 边界

| 对方 | 怎么接触 | 只读吗 |
| --- | --- | --- |
| `~/.codex/sessions/`、`session_index.jsonl` | 直接读文件 | 是 |
| Codex 命令 | 子进程：`app-server`、`queue`、`--version` | 查额度、查回合只读；排队和撤回会写 Codex 自己的队列 |
| Codex 桌面版 | 系统的 `open` 打开 `codex://` 链接 | 只唤起 |
| macOS | 通知、登录启动、电源、睡眠、网络状态 | |

不读 `auth.json`，不连 OpenAI 的服务器，不用「辅助功能」权限。
