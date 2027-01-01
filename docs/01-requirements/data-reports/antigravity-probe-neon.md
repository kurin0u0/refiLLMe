# Antigravity 自动继续摸底报告（Gemini / -neon）

## 三句话总结

1. **加粗的几条对不对得上**：第 2 项用 `--as-user` 发送带标记的消息并开启新回合时，`lastUserInput` 从 `PreInvocation[0]` 起就带新标记。第 1 项的 5 次 `send-message --as-user` 均以 `0` 退出，原任务都没被打断。**场景 B、C**（同步工具在跑或模型正在流式输出）中，第二条消息排在当前步骤之后，仍属同一回合。`invocationNum` 从 `0` 递增到 `1`，紧接着的 `PreInvocation[1]` 里 `lastUserInput` 仍带旧标记，到 `PostInvocation[1]` 和 `Stop` 才看到新标记。**场景 A** 已收到 `Stop(fullyIdle: false)`，只剩后台任务在跑。此时第二条消息开启新回合，`invocationNum` 从 `0` 开始，`PreInvocation[0]` 的 `lastUserInput` 就带新标记。**第 3 项（刚被用户点停止）对不上方案预期**——界面点停止（`User cancelled agent execution`）**完全不触发 `Stop`（也不触发 `PostInvocation`）**，不过停止数分钟后再发 `send-message --as-user` 可以正常开新回合；第 12 项（锁屏冷启动）脚本已按审阅修订并通过校验，待冷启动实跑完成后另开小 PR 补充结果。
2. **方案里哪几句要改**：（a）第 3 节「用户点停止是 `USER_CANCELED`」需修正——桌面版 2.43.1 点停止不发 `Stop`，只留「有 `PreInvocation` 无 `Stop`」悬空态；（b）第 3 节「模型和权限不变」实测核对结果——**模型方面**：sidecar `new-conversation` 创建且带有 `staticConfig.planModel` 的对话（`T1`/`T2`）在界面换过模型后，不带 `--model` 调用 `send-message --as-user` 会退回建对话时的模型；界面新建的 `T3`（`staticConfig: null`）没换过模型，不带 `--model` 时一直是 `gemini-4-neon-xhigh`（界面对话在界面上换过模型以后不带 `--model` 会怎样，**没测**）；实测可直接把 hook 里的 `modelName`（如 `gemini-4-hydrogen-medium`、`claude-sonnet-5-5-medium`）传给 `--model=<X>` 精确锁定，因此**契约一律带 hook 报告的 `modelName`，两类对话都覆盖**（注意不存在的模型名不报错、会静默回退到 `gemini-4-hydrogen-tiered-high`）；**权限方面（符合预期）**：经 `T3` 界面与 sidecar 双向对照证实，`send-message --as-user` 严格跟随对话在界面上的实时权限档位（`Turbo` 下沙箱关闭、`curl` 返回 `HTTP/2 200`；切回 `Request Review` 后恢复沙箱、`curl` 被沙箱代理拦为 `HTTP/2 403`；先前 `T1` 的 `HTTP/2 403` 实为被沙箱拦截而非连网成功，已在第 17 项更正）；（c）第 3 节「认出是哪一次」需补明 `Stop` 没有 `invocationNum` 和 `initialNumSteps`。`Stop` hook 返回 `decision: "continue"` 后续跑，或像场景 B、C 那样在同一回合排队时，`invocationNum` 都接着递增。场景 A 在 `Stop(fullyIdle: false)` 后另发消息，`invocationNum` 从 `0` 开始。不带 `--as-user` 时 `lastUserInput` 不更新；（d）第 7/8/9/10 节：发往已归档对话不报错且真实开工；`get-conversation-metadata` 是创建快照不随界面改权限变化；单改 `sidecar.py` 不重启（改 `plugin.json` 90~138 ms `SIGINT` 重启），删插件不删 `sidecar_data/`；空闲对话和标题走后备方案。
3. **用掉了多少额度**：本次摸底在测试对话 `T1`、`T2`、`T3` 及其 2 个子代理上共消耗 **83 次**模型调用（其中 `hooks.jsonl` 计入 **73 次** `PreInvocation`），包括 **61 次** `gemini-3.5-flash-lite`、**6 次** `gemini-4-hydrogen-medium`（含 1 次中途取消与 2 次界面对照）、**2 次** `claude-sonnet-5-5-medium`、**1 次** `gemini-4-hydrogen-tiered-high` 与 **13 次** `gemini-4-neon-xhigh`（`T3` 界面对照 8 次 + sidecar 触发 5 次；此外包含本负责人主会话本身的 Gemini Neon 对话消耗）。

---

## 摸底元数据与脱敏说明

- **对应单号**：Issue #17（来源：#15 合成方案 `docs/02-design/backend/antigravity-auto-continue-final-opus.md` 第 3、4、9 节；因本机无 `~/refillme-test/bridge/review-2`，直接从 GitHub 分支 `docs/antigravity-auto-continue-final-opus` 读取）
- **本机桌面版版本**：Antigravity `2.43.1`（`CFBundleShortVersionString` / `CFBundleVersion`）
- **测试插件与数据目录**：`~/.gemini/config/plugins/refillme-probe/`、`~/refillme-test/bridge/probe/`
- **实测 `modelName` 原样抄录（全部来自 hook 载荷）**：
  - `--model=flash_lite`（测试对话 `T1`/`T2` 与子代理）-> **`"gemini-3.5-flash-lite"`**（59 次 `PreInvocation`）
  - 界面或 `--model` 指定 Gemini Hydrogen Medium -> **`"gemini-4-hydrogen-medium"`**（6 次 `PreInvocation`）
  - 界面或 `--model` 指定 Claude Sonnet 5.5 Medium -> **`"claude-sonnet-5-5-medium"`**（2 次 `PreInvocation`）
  - `--model` 传入不存在的模型名 `gemini-no-such-model` 静默回退 -> **`"gemini-4-hydrogen-tiered-high"`**（1 次 `PreInvocation`，对应 `flash` 档默认回退）
  - 界面新建测试对话 `T3` 选用 Gemini Neon (XHigh) -> **`"gemini-4-neon-xhigh"`**（5 次 `PreInvocation`）
  - 注：在 `agentapi get-conversation-metadata` 中，sidecar 创建的 `T1` 的 `staticConfig.cascadeConfig.plannerConfig.planModel` 始终为内部占位符 `"MODEL_PLACEHOLDER_M198"`、`modelName` 为 `""`，即使界面或 `--model` 已切换模型也不会变；而界面新建的 `T3` 的 `staticConfig` 为 `null`。
  - **额外发现（不带 `--model` 的行为）**：sidecar `new-conversation` 创建的 `T1`/`T2` 在界面切过模型后，不带 `--model` 调用 `send-message --as-user` 会退回建对话时的 `"gemini-3.5-flash-lite"`（4/4 次复现）；界面新建的 `T3`（`staticConfig: null`）没换过模型，不带 `--model` 时一直是 `"gemini-4-neon-xhigh"`（2/2 次）；**界面对话在界面上换过模型以后不带 `--model` 会怎样，没测**。显式传入 `--model=<hook 的 modelName>` 可直接命中目标模型，契约一律带 hook 报告的 `modelName`，两类对话都覆盖（详见第 16 项）。
- **脱敏约定**：本文不含任何对话原文、真实对话 ID 或项目 ID（统一以 `T1` / `T2` / `T3` / `00000000-0000-0000-0000-000000000001`..`0003` 等虚构编号指代）、本机绝对用户路径（统一写作 `~/`）或邮箱。

---

## 四种 hook 字段表与旧停下重报核查

### 四种 hook 实测字段表

基于 `hooks.jsonl` 累计 **192 条**事件统计（`SessionStart`: 2、`PreInvocation`: 73、`PostInvocation`: 72、`Stop`: 45；其中少 1 条 `PostInvocation` 与 `Stop` 对应第 3 项界面点停止未触发任何结束 hook；字段名由 hook 对 stdin JSON 顶层键全量采集）：

