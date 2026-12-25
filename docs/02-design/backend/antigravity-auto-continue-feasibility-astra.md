# Antigravity 自动继续：可行性和工作量（Astra）

- 状态：评估。[流程第 4 节](../../00-workflow/collaboration-process-opus.md#4-方案)的三份之一，和另外两份互不看，还没有合成。
- 作者：Codex 里的 GPT-6.3 Astra（High），2026-12-24，看的是 `main` 的 `c69e736`。
- 正文是它在对话里的回答，由 Claude 逐字抄进来，没有改动，也没有改正。它只读不写，所以由 Claude 代为提交。原文的链接抄的时候看不到地址，官方文档的那几个由 Claude 按名字补上。

## 一、能不能做

**结论：有条件可行。建议立项，但目前不能承诺 US-4 全部通过验收。最大的风险是中断识别和发送前的安全确认。**

依据本地 `main@c69e736`、[PRD 实测结果](../../01-requirements/prd-opus.md#实测结果) 和官方文档，独立评估如下。

| AC | 把握 | 判断依据 |
| --- | --- | --- |
| 4.1、4.7 中的 3.7 | 低 | V1 未通过验证。官方 `Stop` 有 `ERROR`，但 `error` 是可选字段。真实额度耗尽是否触发、报错格式是否稳定，没查到。[Hooks](https://antigravity.google/docs/hooks) |
| 4.2、4.4 | 高 | 拿到报错后解析倒计时、估算重置时间、连续三次失败熔断都能实现。 |
| 4.3、4.7 中的 3.4、3.8 | 较高 | V2 已验证原对话、模型、权限、锁屏和后台发送。官方支持 `send-message`，但 `--as-user` 的官网说明没查到。[Sidecars](https://antigravity.google/docs/sidecars) |
| 4.5、5.1–5.5 | 中 | 官方确认两组额度，且有 `agy usage --json`。值得验证能否作为桌面版的额度确认接口。[Usage](https://antigravity.google/docs/cli/commands/usage) |
| 4.6、9.3 | 中 | 可以后台启动 App，但冷启动后 sidecar 就绪时间、锁屏下能否无弹窗接上，尚未实测。 |
| 3.6、7.3、9.1、9.6 | 中低 | `PreInvocation` 发生在每次模型调用前。官方没查到可靠的发送回执、队列查询、撤回或 idempotency key。[Hooks](https://antigravity.google/docs/hooks) |
| 1.4、8.1、8.2 | 较高 | V4 已通过。官方确认对话、项目、全局三级覆盖关系，但 `permission_preset` 仍是内部格式。[Permissions](https://antigravity.google/docs/permissions) |
| 8.5 | 低 | 官方明确开启 overages 后会自动消耗 AI Credits。单次发送禁止扣费的参数没查到，必须单独验证。[Plans](https://antigravity.google/docs/plans/) |
| 9.8、10.1 | 中 | 有 `rootConversationId`，但稳定的主回合 ID、桌面版空闲对话枚举 API 没查到。 |

## 二、现有代码哪些能直接用，哪些要改

**结论：保留一个 Engine，新增独立的 `AntigravityAgent` module。预计 CodexAgent 本身基本不用改，共享的 RefillCore 和 RefillRuntime 要改。**

| 模块 | 复用与改动 |
| --- | --- |
| `RefillCore` | 直接复用 `Agent.antigravity`、`QuotaStop` 的现有字段、`Rules.verdict()`、`Chain.turnedAway()`、`Engine.startNext()`、`hold()`、`nextDue()`。 |
| `AgentConnector` | `quota()` 缺少模型组上下文，建议新增 `quota(for:)` 和发送能力声明。`QuotaStop` 增加可选 `quotaGroup`，兼容旧存档。 |
| `Engine` | 修改 `sent()`、`supersede()`、`launched()`、`continueNow()`，增加直接发送后的确认流程。不能伪造 `.queued` 或 `.missing` 来套用 Codex 逻辑。 |
| `State` | `chains`、`tests` 及 `Engine.endedTurns`、`underTest` 目前只用 conversation ID，改为按 `Agent + conversation` 隔离。 |
| `CodexAgent` | 参考 `CodexConnector.follow()`、`SelfCheck.run()`、`OtherTools.look()` 的设计。`LogWatcher`、`AppServer`、queue 操作不复用。 |
| `AntigravityAgent` | 新增 `AntigravityConnector`、`HookReceiver`、`QuotaParser`、`PermissionResolver`、`SidecarBridge`，采用 Swift helper 和本地 IPC。 |
| `RefillRuntime` | 复用 `Runner.handle()` 的先存后发、`Store`、`DurableFile`、`SleepWatch`。修改 `Runner.ask()`、`whyTestRemains()`、`ConnectionTest.run()`，支持无 queue 的发送。 |
| App | `AppModel.start()` 现在只注册 `[codex]`，`lookAround()` 固定返回 `.notSupportedYet`，`open()` 和 `prepareTest()` 也写死了 Codex。需按 Agent 分流。 |

**对 Codex 有回归风险**，集中在共享状态机、存档兼容和连接测试。保留现有 queue 路径，Antigravity 使用独立 feature flag。

## 三、拆单和工作量

**结论：建议拆 10 张单。全部由我独立实施约 20–33 小时，其中后端及插件约 15–24 小时。**

额度按每 5 小时窗口持续工作的时间比例粗估，实际额度取决于推理和 token 消耗，未读取账号用量。包含实现、测试和对应文档，不含等待真实额度、审阅及一周联合验收。

| 单 | 内容 | 依赖 | 风险 | 工时 | 额度粗估 |
| --- | --- | --- | --- | --- | --- |
| A | 契约、事件 schema、状态机、AC、测试设计 | 无 | 高 | 1–2h | 20–40% |
| B | 最小插件验证 V1、额度查询、发送回执和冷启动 | A | 高 | 2–3h | 40–60% |
| C | Swift hook、sidecar、IPC、安装与版本握手 | B | 高 | 3–4h | 60–80% |
| D | 中断分类、重置时间、模型分组、主子任务去重 | B | 高 | 2–3h | 40–60% |
| E | 权限解析、周额度、Credits、冲突工具及 self-check | B | 高 | 2–4h | 40–80% |
| F | Engine 直接发送、回执关联、崩溃恢复、防重复 | A、B | 高 | 3–5h | 60–100% |
| G | Connector、Runner、存档兼容、后台唤起 | C–F | 高 | 2–3h | 40–60% |
| H | 连接测试、空闲对话选择、日志脱敏 | G | 高 | 1–2h | 20–40% |
| I | 首次设置、面板、通知、双 Agent 路由 | G、H | 高 | 2–3h | 40–60% |
| J | 模拟环境、E2E、故障注入、Codex 回归 | G–I | 高 | 2–4h | 40–80% |

按仓库分工，A、I 主要归 Claude，J 的模拟环境和数据部分归 Gemini，其余后端由我负责。

## 四、最容易出错的地方和怎么测

**结论：优先证明不会误发、重发、越权和扣费，再测续跑成功率。**

- **重复发送**：扩展 `RandomWorldTests.neverSendsTwice()`、`RunnerTests.savesBeforeSending()`，在落盘前后、IPC 交付后、回执前分别杀进程。结果不明永不重发。
- **误判中断**：构造正常结束、用户取消、网络错误、429、周额度、两组同时耗尽、缺失报错等样本。非额度中断必须零误发。
- **错误归因**：模拟用户抢先继续、重复 `PreInvocation`、乱序 `Stop`、sidecar 重启、多个 subagent 同时中断。只允许原主对话收到一次。
- **权限和隐私**：发送前重读有效权限，模拟权限升级、字段消失、Credits 开启。检查 hook 原始输入、`lastUserInput` 和报错正文不进入日志或导出。
- **回归**：仿照 `tools/codex-lab` 建独立 fake sidecar 和 fake agentapi，保留 Codex X1–X8 全套回归。模拟通过后再做真实限额、锁屏、睡眠唤醒和双 Agent 连跑一周。

## 五、建议先做什么、砍掉什么

**结论：先批准 A+B，投入 3–5 小时验证关键假设，再决定剩余开发预算。**

1. 优先验证 `agy usage --json`。官方确认本机 App 和 CLI 共享认证，存在发送前确认额度的机会，无须自己读取凭证。[Authenticate](https://antigravity.google/docs/install/)
2. 验证真实 `Stop`、用户主动发言识别、`--as-user` 和 Credits 安全条件。插件采用官方 global plugin 安装方式，用户确认后才安装。[Plugins](https://antigravity.google/docs/plugins)
3. 砍掉让 `Stop` 阻塞数小时的 fallback。官方默认 timeout 为 30 秒，长时间等待、重启恢复和暂停控制都不可靠。[Hooks](https://antigravity.google/docs/hooks)
4. 砍掉 CLI 导入对话续跑，官方明确会复制历史，违反 AC 4.3。[Resume](https://antigravity.google/docs/cli/commands/resume/)
5. V1 不成立时再评估只读本地记录的 fallback。无法确认中断原因、有效权限或扣费风险时降级为只提醒，不把这些 AC 记作通过。

本次仅静态阅读 `main` 和官方文档，未查看其他方案分支、修改文件、运行 App 或访问本机账号数据。
