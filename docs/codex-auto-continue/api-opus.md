# Codex 自动继续：接口说明（Opus）

App 没有对外的接口，`docs/03-specs/api/` 这次不建。这里写三样：两层之间的接口、用到的 Codex 接口、本机文件。

## 1. `AgentConnector`

上层只认这个协议。Codex 和以后的 Antigravity 各写一份。协议不抛错误，出了问题也用下面的回答说清楚。

| 方法 | 给什么 | 得到什么 |
| --- | --- | --- |
| `events` | | 一串事件：对话停在额度上；对话有了新回合；一个回合结束了；打开 App 以前发生的都报完了（`caughtUp`） |
| `quota` | | 可以用了；还没有，哪个窗口、几点重置；查不到和原因 |
| `movedOn` | 对话、停下的回合和时间 | 没有新回合；有，是哪个；查不到。最后一个回合还是原来那个，但是正在跑或者被用户停下了，也算有 |
| `send` | 对话、消息、启动命令前最后问一次的 `ifWanted` | 已排队和排队编号；没能启动，包括不要发了；报错；分不清 |
| `findQueued` | 对话 | 队列里有我们的消息和编号；没有；查不到。靠开头的 `[refiLLMe]` 认 |
| `withdraw` | 对话、排队编号（可以没有） | 撤回了；已经不在队列里；撤不了。没有编号就把队列里我们的消息都撤掉 |
| `wake` | 对话、后台还是普通 | 没有回答，看有没有新回合 |
| `idleConversations` | | 空闲的对话和名字，最近用过的在前。给测试按钮用 |
| `lastTurn` | 对话 | 最后一个回合和它的状态：在跑、做完了、出错了、被用户停下；一个都没有；读不了。给测试按钮用 |

## 2. 用到的 Codex 接口

命令路径从已安装的桌面版里找，版本要 0.149 以上。

| 接口 | 只读这些字段 |
| --- | --- |
| `codex --version`、`codex queue --help` | 版本号；有没有 `--thread` 和 `--message` |
| `codex queue --thread <ID> --message <文字>` | 退出码；成功时输出里的排队编号 `Queued message <编号> for thread <ID>.` |
| `account/rateLimits/read` | `ordinaryUsageAllowed`；`rateLimitsByLimitId.codex` 或 `rateLimits` 里每个窗口的 `usedPercent`、`windowDurationMins`、`resetsAt` |
| `thread/turns/list`，`itemsView: notLoaded`，倒序 | 每个回合的 `id`、`status`、`startedAt`、`error.codexErrorInfo` |
| `thread/queue/list`、`thread/queue/delete`（实验性） | 每条的 `id` 和文字；`deleted` |
| `codex://threads/wake/<ID>`、`codex://threads/<ID>` | |

`account/` 和 `thread/` 开头的都走 `codex app-server` 的标准输入输出，每次问完就关掉。`ordinaryUsageAllowed` 是空的时候，才看各窗口有没有用满、过没过重置时间。

`thread/turns/list` 里 `status` 是 `interrupted` 或 `inProgress` 的，不需要我们继续。

问法不对时，Codex 答 `-32600` 和 `Invalid request: …`，以后也可能是 `-32601`、`-32602`。自检靠这些看出接口变了。没登录、没有这个对话也是 `-32600` 或 `-32603`，但不是这个开头。

日志里用到的字段：`session_meta` 的 `id`、`session_id`、`parent_thread_id`、`timestamp`、`cwd`、`cli_version`、`originator`、`source`、`thread_source`；`task_started`、`task_complete`、`turn_aborted` 的 `turn_id`、`root_turn_id`、`started_at`、`completed_at`、`error.codex_error_info`、`turn_attribution.turn_trigger`；`token_count` 的 `rate_limits`；`turn_context` 的 `sandbox_policy`、`approval_policy`、`permission_profile`（`type` 和 `file_system.type`，0.170 起只有它，没有 `sandbox_policy`）。

## 3. 本机文件

前两个是 JSON，写临时文件再替换，开头有 `version`。版本比 App 新时不动它，提示用户更新 App。后来加的字段，旧文件里没有就用默认值。

| 文件 | 内容 |
| --- | --- |
| `state.json` | `paused`；`records`：对话 ID、对话名、回合编号、停下时间、哪种额度、重置时间、权限、阶段、排队编号、试过几次、结果；`chains`：每个对话连续自动继续的次数，续上的那个回合还在不在跑；`tests`：测试消息可能还在哪个对话的队列里，发给谁的，什么时候发的 |
| `settings.json` | 完全访问怎么处理、周额度要不要续、连续上限、多久算太晚、三种通知的开关、交给别的工具管的那一家、用户说已经关掉自动继续的工具、做完首次设置的时间 |
| `refillme.log`、`refillme.old.log` | 时间、对话编号的最后 6 位、发生了什么。没有对话名，没有内容。满 1 MB 换一份，留两份 |

## 4. `refillctl`

开发用，不放进 App。

| 命令 | 做什么 |
| --- | --- |
| `refillctl scan` | 只读：列出现在停在额度上的对话，只有编号、时间、窗口和权限 |
| `refillctl scan --all <天数>` | 只读：日志里这些天的每一次额度中断，用来和别的记录对数 |
| `refillctl quota` | 只读：现在的额度 |
| `refillctl check [<App 的路径>]` | 只读：Codex 能不能用，自检的结果 |
| `refillctl test --state <文件夹> --codex <路径> --conversation <ID>` | 和测试按钮一样，往这个对话发一条，会用掉一点额度。也先记在等待列表旁边，App 开着时不发。`--limit` 改最多等几秒 |
| `refillctl run --state <文件夹> --codex <路径>` | 不带界面跑整条链路，端到端测试用。`--speed` 把等待时间缩短，`--open` 指定用什么代替打开链接 |