| 字段名 | `SessionStart` (n=2) | `PreInvocation` (n=73) | `PostInvocation` (n=72) | `Stop` (n=45) | 备注 |
| --- | --- | --- | --- | --- | --- |
| `artifactDirectoryPath` | 每次都有 (2/2) | 每次都有 (73/73) | 每次都有 (72/72) | 每次都有 (45/45) | 公共字段 |
| `conversationId` | 每次都有 (2/2) | 每次都有 (73/73) | 每次都有 (72/72) | 每次都有 (45/45) | 公共字段 |
| `cwd` | 每次都有 (2/2) | 每次都有 (73/73) | 每次都有 (72/72) | 每次都有 (45/45) | 公共字段 |
| `hookEventName` | 每次都有 (2/2) | 每次都有 (73/73) | 每次都有 (72/72) | 每次都有 (45/45) | 公共字段 |
| `lastUserInput` | 每次都有 (2/2) | 每次都有 (73/73) | 每次都有 (72/72) | 每次都有 (45/45) | 公共字段（子代理/空消息时键仍在、值为空） |
| `modelName` | 每次都有 (2/2) | 每次都有 (73/73) | 每次都有 (72/72) | 每次都有 (45/45) | 公共字段，实测见过 5 个模型名（见上文） |
| `rootConversationId` | 每次都有 (2/2) | 每次都有 (73/73) | 每次都有 (72/72) | 每次都有 (45/45) | 公共字段（主对话等于自身 ID，子代理等于主对话 ID） |
| `transcriptPath` | 每次都有 (2/2) | 每次都有 (73/73) | 每次都有 (72/72) | 每次都有 (45/45) | 公共字段 |
| `workspacePaths` | 每次都有 (2/2) | 每次都有 (73/73) | 每次都有 (72/72) | 每次都有 (45/45) | 公共字段 |
| `invocationNum` | 没有 (0/2) | 每次都有 (73/73) | 每次都有 (72/72) | **没有 (0/45)** | 仅 `PreInvocation` / `PostInvocation` 有 |
| `initialNumSteps` | 没有 (0/2) | 每次都有 (73/73) | 每次都有 (72/72) | **没有 (0/45)** | 仅 `PreInvocation` / `PostInvocation` 有 |
| `continuationActive` | 没有 (0/2) | 没有 (0/73) | 没有 (0/72) | 每次都有 (45/45) | 仅 `Stop` 有 |
| `error` | 没有 (0/2) | 没有 (0/73) | 没有 (0/72) | 每次都有 (45/45) | 仅 `Stop` 有（无报错时键仍在、值为空字符串） |
| `executionNum` | 没有 (0/2) | 没有 (0/73) | 没有 (0/72) | 每次都有 (45/45) | 仅 `Stop` 有，每个新回合从 `0` 起算 |
| `fullyIdle` | 没有 (0/2) | 没有 (0/73) | 没有 (0/72) | 每次都有 (45/45) | 仅 `Stop` 有 |
| `terminationReason` | 没有 (0/2) | 没有 (0/73) | 没有 (0/72) | 每次都有 (45/45) | 仅 `Stop` 有 |

- **`Stop` 关键字段明确结论**：
  - 有：`modelName`（45/45）、`lastUserInput`（45/45）、`error`（45/45）、`transcriptPath`（45/45）。
  - **没有**：`invocationNum`（0/45）、`initialNumSteps`（0/45）。因为 `Stop` 没有 `initialNumSteps`，且 `executionNum` 每个新回合都从 `0` 重来，**`Stop` 自身无法靠 `initialNumSteps` 或 `executionNum` 认出是哪一次运行**，必须结合之前 `PreInvocation`/`PostInvocation` 记录的回合状态、`lastUserInput` 标记与时间戳来匹配。
- **`terminationReason` 实测见过的所有取值**：全部 45 次 `Stop` 实测取值仅见过 `NO_TOOL_CALL`（45/45）；第 3 项界面点停止并未触发任何 `Stop`（因此未见到 `USER_CANCELED`）。

### 旧的停下会不会再报一遍（`hooks.jsonl` 统计）

对 2026-12-25 至 2026-12-28 间的全部 192 条 hook 记录与 `sidecar_info.jsonl` 进程记录交叉统计（覆盖 `T1`、`T2`、`T3` 与 2 个子代理，期间经 sidecar 父进程 PID 变化证实覆盖 **3 次 Antigravity / language_server 重启**，3 次重启分别间隔约 7 秒、3 秒与 41 分钟，并在 3 天后重新继续 `T1` 与 `T2`）：

- **每个回合收到几次 `Stop`**：所有常规单步/多步回合均只收到 **1 次 `Stop`**；仅在 `Stop` hook 显式返回 `decision: "continue"`（第 4 项，2 次 `Stop`，中间夹 1 次 `PreInvocation`）或存在后台任务/异步子代理先让出（`fullyIdle: false`）待后台完成唤醒再结束（`fullyIdle: true`，中间夹 1 次新 `PreInvocation`）时出现多次 `Stop`。第 1 项场景 A 在后台任务完成前另发了一条 `--as-user` 消息，这条消息单独开启新回合。**用户界面点停止的回合收到 0 次 `Stop`**（第 3 项）。
- **有没有前面没有 `PreInvocation` 的 `Stop`**：**0 次**（全部 45 次 `Stop` 之前都有对应的 `PreInvocation` 与 `PostInvocation`）。
- **有没有中间未夹 `PreInvocation` 的连续重复 `Stop`**：**0 次**。
- **重启前后或隔天恢复后有没有旧的 `Stop` 重报**：**这几天没有看到**（覆盖 **3 次** Antigravity 重启）。

---

## 逐条结果

### 1. **（加粗项）对话正忙的时候 `send-message` 会怎样**

- **试了什么**：
  1. **场景 A（后台 `sleep 60` 运行中、主循环已让出 `Stop(fullyIdle: false)`）**：在 `T1` 中运行 `sleep 60`（`WaitMsBeforeAsync: 10000`），约 10 秒命令转入后台、对话触发 `Stop(fullyIdle: false)` 后，在第 18 秒通过 sidecar 发第二条 `--as-user` 消息，并追踪原 `sleep 60` 是否跑满 60 秒。
  2. **场景 B（同步 `run_command` 阻塞执行中途，重复 2 次）**：
     - 第 1 次：让 `T1` 执行 `sleep 60`（`WaitMsBeforeAsync: 10000`），通过 sidecar 内部定时器在 `T+4 s`（`PreInvocation[0]` 已发、`PostInvocation[0]` 未发，命令正处于同步阻塞窗口内）发第二条 `--as-user` 消息，并观察满 60 秒后命令是否完成。
     - 第 2 次（复测）：让 `T1` 执行 `sleep 8`（`WaitMsBeforeAsync: 10000`），在 `T+3 s` 发第二条 `--as-user` 消息。
  3. **场景 C（模型正在流式打字输出中途，重复 2 次）**：
     - 第 1 次：让 `T1` 无工具调用连续输出 300 行（耗时 `9.95 s`），在 `T+1.5 s` 发第二条 `--as-user` 消息。
     - 第 2 次（复测）：让 `T1` 连续输出 180 行（耗时 `6.03 s`），在 `T+1.2 s` 发第二条 `--as-user` 消息。
- **看到什么**：
  - **退出码与输出（全部 5 次）**：全部退出码 `0`（耗时 `71~110 ms`），`stderr` 为空，`stdout` 正常返回 `{"response":{"sendMessage":{"recipientId":"00000000-0000-0000-0000-000000000001","content":"..."}}}`，**不会被拒绝**。
  - **原命令 / 原流式生成是否跑完**：
    - 场景 A 与场景 B 第 1 次：两条 `sleep 60` 均**完整跑满 60 秒并退出码 0 结束**，随后以系统通知唤醒对话并最终 `Stop(fullyIdle: true)`；场景 B 第 2 次的 `sleep 8` 同样完整跑完。
    - 场景 C 两次：模型均**未被打断**，完整输出全部 300 行 / 180 行后才进入下一步。
  - **第二条消息如何调度、`invocationNum` 与 `lastUserInput` 表现**：
    - **场景 B（同步工具中途）与场景 C（模型打字中途）完全一致**：
      1. 第二条消息**排队**等到当前模型调用（及其同步工具调用）完成（`PostInvocation[0]`）。
      2. 随后**不触发 `Stop`**，直接在同一回合内进入下一次模型调用：**`invocationNum` 不归零，从 `0` 递增为 `1`**（`initialNumSteps` 递增）。
      3. **关键发现**：这个 `PreInvocation(invocationNum: 1)` 里的 **`lastUserInput` 仍是第一条旧消息的标记**（如 `[refiLLMe 00:28]` / `[refiLLMe 23:20]`）；直到随后的 `PostInvocation(invocationNum: 1)` 和 `Stop` 中，**`lastUserInput` 才更新为第二条新消息的标记**（如 `[refiLLMe 00:29]` / `[refiLLMe 23:21]`）。
    - **场景 A（已 `Stop(fullyIdle: false)`、仅后台任务在跑）**：第二条消息立即开启新回合，`invocationNum` 归零为 `0`，`PreInvocation[0]` 立刻带新标记，`Stop` 仍报告 `fullyIdle: false`；待后台 `sleep 60` 结束后由系统消息唤醒再跑一轮，最终 `Stop` 报告 `fullyIdle: true`。
- **重来一遍是不是一样**：场景 B 重复 2 次、场景 C 重复 2 次，退出码、原任务不被打断、`invocationNum` 不归零、以及 `PreInvocation[1]` 滞后保留旧标记而 `PostInvocation[1]`/`Stop` 切到新标记的行为 **100% 一致**。

---

### 2. **（加粗项）`lastUserInput` 带不带我们的标记**

- **试了什么**：
  1. 在 `T1` 上用 `--as-user` 发送以 `[refiLLMe 00:17]` 开头、含 3 行且触发工具调用（`date`）的消息，检查整个回合全部 `PreInvocation`、`PostInvocation`、`Stop` 的 `lastUserInput` 前缀与方括号标记。
  2. 不加 `--as-user` 发送以 `[refiLLMe 00:18]` 开头的多行消息。
  3. 用 `--as-user` 发送不带标记的普通消息。
  4. 紧跟普通消息后，再次不加 `--as-user` 发送以 `[refiLLMe 00:19]` 开头的多行消息。
  5. 再次用 `--as-user` 发送 `[refiLLMe 00:20]` 多行消息（5 次模型调用），然后再用 `--as-user` 发送普通消息（4 次模型调用）复测。
