# Antigravity 自动继续摸底报告（Gemini / -neon）

## 三句话总结

1. **加粗的几条对不对得上**：第 2 项（`lastUserInput` 标记）完全对得上，前提是必须带 `--as-user`；第 1 项（忙时 `send-message`）基本安全但有关键差异——不会打断正在运行的命令或流式输出、退出码为 `0`，但消息会排在当前步骤后并**在同回合内注入下一拍**（`invocationNum` 不归零，且紧接着的 `PreInvocation` 仍残留旧 `lastUserInput`，直到 `PostInvocation`/`Stop` 才更新）；第 3 项（刚点停止）按补充要求跳过留给 Claude；第 12 项（锁屏冷启动）脚本已写好并校验，按指令暂未启动运行。
2. **方案里哪几句要改**：（a）第 3 节「认出是哪一次」需补两处边界：`Stop` hook 续跑及忙时排队注入都会让 `invocationNum` 续增不归零，且排队注入时 `PreInvocation` 里的 `lastUserInput` 滞后一拍；（b）第 3/4 节依赖 `--as-user` 与带时间戳标记非常关键，因为无 `--as-user` 的消息不会更新 `lastUserInput`（会残留旧标记）；（c）第 8 节「更新插件」不能只覆盖程序文件——单改 `sidecar.py` 不会热重启，必须同时更新 `plugin.json`（实测 138 ms 触发 `SIGINT` 重启）或让 sidecar 自退（约 1.1 s 重拉），且删插件文件夹不会自动清理 `sidecar_data/`；（d）第 9 节「空闲对话与标题」确认走后备方案（`get-conversation-metadata` 无标题也无运行状态，`agentapi` 无列出对话子命令）。
3. **用掉了多少额度**：本次摸底在新建测试对话 `T1`、`T2` 及其 2 个子代理上共消耗 **52 次** `gemini-3.5-flash-lite` 模型调用（此外包含本负责人主会话本身的 Gemini Neon 对话消耗）。

---

## 摸底元数据与脱敏说明

- **对应单号**：Issue #17（来源：#15 合成方案 `docs/02-design/backend/antigravity-auto-continue-final-opus.md` 第 3、4、9 节；因本机无 `~/refillme-test/bridge/review-2`，直接从 GitHub 分支 `docs/antigravity-auto-continue-final-opus` 读取）
- **本机桌面版版本**：Antigravity `2.43.1`（`CFBundleShortVersionString` / `CFBundleVersion`）
- **测试插件与数据目录**：`~/.gemini/config/plugins/refillme-probe/`、`~/refillme-test/bridge/probe/`
- **实测 `modelName` 原样抄录**：
  - 使用 `--model=flash_lite` 创建的测试对话及子代理，在所有 hook（`SessionStart`、`PreInvocation`、`PostInvocation`、`Stop`）中 `modelName` 均为：`"gemini-3.5-flash-lite"`。
  - 同一对话在 `agentapi get-conversation-metadata` 中 `staticConfig.cascadeConfig.plannerConfig.planModel` 为 `"MODEL_PLACEHOLDER_M198"`，而 `modelName` 字段为空字符串 `""`。
- **脱敏约定**：本文不含任何对话原文、真实对话 ID（统一以 `T1` / `T2` / `00000000-0000-0000-0000-000000000001` 等虚构编号指代）、本机绝对用户路径（统一写作 `~/`）或邮箱。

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

- **试了什么**：按 `kurin0u0` 补充评论第 6 条跳过，留给 Claude 在桌面界面点击停止后测试。
- **看到什么**：未执行（测试对话 `T1` 已就绪可供后续复用）。
- **重来一遍是不是一样**：不适用。

---

### 4. 用什么认出一个新回合

- **试了什么**：
  1. 在 `T1` 发第 1 个多步回合（分 3 次依次调用 `date`，共 5 次模型调用）。
  2. 发第 2 个多步回合（分 2 次依次调用 `date`，共 4 次模型调用），并在首次 `Stop` 时由 `hook.py` 一次性返回 `{"decision": "continue", "reason": "..."}`，观察 `Stop` 续跑时的全部字段变化。
- **看到什么**：
  - **新回合首次调用的 `invocationNum`**：正常新回合均从 `0` 开始（第 1 回合 `0 -> 1 -> 2 -> 3 -> 4`，第 2 回合重新归零 `0 -> 1 -> 2 -> 3`；所有空闲态新回合均从 `0` 起算）。
  - **`initialNumSteps` 单调性**：在整个对话生命周期内严格递增（`3 -> 5 -> 7 -> 8 -> 11 -> 12 -> 15 -> 18 -> 21 -> 24 -> 26 -> 28 -> 31 -> 34 -> 36 -> 38`）；同一次模型调用的 `PreInvocation` 与 `PostInvocation` 的 `(invocationNum, initialNumSteps)` 相同。
  - **`executionNum` 变化**：仅出现在 `Stop` 载荷中（`PreInvocation`/`PostInvocation` 无该字段）；正常首次 `Stop` 为 `executionNum: 0, continuationActive: false`。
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
  - **已归档对话**：**未试**。原因：`agentapi` 无归档子命令，本单约束「不调内部接口」且无人手动在桌面界面归档测试对话。