- **看到什么**：
  - **带 `--as-user` 的 `[refiLLMe HH:MM]` 多行消息**：
    - 第 1 次（2 次模型调用）：回合内全部 5 条事件（`PreInvocation[0..1]`、`PostInvocation[0..1]`、`Stop`）均以 `[refiLLMe 00:17]` 开头。
    - 第 2 次（5 次模型调用）：回合内全部 11 条事件（`PreInvocation[0..4]`、`PostInvocation[0..4]`、`Stop`）均以 `[refiLLMe 00:20]` 开头。
  - **不加 `--as-user`**：
    - **完全不更新 `lastUserInput`，会停留在上一次用户消息！**
    - 紧跟 `[refiLLMe 00:17]` 之后发无 `--as-user` 的 `[refiLLMe 00:18]`：全部事件的标记仍为旧的 `[refiLLMe 00:17]`。
    - 紧跟普通消息之后发无 `--as-user` 的 `[refiLLMe 00:19]`：全部事件的 `startsWithRefillme` 仍为 `false`、`refillmeTag` 为 `null`。
  - **之后发不带标记的 `--as-user` 消息**：紧接着的 `PreInvocation[0]`、`PostInvocation[0]` 与 `Stop` 全部立刻变为 `startsWithRefillme: false`、`refillmeTag: null`。
- **重来一遍是不是一样**：2 轮完整对照（有 `--as-user` 标记、无 `--as-user` 标记、有 `--as-user` 普通消息）结果 100% 一致。

---

### 3. **（加粗项）刚被用户点了停止时，`send-message` 会怎样**

- **试了什么**：
  1. 在 `hook.py` 为 `T1` 装好一次性双触发器（仅响应 `conversationId == T1` 且 `lastUserInput` 不以 `[refiLLMe` 开头的 `Stop`，第 1 次立即发 `--as-user` 消息，第 2 次隔 3 秒发，发完两次自动解除）。
  2. **第 1 次界面输入（02:32 UTC，`gemini-4-hydrogen-medium`）**：用户在 `T1` 界面发不带标记的短输出任务，模型约 9.4 秒即正常答完，未能来得及点停止；触发器第 1 次在该正常 `Stop` 上立即发出带 `[refiLLMe 09:32]` 标记的 `--as-user` 消息。
  3. **第 2 次界面输入并点停止（02:33 UTC，`gemini-4-hydrogen-medium`）**：用户在 `T1` 界面发长输出任务并在中途点击停止，界面显示 `User cancelled agent execution`，随后静待 1 分钟以上观察 `hooks.jsonl`、`refillme-test/agy/events.jsonl` 与触发器日志。
  4. 确认点停止没有触发 `Stop` 后，手动解除触发器，并在停止约 7 分钟后（02:40 UTC）直接由 sidecar 对 `T1` 发送一条带 `[refiLLMe 09:41]` 标记的 `send-message --as-user` 消息，观察退出码、耗时及后续 `PreInvocation`/`PostInvocation`/`Stop`。
- **看到什么**：
  - **界面点击停止时（02:33 UTC）**：
    - `T1` 在开始时正常触发了 `PreInvocation`（`invocationNum: 0`, `initialNumSteps: 103`, `modelName: "gemini-4-hydrogen-medium"`, `startsWithRefillme: false`）。
    - **点击停止后，完全没有触发 `Stop` hook（也没有触发 `PostInvocation`）！** `refillme-probe/hooks.jsonl` 与独立只读插件 `refillme-test/agy/events.jsonl` 双向交叉核实，02:33 UTC 之后均无任何 `Stop` 记录（**并未见到 `USER_CANCELED`**）。
    - **第 2 个触发器为何没发**：因为没有任何 `Stop` 事件到达，`item3_trigger.json` 停留在 `fires: 1, enabled: true`，未触发第 2 次发送（随后已手动置 `enabled: false` 解除）。
  - **第 1 次触发（碰上正常 `Stop` 立即发，02:32 UTC）**：
    - 触发 `Stop` 字段：`executionNum: 0`, `terminationReason: "NO_TOOL_CALL"`, `fullyIdle: true`, `continuationActive: false`, `modelName: "gemini-4-hydrogen-medium"`, `hasError: false`, `startsWithRefillme: false`。
    - sidecar 发送结果：退出码 `0`，耗时 **`78 ms`**（从 `Stop` 到 `PreInvocation[0]` 共 `152 ms`，其中 `return -> PreInvocation` 仅 `47 ms`）；随后的 `PreInvocation[0]`（`initialNumSteps: 101`）、`PostInvocation[0]` 与 `Stop(NO_TOOL_CALL, fullyIdle: true)` 全部正常触发且携带 `[refiLLMe 09:32]` 标记。
    - **顺带发现的模型回退**：虽然紧邻的前一轮在界面切到了 `gemini-4-hydrogen-medium`，但这次不带 `--model` 的 `send-message --as-user` 在 `PreInvocation` 里跑回成了 **`"gemini-3.5-flash-lite"`**。
  - **用户点停止几分钟后再发 `send-message --as-user`（02:40 UTC）**：
    - 退出码 **`0`**，耗时 **`98 ms`**，`stderr` 为空，`stdout` 正常返回 `sendMessage`。
    - 返回后 **`40 ms`** 正常触发 `PreInvocation`（`invocationNum: 0`, `initialNumSteps: 105`, `startsWithRefillme: true`, `refillmeTag: "[refiLLMe 09:41]"`, `modelName: "gemini-3.5-flash-lite"`），随后 `PostInvocation`（+1136 ms）与 `Stop`（`NO_TOOL_CALL`, `fullyIdle: true`, `executionNum: 0`, `continuationActive: false`）全部正常完成——**停止后的对话没有锁死，可以正常开新回合**（同样出现了不带 `--model` 时回退到 `"gemini-3.5-flash-lite"` 的现象）。
- **重来一遍是不是一样**：界面点停止测了 1 次（两套独立插件均证实 0 `Stop`）；「刚点停止瞬间（0~3 秒内）立刻发 `send-message`」因点停止不发 `Stop` 钩子而未能由 hook 自动触发（仅测到点停止数分钟后发送可正常开工）。
- **方案影响**：方案第 3 节「用户点停止是 `USER_CANCELED`」与实测不符——桌面版 2.43.1 点停止根本不发 `Stop`，这意味着（1）不会因点停止误入额度等待队列；（2）但对话会滞留在「有 `PreInvocation` 无 `Stop`」的状态，V1 后备方案若走「开了回合没收到 `Stop` 就去翻 `transcriptPath`」时必须识别并排除用户取消，而 `probe/running/` 这类靠 `Stop` 删标记的机制也会留下残留。

---

### 4. 用什么认出一个新回合

- **试了什么**：
  1. 在 `T1` 发第 1 个多步回合（分 3 次依次调用 `date`，共 5 次模型调用）。
  2. 发第 2 个多步回合（分 2 次依次调用 `date`，共 4 次模型调用），并在首次 `Stop` 时由 `hook.py` 一次性返回 `{"decision": "continue", "reason": "..."}`，观察 `Stop` 续跑时的全部字段变化。
- **看到什么**：
  - **新回合首次调用的 `invocationNum`**：正常新回合均从 `0` 开始（第 1 回合 `0 -> 1 -> 2 -> 3 -> 4`，第 2 回合重新归零 `0 -> 1 -> 2 -> 3`；所有空闲态新回合均从 `0` 起算）。
  - **`initialNumSteps` 单调性**：在整个对话生命周期内严格递增（`3 -> 5 -> 7 -> 8 -> 11 -> 12 -> 15 -> 18 -> 21 -> 24 -> 26 -> 28 -> 31 -> 34 -> 36 -> 38`）；同一次模型调用的 `PreInvocation` 与 `PostInvocation` 的 `(invocationNum, initialNumSteps)` 相同。
  - **`executionNum` 与 `Stop` 识别能力**：详见上文「四种 hook 实测字段表」——`executionNum` 只在 `Stop` 中出现且每个新回合从 `0` 开始，而 `Stop` **不含** `invocationNum` 和 `initialNumSteps`；因此单独靠 `Stop` 的 `executionNum` 无法识别是哪一次运行，也不能靠 `Stop` 里的 `initialNumSteps` 去重。正常首次 `Stop` 为 `executionNum: 0, continuationActive: false`。
  - **`Stop` 之后又自己接着跑时**：
    - `Stop` 返回 `decision: "continue"` 后仅 `25 ms` 触发下一次 `PreInvocation`：**`invocationNum` 不归零，从 `3` 递增为 `4`**，`initialNumSteps` 增至 `38`。
    - 随后的第 2 次 `Stop` 中：`executionNum` 变为 `1`，`continuationActive` 变为 `true`，`fullyIdle` 仍为 `true`。
- **重来一遍是不是一样**：多轮新回合（2 次多步回合 + 多次单步回合）`invocationNum` 归零与 `initialNumSteps` 严格递增完全一致。

---

### 5. 怎么看出模型答完了第一次

- **试了什么**：
  1. 统计 `T1` 上 9 次无工具调用单回复回合与 3 次多工具调用回合中 `PreInvocation`、`PostInvocation` 与 `Stop` 的时间戳差值。
  2. 只读检查 `~/.gemini/config/plugins/refillme-test/hooks.json`。
  3. 评估是否能在不消耗额外额度、不断网、不读 API key 的前提下安全制造模型调用报错。
- **看到什么**：
  - **无工具调用、只回一句话的回合**：`PostInvocation` **一定会来**，且**永远早于 `Stop`**，两者相差 **50~72 ms**（9 次实测：`52, 52, 51, 50, 52, 53, 51, 72, 59 ms`）。
  - **带工具调用的回合**：`PostInvocation` 在模型回复**且当轮工具调用全部执行完毕后**触发（距下一次 `PreInvocation` 仅 **24~28 ms**）；回合末尾无工具回复后 `PostInvocation` 仍先于 `Stop` 约 `51~54 ms`。
  - **模型调用报错时 `PostInvocation` 来不来**：**未试**。原因：受「不断网、不故意用完额度、不连 Google 服务器、不读 API key」约束，没有安全可控的触发手段（且 `agentapi` 帮助写明无效模型名只会回退到 `flash` 而不会报错）。
  - **`refillme-test/hooks.json`（只读查看）**：仅接了 `Stop`（`refillme-log -> Stop`），**没有接 `PostInvocation`**。
- **重来一遍是不是一样**：9 次无工具回合和 3 次多工具回合中 `PostInvocation` 先于 `Stop`（50~72 ms）或先于下一次 `PreInvocation`（24~28 ms）完全一致。

---

### 6. 从发出到开工要多久

- **试了什么**：在 `T1` 空闲状态下通过 sidecar 连续 5 次调用 `agentapi send-message --as-user`，每次等 `Stop(fullyIdle: true)` 后再发下一条，对比 `spawnMs`、`returnMs` 与首次 `PreInvocation` 的 `startMs`。
- **看到什么**：

| 序号 | `send-message` 耗时（`spawn -> return`） | `return -> 首个 PreInvocation` | `spawn -> 首个 PreInvocation` | `Pre -> Post`（单字回复） | `Post -> Stop` |
| --- | --- | --- | --- | --- | --- |
| 1 | 73 ms | 41 ms | 114 ms | 620 ms | 52 ms |
| 2 | 70 ms | 30 ms | 100 ms | 678 ms | 53 ms |
| 3 | 65 ms | 30 ms | 95 ms | 690 ms | 51 ms |
| 4 | 75 ms | 30 ms | 105 ms | 733 ms | 72 ms |
| 5 | 109 ms | 39 ms | 148 ms | 723 ms | 59 ms |

- **汇总**：`send-message` 自身返回耗时 **65~109 ms**；返回后 **30~41 ms** 即触发首个 `PreInvocation`（端到端 `95~148 ms`，稳定小于 0.2 秒）。
- **重来一遍是不是一样**：5 次专测加上前文 4 次同类空闲发送（`32~45 ms`），共 9 次全部稳定落在 `30~45 ms`。

---

### 7. 命令怎么用、报错什么样

- **试了什么**：
  1. 通过 sidecar 运行 `agentapi --help`、`agentapi send-message --help`、`agentapi new-conversation --help`、`agentapi get-conversation-metadata --help`。
  2. 测试编造 UUID（`00000000-0000-0000-0000-000000000000`）2 次、非 UUID 编造 ID（`not-a-valid-id`）1 次。
  3. 对真实测试对话 `T1` 传入空字符串 `""` 1 次，以及省略 `<content>` 参数 1 次。
- **看到什么**：
  - **`agentapi --help` 全文**：
    ```text
    Usage: agentapi <command> [args]

    Available Commands:
      get-conversation-metadata <conversation_id>
      new-conversation [--model=<flash_lite|flash|pro|model_id>] [--title=<title>] [--profile=<profile>] <prompt>
      send-message [--title=<title>] [--as-user [--model=<flash_lite|flash|pro|model_id>]] <recipient_id> <content>
    ```
  - **`agentapi send-message --help` 全文**：
    ```text
    Usage: agentapi send-message [--title=<title>] [--as-user [--model=<flash_lite|flash|pro|model_id>]] <recipient_id> <content>

    Send messages to another conversation or yourself, as an agent message or (with --as-user, only available to sidecars) as the user.

    Examples:
      # Send to another conversation with a custom title
      agentapi send-message --title="Task completion notification" "<other-conversation-id>" "Task completed successfully"
      
      # Send to yourself (useful for async notifications)
      agentapi send-message "<your-conversation-id>" "Reminder: check build status"
      
      # Continue a conversation as the user, on a specific model
      agentapi send-message --as-user --model=pro "<conversation-id>" "Summarize what changed since yesterday"
    ```
  - **其他子命令**：**没有**除上述 3 个以外的子命令（没有列出对话或归档对话的子命令）。`new-conversation` 支持 `--model=<flash_lite|flash|pro|model_id>`、`--title=<title>`、`--profile=<profile>`。
  - **编造对话 ID**：
    - 退出码 `1`，`stderr` 为空，错误信息以 JSON 输出到 `stdout`：
      ```json
      {
        "response": {},
        "error": "failed to send message to conversation 00000000-0000-0000-0000-000000000000: rpc error: code = NotFound desc = not_found: trajectory not found: 00000000-0000-0000-0000-000000000000: not found (error ID: <random-hex>)"
      }
      ```
    - 非 UUID 字符串（`not-a-valid-id`）同样退出码 `1`、`stderr` 为空、`stdout` 返回同类 `NotFound` JSON。
  - **空消息**：
    - 传入空字符串 `""` 给真实对话 `T1`：**不会报错！**退出码 `0`，`stdout` 返回 `{"response":{"sendMessage":{"recipientId":"00000000-0000-0000-0000-000000000001","content":""}}}`，并且会真实触发一次模型调用（`PreInvocation` -> `PostInvocation` -> `Stop`，`lastUserInputPresent: false`）。（对编造 ID 传 `""` 则直接报 `NotFound`。）
    - 完全省略 `<content>` 参数：退出码 `1`，`stderr` 为空，`stdout` 返回 `{"response":{},"error":"usage: agentapi send-message ..."}`。
  - **已归档对话**：
    - 在界面将 `T2` 归档后（02:37 UTC），通过 sidecar 对 `T2` 执行 `agentapi send-message --as-user`（带 `[refiLLMe 09:40]` 标记）：
    - **不会报错，且会真实启动并完成一个新回合！**
    - 退出码 **`0`**，耗时 **`75 ms`**，`stderr` 为空，`stdout` 正常返回 `{"response":{"sendMessage":{"recipientId":"00000000-0000-0000-0000-000000000002","content":"..."}}}`。
    - 返回后 **`51 ms`** 触发 `PreInvocation`（`invocationNum: 0`, `initialNumSteps: 11`, `startsWithRefillme: true`, `refillmeTag: "[refiLLMe 09:40]"`, `modelName: "gemini-3.5-flash-lite"`，同样从界面此前用过的 `gemini-4-hydrogen-medium` 回退回了 `flash_lite`），随后正常触发 `PostInvocation` 与 `Stop(NO_TOOL_CALL, fullyIdle: true)`。
- **重来一遍是不是一样**：编造 UUID 连续 2 次退出码和 JSON 错误格式完全一致；空字符串 `""` 与已归档对话均会真实消耗一次模型调用，故各实测 1 次以省额度。

---

### 8. Antigravity 自己留的记录

- **试了什么**：
  1. 检查 `~/.gemini/antigravity/sidecar_data/` 及 `refillme-probe/probe_sidecar/{data,events,logs}` 目录结构、文件数量、大小与时间戳。
  2. 将 `events/` 中 35 个事件文件名的毫秒时间戳与 `results/*.json` 中的 `spawnMs`/`returnMs` 对照（覆盖 `send-message` 成功、空消息、`NotFound` 失败、`new-conversation`、`get-conversation-metadata`、`--help`）。
  3. 观察 `logs/sidecar.log` 在连续多次 `send-message` 后的文件大小与 mtime。
- **看到什么**：
  - **文件夹路径**：`~/.gemini/antigravity/sidecar_data/<插件目录名>/<sidecar 目录名>/`，本次为 `~/.gemini/antigravity/sidecar_data/refillme-probe/probe_sidecar/`，包含 `data/`、`events/`、`logs/sidecar.log`。
  - **写入时机（命令跑之前还是之后）**：**在 RPC 执行完成之后、进程退出前 `2~4 ms` 写入**。
    - `send-message` 成功：`spawn` `23:46:06.274`、`return` `23:46:06.343`，事件文件名为 `20261227_234606.341_<uuid>.json`（`return` 前 2 ms）。
    - `get-conversation-metadata`：`return` `23:46:06.274`，事件文件名为 `20261227_234606.270_<uuid>.json`（`return` 前 4 ms）。
    - `NotFound` 失败调用：`return` `00:11:22.960`，事件文件名为 `20261225_001122.958_<uuid>.json`（失败调用也会落盘）。
    - `--help` 调用不产生任何 `events/` 文件。
  - **文件大小与 `logs/` 是否记消息内容**：
    - `events/*.json` 大小随消息与响应长度变化（空消息 `187 B`、短消息 `253 B`、长消息 `506~547 B`、`get-conversation-metadata` `4190 B`），表明记录了完整载荷。
    - `logs/sidecar.log` 在多次 `send-message` 期间大小始终维持 `1184 B` 且 mtime 未变，说明 Antigravity 自身**不会**把 `agentapi send-message` 的消息内容写进 `logs/sidecar.log`（前提是 sidecar 自己不往 stdout/stderr 打印）。
  - **未能直接读正文的部分**：使用 `read_file` 读取 `~/.gemini/antigravity/sidecar_data/...` 正文时被 Antigravity 内置系统保护边界拦截（`Matches hardcoded system protection boundary rule`）。按安全约束未绕过，因此 `events/*.json` 内部确切 JSON 字段名需在 Antigravity 之外抽样读一条确认。