- **重来一遍是不是一样**：编造 UUID 连续 2 次退出码和 JSON 错误格式完全一致；空字符串 `""` 会真实消耗模型调用故只测了 1 次以省额度。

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
  - **磁盘上确认存在的分层位置**：
    - **全局层**：`~/.gemini/config/config.json`（权限 `0600`；内置 `plugin/SKILL.md` 说明其包含 `userSettings`、permission grants、插件开关与 MCP 配置，且禁止 agent 直接读写）。
    - **项目层**：`~/.gemini/config/projects/`（按项目存放配置文件；项目内另支持 `.agents/`）。
    - **对话层**：`~/.gemini/antigravity/conversations/` 与 `~/.gemini/antigravity/annotations/`；此外 `get-conversation-metadata` 的 `staticConfig` 包含 `commandExecutionPolicy`（实测值 `"eager"`）、`enforcedWorkspaceValidation`、`projectId`、`sourceMetadata.sidecar.config.agentPermissions`。
    - （CLI 版配置独立在 `~/.gemini/antigravity-cli/settings.json`。）
  - **未能从本机文件正文实测确认的部分（如实说明，不猜）**：
    - 因 `~/.gemini/config/config.json`、`~/.gemini/config/projects/`、`~/.gemini/antigravity/antigravity_state.pbtxt`、`annotations/` 与 `conversations/` 均处于 Antigravity 的 agent 读取保护边界内，未从 Antigravity 内部读取其正文。
    - 以下具体字段格式留待 Claude 从宿主机侧只读键名核对（不读值与 key）：
      1. 桌面版全局/项目/对话三层中权限预设（如 `TURBO`）和未设置层（缺字段、`null` 或无文件）的确切字段名与结构；
      2. 「总是允许」规则（如 `command(*)`、`write_file(*)`）在桌面版 `config.json` 与 `projects/*.json` 中的确切嵌套路径；
      3. 「用完额度就扣 AI Credits」开关、套餐类型以及是否启用个人 BYOK API key 是否持久化在本地非凭证配置文件中。
- **重来一遍是不是一样**：`T1` 连续 2 次 `get-conversation-metadata` 返回的 `staticConfig` 结构一致。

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
  3. **`/goal`**：新建 `flash_lite` 测试对话 `T2` 并加入白名单，通过 `agentapi send-message --as-user` 发送以 `/goal ` 开头的短任务指令，核对 `hooks.jsonl` 与 `T2` 自身的 `transcript.jsonl`。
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
    - 通过 `agentapi send-message --as-user` 发送 `/goal ...` **不会**激活桌面版的 `/goal` 斜杠命令模式，`T2` 的 `transcript.jsonl` 显示其被当作普通文本 `<USER_REQUEST>` 执行，仅触发一次 `Stop(executionNum: 0, continuationActive: false, fullyIdle: true)`。
    - 因斜杠命令在 Antigravity 中仅限用户在 UI 输入框手动触发，未能在无界面操作下触发真实 UI `/goal` 的中间 `Stop`（同类 `Stop` 续跑循环的字段变化已在第 4 项用 `Stop` hook `decision: "continue"` 实测）。
- **重来一遍是不是一样**：子任务实测 2 次（快/慢各 1 次），`rootConversationId` 规则与 `fullyIdle` 时机完全一致。

---

### 12. **（加粗项）没开着的时候能不能在后台打开它**

- **试了什么**：
  1. 在 `~/refillme-test/bridge/probe/cold-start.sh` 编写了不依赖 Antigravity 即可独立运行的冷启动测试脚本，支持 `--when-locked`、`--dry-check`、`--help`：
     - 启动 `caffeinate -i -w $$` 防休眠；
     - 等待满足门禁：`probe/running/` 为空、`probe/last-activity` 距今 ≥ 10 分钟，若带 `--when-locked` 则额外通过 macOS CoreGraphics（`CGSessionCopyCurrentDictionary` 的 `CGSSessionScreenIsLocked`）与 `ioreg` 双重检测等待锁屏（最长 10 小时）；
     - 正常退出 Antigravity（`osascript -e 'tell application "Antigravity" to quit'`），最长等 60 秒，退不掉则记录 `quit_timeout` 作罢，**绝不强制结束**；
     - 等 10 秒后执行 `open -g -a Antigravity` 后台打开；
     - 最长等 120 秒直到 `probe/sidecar.pid` 出现 `startMs >= launchMs` 且存活的新进程；
     - 再等 10 秒向 `allowed.txt` 中的测试对话发一条 `[refiLLMe HH:MM]` 消息，等待返回、`PreInvocation` 与 `Stop`（任一步超时 120 秒即记录卡住步骤并停止）；
     - 间隔 10 分钟后重复第二遍（共两遍），每一步时间戳与 Antigravity 版本号（`Info.plist`）全部写入 `~/refillme-test/bridge/probe/cold-start.jsonl`。
  2. 执行 `bash -n` 语法检查、`chmod +x` 以及 `--help` / `--dry-check` 静态校验（实测识别 `appVersion: 2.43.1`、`screen: unlocked`、`sidecarPid` 与 `runningCount` 正常）。
- **看到什么**：脚本已准备就绪并通过语法与 `--dry-check` 校验；**按补充指令①暂未启动实际冷启动退出/重启流程**，待 Owner 确认时机后再由 `nohup ~/refillme-test/bridge/probe/cold-start.sh --when-locked` 启动。
- **补充提醒**：`--dry-check` 发现 `probe/running/` 在经历过一次异常重启后可能残留旧会话的 SHA-256 空文件（因非正常退出未触发 `Stop`）；启动冷启动脚本前若确认无对话运行但 `running/` 仍有过期残留，需先检查清理，否则门禁会一直等待。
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