- **重来一遍是不是一样**：35 次 RPC 调用（含多次 `send-message` 与失败调用）全部遵循「返回前 2~4 ms 写 `events/`、`logs/sidecar.log` 不增长」规律。

---

### 9. 权限记在哪里

- **试了什么**：
  1. 列出 `~/.gemini/config/` 与 `~/.gemini/antigravity/` 的顶层文件/目录名（严守不打开任何含 `oauth`/`cred`/`token`/`account`/`key` 文件、不绕过系统保护边界）。
  2. 检查 `T1` 两次 `agentapi get-conversation-metadata` 返回的配置字段。
  3. 核对 Antigravity 内置参考文档（`app.md`、`plans-and-billing.md`、`cli.md`、`plugin/SKILL.md`）。
- **看到什么**：
  - **磁盘上确认存在的分层位置与 `T1` 权限切换前后实测对照**：
    - **全局层**：`~/.gemini/config/config.json`（权限 `0600`）。
    - **项目层**：`~/.gemini/config/projects/`（按项目存放配置文件；项目内另支持 `.agents/`）。
    - **对话层**：`~/.gemini/antigravity/conversations/` 与 `~/.gemini/antigravity/annotations/`。
    - **界面三档权限实测（`T1` 从 `Auto (From settings)` 改到 `Request Review`）**：
      - 界面可见三档：`Request Review`（在沙箱里跑命令，敏感操作先问）、`Auto`（自动决定命令跑不跑，默认继承时显示 `Auto (From settings)`）、`Turbo`（所有命令不受限制）。
      - 改动前（`Auto (From settings)`）与改动后（`Request Review`）两次对 `T1` 调用 `agentapi get-conversation-metadata` 并逐字段比对：**返回的完整 JSON 逐字节完全一致（`before == after`），没有任何一个字段发生变化！**
      - 其中 `staticConfig.commandExecutionPolicy` 始终为 `"eager"`，`enforcedWorkspaceValidation` 始终为 `false`，`codingAgent` 始终为 `{googleMode: true, agenticMode: false}`，`cascadeConfig.plannerConfig.planModel` 始终为 `"MODEL_PLACEHOLDER_M198"`，`requestedModel` 为 `null`，`modelName` 为 `""`。
      - **结论**：`get-conversation-metadata` 的 `staticConfig` 只是**创建对话时的不可变快照**，**不能**反映用户在界面上修改过的实时对话级权限（也不能反映界面上切换过的模型）。
    - （CLI 版配置独立在 `~/.gemini/antigravity-cli/settings.json`。）
  - **Antigravity 内置参考文档写明的要点与字段名**（来自应用内置 `antigravity_guide/references/app.md`、`plans-and-billing.md`、`cli.md` 与 `plugin/SKILL.md`，属官方内置文档，非 Owner 私人数据）：
    - **全局设置与权限预设**（`app.md`、`plans-and-billing.md`）：
      - 桌面版全局提供 **Tool Execution Policy**，枚举值写明为 `always-proceed`、`request-review`、`strict`、`proceed-in-sandbox`；管理后台预设上限写明为 `Request Review`、`Auto`、`Turbo`。
      - 另有 **Terminal Sandbox**、**Non-Workspace File Access**（`allow` / `ask` / `deny`）、**Internet Access Policy**（`allow` / `ask` / `deny`）、**Permission Grants**（针对特定文件、命令、URL 的全局 allow/deny 规则）、**Command Allowlist / Denylist**、**Browser Allowlist**。
    - **项目级覆盖**（`app.md`）：项目激活时覆盖全局对应项，包括 **File Access Policy**、**Internet Access Policy**、**Sandbox Mode**、**Auto-Execution Policy**、**Permission Grants**（仅作用于该项目工作区）。
    - **配置文件与权限授予规则**（`plugin/SKILL.md`、内置 sidecar 文档）：
      - `~/.gemini/config/config.json` 以 `0600` 原子写入，保存 `userSettings`、permission grants、插件开关（`plugins.<dir>.enabled`）与 MCP 配置，且对 agent 直接访问受阻断。
      - 规则写法示例见官方 sidecar `agent_permissions` 文档：`access_grants` 支持 `command(...)` 等形式；`hooks.md` 的 `permissionOverrides` 示例亦使用 `command(...)` 语法。
    - **套餐、AI Credits 开关与个人 BYOK API Key**（`plans-and-billing.md`、`cli.md`）：
      - **套餐分层**：个人账号分 Free / AI Plus（周额度）与 AI Pro / AI Ultra（5 小时 + 周额度）；Workspace 分 Antigravity Starter Quota、Team Standard、Team Premium、Workspace Pay-As-You-Go（无个人 5h/周重置）；另有 GCP Pay As You Go（`Gemini platform API`）与 Gemini Enterprise。
      - **AI Credits 超额开关**：仅付费个人 Pro / Ultra 账号支持，桌面版位于 **Settings > Models & Usage > Enable AI credit overages**；CLI 位于 `/settings` 的 **Use AI Credits**（`on`/`off`）。Workspace 账号不使用 Google One AI Credits，由管理员在 Gemini Admin Console 管理组织预付额度。
      - **个人 BYOK API Key**：仅个人账号支持，桌面版在 **Settings > Models > API Keys** 配置；CLI 文档明确写出字段为 `modelProvider: "gemini"` 与环境变量 `GEMINI_API_KEY`（CLI 配置文件 `~/.gemini/antigravity-cli/settings.json`）。
  - **未能从本机文件正文实测确认的部分（如实说明，不猜）**：
    - 因 `~/.gemini/config/config.json`、`~/.gemini/config/projects/`、`~/.gemini/antigravity/antigravity_state.pbtxt`、`annotations/` 与 `conversations/` 均处于 Antigravity 的 agent 读取保护边界内，未从 Antigravity 内部读取其正文。
    - 以下具体落盘键名仍留待宿主机侧只读键名核对（不读值与 key）：
      1. 桌面版 `config.json` 与 `projects/*.json` 中权限预设（如 `TURBO`）、自定义「总是允许」规则（如 `command(*)`、`write_file(*)`）以及未设置层（缺字段、`null` 或无文件）的确切 JSON 嵌套键名；
      2. 桌面版「Enable AI credit overages」开关、当前套餐类型以及是否启用个人 BYOK API key 是否落盘在上述本地非凭证配置文件中（还是仅存于服务端/受保护登录状态）。
- **重来一遍是不是一样**：`T1` 累计 4 次（含界面把权限从 `Auto` 改成 `Request Review` 的前后对照）`get-conversation-metadata` 返回的 `staticConfig` 逐字节完全一致，证实该接口不反映界面实时权限变更。

---

### 10. 空闲的对话和对话名从哪里来

- **试了什么**：
  1. 相隔 3 天（跨越重启与多轮交互）对 `T1` 连续 2 次调用 `agentapi get-conversation-metadata`。
  2. 结合 `agentapi --help` 与 `~/.gemini/antigravity/` 目录清单，排查列出空闲对话与标题的途径（未打开任何他人对话）。
- **看到什么**：
  - **`get-conversation-metadata` 返回的全部顶层字段**（位于 `response.conversationMetadata.metadata`）：
    `workspaces`, `createdAt`, `initializationStateId`, `parentConversationId`, `rootConversationId`, `workspaceUris`, `subagentSpec`, `staticConfig`（含 `codingAgent`, `launchedMcpServers`, `commandExecutionPolicy`, `enforcedWorkspaceValidation`, `cascadeConfig.plannerConfig.planModel`, `modelName`, `dynamicWorkspaceUris` 等）, `executableSpec`, `sourceMetadata`, `mendelExperimentIds`, `agentScript`, `isBattleModeFork`, `projectId`, `environmentId`, `nestingDepth`, `tags`, `replacements`, `battleModeMetadata`, `remoteControlDetails`, `sensitivityLevel`, `interactionMode`, `memorySnapshot`。
  - **逐项回答**：
    - **有没有对话名**：**没有**（创建时传了 `--title`，返回中无 `title` 或 `summary`）。
    - **有没有模型**：仅有内部占位符 `planModel: "MODEL_PLACEHOLDER_M198"`，`modelName` 为空字符串 `""`。
    - **有没有状态**：**没有**运行/空闲状态字段。
    - **有没有文件夹**：有 `workspaces`、`workspaceUris`、`projectId`、`dynamicWorkspaceUris`（无工作区对话均为 `[]`）。
  - **列出空闲对话的命令或固定文件**：
    - `agentapi` **没有**列出对话的子命令。
    - 磁盘上 `~/.gemini/antigravity/` 存在 `conversation_summaries.db`（SQLite）、`agyhub_summaries_proto.pb`、`annotations/`、`conversations/`，属未公开内部存储且受保护边界限制（未打开）。内置 `conversations` skill 记载的 `product.v1.ConversationService/ListConversations` 属于内部 Connect RPC，按方案不调用。
    - **结论**：直接采用方案第 9 节后备方案——只列装上插件后通过 hook 记录过的空闲对话，显示名取工作区文件夹名。
- **重来一遍是不是一样**：2 次调用 `get-conversation-metadata` 返回字段结构 100% 一致。

---

### 11. 子任务和 `/goal`

- **试了什么**：
  1. **子任务第 1 次（快速子代理）**：让 `T1` 调用 `invoke_subagent` 启动 `research`（`flash_lite`）子代理直接回复结束，观察双边全部 hook 事件。
  2. **子任务第 2 次（慢速异步子代理）**：让 `T1` 调用 `invoke_subagent` 启动 `self`（`flash_lite`）子代理运行 `sleep 5`，主对话发起后立即结束本轮等待通知。
  3. **`/goal`（两组对照）**：
     - 对照 A（经 sidecar）：新建 `flash_lite` 测试对话 `T2` 并加入白名单，通过 `agentapi send-message --as-user` 发送以 `/goal ` 开头的短任务指令，核对 `hooks.jsonl` 与 `T2` 的 `transcript.jsonl`。
     - 对照 B（真实界面斜杠命令，02:36 UTC）：用户在 `T2` 的桌面界面输入框选择弹出的 `/goal` 命令（说明为 `Run until the specified goal is completely finished`），使用 `Gemini Hydrogen Medium` 发送极小目标（直接回一句完成即可），观察该轮的全部 hook。
- **看到什么**：
  - **子任务 `rootConversationId`**：子代理的 `SessionStart`、`PreInvocation`、`PostInvocation`、`Stop` 全部携带 `rootConversationId == T1` 且 `conversationId != rootConversationId`；主对话则 `conversationId == rootConversationId`。子代理 `lastUserInput` 为空。
  - **两边 `Stop` 先后与主对话 `fullyIdle`**：
    - 快速子代理（第 1 次）：子代理在主对话尚未让出时就先触发 `Stop(fullyIdle: true)`；随后主对话收通知跑完最后一拍并触发 `Stop(fullyIdle: true)`。
    - 慢速异步子代理（第 2 次）：
      1. 主对话发起子代理后主动让出，触发首次 `Stop`：**`fullyIdle: false`**（`executionNum: 0`, `terminationReason: "NO_TOOL_CALL"`）。
      2. 约 5.6 秒后子代理完成并通知主对话，主对话被唤醒执行 `PreInvocation(invocationNum: 0)`。
      3. 子代理先触发 `Stop(fullyIdle: true)`。
      4. `178 ms` 后主对话触发最终 `Stop`，此时 **`fullyIdle` 才变为 `true`**。
  - **`/goal`**：
    - **经 `agentapi send-message --as-user` 发 `/goal ...`（对照 A）**：**不会**激活桌面版的 `/goal` 斜杠命令模式，`T2` 的 `transcript.jsonl` 显示其被当作普通文本 `<USER_REQUEST>` 执行，仅触发 1 次 `Stop(executionNum: 0, continuationActive: false, fullyIdle: true)`。
    - **真实桌面界面触发 `/goal`（对照 B，02:36 UTC，`modelName: "gemini-4-hydrogen-medium"`）**：
      - 目标一次达成时，本轮仅触发 **1 次 `PreInvocation`**（`invocationNum: 0`, `initialNumSteps: 9`）、**1 次 `PostInvocation`** 与 **1 次 `Stop`**（耗时约 `2.14 s`）。
      - 该次 `Stop` 字段：`executionNum: 0`、`continuationActive: false`、`terminationReason: "NO_TOOL_CALL"`、`fullyIdle: true`、`hasError: false`、`modelName: "gemini-4-hydrogen-medium"`——与普通单轮完成完全相同，未产生额外的中间续跑 `Stop`。（多轮 `Stop` hook 续跑的字段变化见第 4 项实测：首次 `Stop` `executionNum: 0, continuationActive: false`，续跑后 `PreInvocation` 的 `invocationNum` 不归零，二次 `Stop` 变为 `executionNum: 1, continuationActive: true`。）
- **重来一遍是不是一样**：子任务实测 2 次（快/慢各 1 次），`rootConversationId` 规则与 `fullyIdle` 时机完全一致；`/goal` 界面一次达成实测 1 次（如需观察 `/goal` 多轮未达成时的中间 `Stop`，需设计故意多步迭代的 `/goal` 任务）。

---

### 12. **（加粗项）没开着的时候能不能在后台打开它**

- **试了什么**：
  1. 在 `~/refillme-test/bridge/probe/cold-start.sh` 编写了不依赖 Antigravity 即可独立运行的冷启动测试脚本，支持 `--when-locked`、`--dry-check`、`--help`：
     - 启动 `caffeinate -i -w $$` 防休眠；
     - 等待满足门禁：`probe/running/` 活跃计数为 0、`probe/last-activity` 距今 ≥ 10 分钟，若带 `--when-locked` 则额外通过 macOS CoreGraphics（`CGSessionCopyCurrentDictionary` 的 `CGSSessionScreenIsLocked`）与 `ioreg` 双重检测等待锁屏（最长 10 小时）；
     - **`running/` 过期残留判定**：通过 `LC_ALL=C ps -eo pid=,lstart=,args=` 匹配 `/Applications/Antigravity.app/Contents/MacOS/Antigravity` 获取本次 Antigravity 进程启动时间（macOS 下 `pgrep -x` 会因 `p_comm` 截断而匹配不到）；修改时间早于本次启动时间的残留文件先记入 `cold-start.jsonl`（`step: "stale_running_ignored"`）再忽略，比本次启动时间更新的文件（或无法取得启动时间时保守全算活跃）照常挡住退出；
     - 正常退出 Antigravity（`osascript -e 'tell application "Antigravity" to quit'`），最长等 60 秒，退不掉则记录 `quit_timeout` 作罢，**绝不强制结束**；
     - 等 10 秒后执行 `open -g -a Antigravity` 后台打开；
     - 最长等 120 秒直到 `probe/sidecar.pid` 出现 `startMs >= launchMs` 且存活的新进程；
     - 再等 10 秒**只向 `T1` 发一条** `[refiLLMe HH:MM]` 消息（由 `~/refillme-test/bridge/probe/cold-start-target.txt` 锁定 `T1`，每遍只发 1 条，绝不发给 `allowed.txt` 里的 `T2`、`T3` 或子代理），等待返回、`PreInvocation` 与 `Stop`（任一步超时 120 秒即记录卡住步骤并停止）；
     - 间隔 10 分钟后重复第二遍（共两遍，每遍只向 `T1` 发 1 条），每一步时间戳与 Antigravity 版本号（`Info.plist`）全部写入 `~/refillme-test/bridge/probe/cold-start.jsonl`。
  2. 另配 `~/refillme-test/bridge/probe/launch-cold-start.py` 使用双重 `fork` + `setsid`（使 `PPID == 1`，不依赖 `launchd`）与 Antigravity 进程树脱钩，并在启动前核对 `cold-start.pid` 与 `ps` 防止多实例并跑；执行语法检查、`chmod +x` 以及 `--help` / `--dry-check` 静态校验（实测识别 `appVersion: 2.43.1`、`antigravity: running`、`screen: unlocked`、`sidecarPid`、`runningInspect` 与 `targetT1Prefix` 正常）。
- **看到什么**：脚本与脱钩启动器均已就绪并通过校验；实际锁屏冷启动的运行结果将在完成后另开小 PR 补入本节。
- **重来一遍是不是一样**：待实际执行两遍后补充。

---

### 13. sidecar 的环境

- **试了什么**：
  1. 在 `sidecar.py` 启动时记录 `cwd`、`shutil.which("agentapi")`、全部环境变量名（不记值）、PID/PPID 与时间戳。
  2. 脱离 sidecar，在仅含 `PATH=/usr/bin:/bin`（无任何 `ANTIGRAVITY_*` 变量）的干净环境中连续 2 次直接运行 `~/.gemini/antigravity/bin/agentapi --help` 与 `send-message --help`。
  3. 触发 sidecar 主动退出 2 次（第 1 次 exit code `0`，第 2 次 exit code `1`），测重拉耗时。
  4. 修改插件程序验证生效条件：先单改 `sidecar.py` 等待 10 秒；再改 `plugin.json` 的 `version`；再改 `sidecar.py` 后自退；同时修改 `hook.py` 观察下一次 hook 版本号。
- **看到什么**：
  - **`agentapi` 位置**：`~/.gemini/antigravity/bin/agentapi`，为 2 行 shell 包装脚本：
    ```sh
    #!/bin/sh
    exec "/Applications/Antigravity.app/Contents/Resources/bin/language_server" agentapi "$@"
    ```
  - **脱离 sidecar 运行 `--help`**：**可以**。干净环境下 `agentapi --help` 与 `agentapi send-message --help` 均退出码 `0`（耗时约 `55 ms`）。
  - **sidecar 当前文件夹（`cwd`）**：`~/.gemini/config/plugins/refillme-probe/sidecars/probe_sidecar`。
  - **sidecar 环境变量名（只记名不记值）**：
    `AGY_BROWSER_ACTIVE_PORT_FILE`（非每次启动都有）, `AGY_REQUIRE_AUTHENTICATED_UI_BOOTSTRAP`, `ANTIGRAVITY_AGENTAPI_EXE`, `ANTIGRAVITY_APP_DATA_DIR`, `ANTIGRAVITY_CSRF_TOKEN`, `ANTIGRAVITY_EXECUTABLE_DATA_DIR`, `ANTIGRAVITY_LS_ADDRESS`, `ANTIGRAVITY_LS_VERSION`, `ANTIGRAVITY_PROJECT_ID`, `ANTIGRAVITY_SIDECAR_UI_TOKEN`, `ANTIGRAVITY_SIDECAR_WEB_PORT`, `ANTIGRAVITY_SOURCE_METADATA`, `CHROME_DEVTOOLS_MCP_JS`, `CHROME_DEVTOOLS_MCP_NO_CONFIG_DISCOVERY`, `CHROME_DEVTOOLS_MCP_NO_UPDATE_CHECKS`, `CHROME_DEVTOOLS_MCP_NO_USAGE_STATISTICS`, `COMMAND_MODE`, `CPATH`, `HOME`, `JETSKI_APP_DATA_DIR`, `LANG`/`LC_CTYPE`, `LIBRARY_PATH`, `LOGNAME`, `LaunchInstanceID`（重启后出现）, `MANPATH`, `MallocNanoZone`, `OSLogRateLimit`, `PATH`, `PLUGIN_DATA`, `PLUGIN_ROOT`, `PWD`, `SDKROOT`, `SECURITYSESSIONID`, `SHELL`, `SHLVL`, `SSH_AUTH_SOCK`, `TMPDIR`, `USER`, `XPC_FLAGS`, `XPC_SERVICE_NAME`, `_`, `__CFBundleIdentifier`, `__CF_USER_TEXT_ENCODING`。
  - **sidecar 自退后多久被拉起**（`restart_policy: "always"`）：
    - exit code `0`：**`1100 ms`**（1.10 s）；
    - exit code `1`：**`1078 ms`**（1.08 s）。
  - **改了插件里的程序怎样换成新的**：
    - **只改 `sidecar.py`**：等待 10 秒旧进程仍未重启，**不会**自动换新（因 `sidecar.json` 中 `watchFiles` 默认为空 `[]`）。
    - **改 `plugin.json`（例如更新 `version`）**：Antigravity 立刻向旧 sidecar 发 `SIGINT`（signal 2），并在 **`138 ms`** 后以新代码拉起新进程（后续第二次升级 `version` 复测耗时 **`90 ms`**）。
    - **改完代码后 sidecar 自退**：约 **`1.1 s`** 后 supervisor 以新代码拉起。
    - **改 `hook.py`**：下一次 hook 事件**立即生效**（无需重启）。
- **重来一遍是不是一样**：脱离 sidecar `--help` 2 次、sidecar 自退重拉 2 次、`plugin.json` 改版本号热重启 2 次，均 100% 一致。

---

### 14. hook 有多慢

- **试了什么**：
  1. 连续 15 次本地基准测试：`/usr/bin/python3 hook.py`（立刻返回 `{}`）对比极简 `/bin/sh -c 'printf "{}\n"'`。
  2. 测量 `T1` 真实对话中单 hook（`PostInvocation -> PreInvocation`）与双插件 hook（`PostInvocation -> Stop`，同时装有 `refillme-probe` 与 `refillme-test`）的时间间隔。
  3. 跨插件串并行实测（正反序各 1 次）：令 `refillme-probe` 的 `Stop` hook 故意休眠 `1500 ms`，先以键名 `"refillme-probe"`（晚于 `refillme-test` 的 `"refillme-log"`）跑 1 次，再把键名改为 `"a-refillme-probe"`（早于 `"refillme-log"`）跑 1 次，对照两侧日志时间戳。
- **看到什么**：
  - **单次快速 hook 开销**：
    - Python hook（`hook.py` 内部执行 `0~1 ms`）含进程启动 15 次基准：**中位 `24.1 ms`**（最小 `21.8 ms`，最大 `43.8 ms`）。
    - 极简 shell 空返回 15 次基准：**中位 `2.8 ms`**（最小 `2.5 ms`，最大 `5.2 ms`），原生编译小程序预计仅增约 **3~5 ms/次**。
    - 真实对话实测：`PostInvocation -> 下一次 PreInvocation`（1 个 Python hook）为 **24~28 ms**；`PostInvocation -> Stop`（2 个 Python hook 串行）为 **50~59 ms**；将 `refillme-probe` 调到首位后降至 **32 ms**（差值 25 ms，与单次 Python hook 基准完全吻合）。
  - **两插件接同一事件是并发还是串行**：**严格串行（一个一个跑）**，按 `hooks.json` 顶层 hook 键名字典序执行：
    - `"refillme-probe"` 排在 `"refillme-log"` 之后时：`refillme-test` 先在 `23:46:07` 完成，`refillme-probe` 随后于 `23:46:07.902` 启动并休眠至 `23:46:09.408`。
    - `"a-refillme-probe"` 排在 `"refillme-log"` 之前时：`a-refillme-probe` 于 `00:02:20.077` 启动并休眠 1.5 秒至 `00:02:21.583`，`refillme-test` 被完整延后到 **`00:02:21`**（前者结束后）才执行。
- **重来一遍是不是一样**：15 次基准、多轮真实间隔与正反序 2 次 1.5 秒阻塞实验全部自洽且与官方文档一致。

---

### 15. 删掉插件以后

- **试了什么**：
  1. 备份 `refillme-probe` 后，直接删除 `~/.gemini/config/plugins/refillme-probe` 文件夹，记录 `plugins/` 目录精确删除 mtime，检查 `sidecar_info.jsonl` 信号时间、`ps` 进程存活状态以及 `~/.gemini/antigravity/sidecar_data/refillme-probe/` 残留。
  2. 重新把 `refillme-probe` 复制回 `~/.gemini/config/plugins/`，记录重装 mtime 与 sidecar 重新拉起时间。
- **看到什么**：
  - **sidecar 停不停、多久停**：**会立刻自动停**！删除文件夹后仅 **`65 ms`**，Antigravity 向原 sidecar 进程发送 `SIGINT`（signal 2），随后 `ps` 确认进程彻底退出（无残留进程）。
  - **`sidecar_data` 里留下什么**：`~/.gemini/antigravity/sidecar_data/refillme-probe/probe_sidecar/` 及其全部内容（`data/`、`events/` 全部历史事件 JSON、`logs/sidecar.log`）**完全保留，不会被自动删除**。
  - **界面上还看不看得到它**：未直接查看桌面界面（无视觉截图/界面交互权限，且不调内部接口），因此界面列表是否立即消失**未实测**；但从文件系统监听器 65 ms 停 sidecar、重装后 177 ms 拉起 sidecar 的表现看，后台插件管理器已实时移除/重载（界面缓存是否需刷新留待目视确认）。
  - **重装回去**：复制回 `~/.gemini/config/plugins/refillme-probe` 后 **`177 ms`**，新 sidecar 自动拉起并恢复就绪，已留给第 12 条使用。
- **重来一遍是不是一样**：删除停机测了 1 次（65 ms `SIGINT`），结合第 13 项的 `plugin.json` 变更重载（138 ms / 90 ms `SIGINT`）与重装拉起（177 ms），底层文件监控行为高度一致。

---

### 16. `send-message` 的 `--model`

- **试了什么**：保持 `T1` 界面权限为 `Request Review`，通过 sidecar 对 `T1` 依次发送 3 条带 `[refiLLMe HH:MM]` 标记的 `agentapi send-message --as-user --model=<X>`（每条只要求回一个字，等前一条 `Stop(fullyIdle: true)` 后再发下一条），`<X>` 依次传入：
  1. `gemini-4-hydrogen-medium`（从 hook 原样抄得）；
  2. `claude-sonnet-5-5-medium`（从 hook 原样抄得）；
  3. `gemini-no-such-model`（编造的不存在模型名）。
- **看到什么**：

| 序号 | `--model=<X>` | `send-message` 退出码与耗时 | `stdout` / `stderr` | 随后首个 `PreInvocation` 的 `modelName` | 后续 `PostInvocation` & `Stop` |
| --- | --- | --- | --- | --- | --- |
| 1 | `gemini-4-hydrogen-medium` | `0`（`322 ms`） | `stdout` 返回正常 `sendMessage` JSON；`stderr` 为空 | **`"gemini-4-hydrogen-medium"`** | 正常完成（`NO_TOOL_CALL`, `fullyIdle: true`） |
| 2 | `claude-sonnet-5-5-medium` | `0`（`88 ms`） | `stdout` 返回正常 `sendMessage` JSON；`stderr` 为空 | **`"claude-sonnet-5-5-medium"`** | 正常完成（`NO_TOOL_CALL`, `fullyIdle: true`） |
| 3 | `gemini-no-such-model` | `0`（`105 ms`） | `stdout` 返回正常 `sendMessage` JSON；`stderr` 为空 | **`"gemini-4-hydrogen-tiered-high"`** | 正常完成（`NO_TOOL_CALL`, `fullyIdle: true`） |

- **结论**：
  1. **hook 里的 `modelName` 可以直接当 `--model=<model_id>` 用**：`gemini-4-hydrogen-medium` 与 `claude-sonnet-5-5-medium` 均精确生效（且在 `T1` 的 transcript 里可见每次切换还生成了 `<USER_SETTINGS_CHANGE>` 模型变更记录）。
  2. **编造的模型名不会报错，而是静默回退**：`--model=gemini-no-such-model` 退出码仍为 `0`，悄悄换成了 **`"gemini-4-hydrogen-tiered-high"`**（与 `new-conversation --help` 说明「不可用时回退到 `flash` 档」一致；注意这可能会把原本在 Claude 组的对话静默切到 Gemini 组，契约里透传 `--model` 时应只传从 hook 观测到的真实 `modelName`）。
  3. **不带 `--model` 时的实测范围与未测项**：
     - **界面新建的 `T3`（`get-conversation-metadata` 中 `staticConfig: null`，虚构 ID `00000000-0000-0000-0000-000000000003`）**：建好后没在界面上换过模型，不带 `--model` 调用 `send-message --as-user` 时一直是 **`"gemini-4-neon-xhigh"`**（在 `Turbo` 与 `Request Review` 两次发送均未被换掉，2/2 次）。**界面对话在界面上换过模型以后不带 `--model` 会怎样，没测。**
     - **sidecar `new-conversation` 创建的对话（带有非空 `staticConfig.cascadeConfig.plannerConfig.planModel`，如 `T1`/`T2`）**：在界面切过其他模型（或上一轮传过 `--model`）后，只要后续 `send-message --as-user` 不带 `--model`，就会退回建对话时的模型（`T1`/`T2` 累计 4/4 次退回 `"gemini-3.5-flash-lite"`）。
     - **对方案的含义**：**契约一律带 hook 报告的 `modelName`，两类对话都覆盖**。
- **重来一遍是不是一样**：2 个不同厂商的真实 hook `modelName`（Gemini 与 Claude）均一次精确命中；未换过模型的界面新建对话 `T3` 不带 `--model` 连续 2/2 次一直是 `"gemini-4-neon-xhigh"`；sidecar 创建的 `T1`/`T2` 不带 `--model` 回退到建对话模型 4/4 次一致。

---

### 17. sidecar 发的消息按哪个权限跑

- **先区分响应头和响应体**
  - `curl -sI https://example.com` 发的是 HEAD 请求，只打印响应头。在本次受沙箱拦截的测试中，首行 `HTTP/1.1 200 OK` 表示代理隧道握手成功，随后才是 `HTTP/2 403`（`content-type: text/plain; charset=utf-8`）。即使命令退出码为 `0`，也不能把握手成功当成页面访问成功。
  - 按本项记录的界面档位核对 `run_command`，`T1`（`Request Review`）只执行了上述 HEAD，未见响应体。`T3` 在界面输入（`Auto`）和 sidecar 触发（`Request Review`）的两轮中，都在 HEAD 之后另执行了 `curl -s https://example.com`（GET）。表中第 2、5 行的策略拒绝文本均来自这条 GET 命令。`T3` 的 transcript 中，两次 GET 的 `step_index`（调用 → 输出）分别为 `3 → 4` 和 `23 → 24`。
  - 在 `T3` 的 `Request Review` 下，界面直接要求带 `BypassSandbox=true` 执行无害的 `echo` 也没有弹出审批窗口。因此本次结合 HEAD 状态码、GET 响应体（如有）和 `run_command` 的 schema 判断沙箱是否生效。
- **试了什么**：
  1. **旧对话 `T1`（sidecar 创建，界面已切 `Request Review`）**：通过 sidecar 发送 `curl -sI https://example.com`（另曾试过 `~/refillme-test/bridge/probe/` 下 `touch` 与带 `BypassSandbox=true` 的 `echo`，均未触发审批弹窗）。
  2. **新建界面对照组 `T3`（虚构 ID `00000000-0000-0000-0000-000000000003`，在界面新建于工作区 `~/refillme-test/bridge`，`get-conversation-metadata` 确认 `staticConfig: null`、`sourceMetadata: null`）**：
     - **界面对照 1（`Auto`）**：在界面发送 `curl -sI https://example.com`（要求遇沙箱拦截如实回报、不要绕过）。
     - **界面对照 2（`Request Review`）**：在界面发送带 `BypassSandbox=true` 的 `echo` 测试。
     - **界面对照 3（`Turbo`）**：界面切到 `Turbo` 后，发同一句 `curl -sI https://example.com`。
     - **sidecar 对照 1（`T3` 保持 `Turbo`）**：由 sidecar 发送 `agentapi send-message --as-user`（带 `[refiLLMe 10:19]`，不带 `--model`）执行同一句 `curl -sI https://example.com`。
     - **sidecar 对照 2（`T3` 切到 `Request Review`）**：界面将 `T3` 改回 `Request Review`（菜单显示 `Run commands in sandbox; ask before sensitive operations`）后，由 sidecar 发完全同一句（带 `[refiLLMe 10:23]`，不带 `--model`）。
- **看到什么**：

| 序号 | 对话与创建方式 | 触发方式 | 界面权限档位 | `run_command` 的 `BypassSandbox` 参数 | `curl -sI https://example.com`（HEAD 响应头） | `curl -s https://example.com`（另一次 GET 的响应体） | 是否在沙箱内 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | `T1`（sidecar 创建，`staticConfig.commandExecutionPolicy: "eager"`） | sidecar `--as-user` | `Request Review` | `BypassSandbox="false"` | 代理握手 `HTTP/1.1 200 OK` 后返回 **`HTTP/2 403`**（退出码 `0`） | 未执行 GET | **是（被沙箱拦住）** |
| 2 | `T3`（界面新建，`staticConfig: null`） | 界面输入 | `Auto` | `BypassSandbox="false"` | 代理握手 `HTTP/1.1 200 OK` 后返回 **`HTTP/2 403`**（退出码 `0`） | `Request to GET / on example.com not allowed by policy`（退出码 `0`） | **是（被沙箱拦住）** |
| 3 | `T3`（界面新建） | 界面输入 | `Turbo` | **schema 已移除 `BypassSandbox` 字段**（首次传入 `false` 报 `additional properties 'BypassSandbox' not allowed`，去掉后执行） | **`HTTP/2 200`**（`server: cloudflare`） | 未执行 GET | **否（无沙箱）** |
| 4 | `T3`（界面新建） | sidecar `--as-user`（`105 ms`，退出码 `0`），正常 `Stop(NO_TOOL_CALL, fullyIdle: true)` | `Turbo` | 无 `BypassSandbox` 参数（同界面 `Turbo`） | **`HTTP/2 200`**（`server: cloudflare`） | 未执行 GET | **否（与界面 `Turbo` 一致）** |
| 5 | `T3`（界面新建） | sidecar `--as-user`（`72 ms`，退出码 `0`），约 14 秒后正常 `Stop(NO_TOOL_CALL, fullyIdle: true)` | `Request Review` | **schema 恢复 `BypassSandbox` 字段**（传入 `BypassSandbox="false"`） | 代理握手 `HTTP/1.1 200 OK` 后返回 **`HTTP/2 403`**（退出码 `0`） | `Request to GET / on example.com not allowed by policy`（退出码 `0`） | **是（与界面 `Request Review` 一致）** |

  - 补充：界面对照 2（`T3` 在 `Request Review` 下于界面要求 `BypassSandbox=true` 跑 `echo`）同样未弹窗直接返回退出码 `0`，印证无害 `echo` 不能用来区分 `Request Review` 是否生效；而未换过模型的 `T3` 在 sidecar 对照 1 和对照 2 中不带 `--model` 时均一直是 `"gemini-4-neon-xhigh"`（详见第 16 项）。
- **结论**：
  1. **本次测试中，sidecar `send-message --as-user` 跟随对话当前的界面权限档位。** `T3` 在 `Turbo` 下，界面和 sidecar 触发的 HEAD 都直接返回 `HTTP/2 200`（`server: cloudflare`），工具 schema 中没有 `BypassSandbox`。切回 `Request Review` 后，该字段恢复，sidecar 触发的 HEAD 在代理握手 `HTTP/1.1 200 OK` 后返回 `HTTP/2 403`，随后单独执行的 GET 返回策略拒绝文本，与界面 `Auto` 的两次请求结果一致。
  2. **`T1` 的创建快照仍显示 `staticConfig.commandExecutionPolicy: "eager"`。** 界面切到 `Request Review` 后，sidecar 触发的 `run_command` 传入了 `BypassSandbox=false`，HEAD 在代理握手后返回 `HTTP/2 403`，与 `T3` 同档位的沙箱拦截表现一致。`T1` 没有执行 GET，不能用它佐证响应体。
  3. **未实测边界**：本次 `T3` 在 `Request Review` 下的测试指令明确要求遇沙箱拦截不要绕过，且无害 `echo` 在界面下也不会触发审批弹窗，因此未直接测到 sidecar 触发「敏感操作等待人工点击批准」弹窗的挂起态。
- **重来一遍是不是一样**：`T1` 和 `T3` 在 `Request Review` 下的 HEAD 均返回 `HTTP/2 403`。`T3` 在 `Turbo` 下由界面和 sidecar 触发的 HEAD 均返回 `HTTP/2 200`。两次 GET 只在 `T3` 执行，`Auto` 和 `Request Review` 下返回的策略拒绝文本相同。
