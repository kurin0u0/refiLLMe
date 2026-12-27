# Antigravity 自动继续：独立方案（Neon）

- 状态：提案。[流程第 4 节](../../00-workflow/collaboration-process-opus.md#4-方案)的三份之一，和另外两份互不看，还没有合成。
- 作者：Antigravity 里的 Gemini Neon（Extra High），2026-12-24，看的是 `main` 的 `8dc10a8`。
- 正文是它在对话里的回答，由 Claude 逐字抄进来，没有改动，也没有改正。它只读不写，所以由 Claude 代为提交。「条款」二字原文带链接，抄的时候看不到地址。

## 一、一句话的做法

- 结论：用「Antigravity 官方全局插件（薄事件上报 hook + 无状态常驻 sidecar）+ 主 App 新增独立 `AntigravityAgent` 模块」对接，计时、去重、落盘与状态机全留在主 App 的 `RefillCore`/`RefillRuntime`。
- 理由：官方文档（<https://antigravity.google/docs/plugins> 与 <https://antigravity.google/docs/sidecars>）写明 sidecar 与 `agentapi` 只在桌面版全局插件生效；插件只做薄桥接能与 `CodexAgent` 完全隔离，且不碰登录凭证。
- 现有代码改动：`Model.swift` 的 `QuotaStop` 增可选 `pool`（默认 `nil` 兼容旧数据），`AgentConnector.swift` 让 `quota` 按组查询并支持无队列直发；`RefillRuntime` 复用不拆；`refiLLMe` 补插件开关引导与撞车检测。

## 二、怎么发现中断、算出几点重置、分清是哪一组额度和是不是周额度

- 结论：由 `Stop` hook 实时上报中断，优先调 `agy usage --json` 拿到精确的模型组、5 小时/周窗口与重置时间，hook 报错文字仅作辅助和降级；子任务按 `rootConversationId` 归并到主对话。
- 理由：官方文档（<https://antigravity.google/docs/hooks>）载明 `Stop` 的 `stdin` JSON 带 `conversationId`、`rootConversationId`、`modelName`、`terminationReason`（区分 `ERROR` 与 `USER_CANCELED`/`NO_TOOL_CALL`）及可选 `error`，可排除正常结束与用户停止。
- 官方 CLI 文档（<https://antigravity.google/docs/cli/commands/usage>）提供 `agy usage --json`，直接返回 `Gemini Models` 与 `Claude and GPT models` 两组及 `gemini-5h`/`gemini-weekly`/`3p-5h`/`3p-weekly` 的 `remaining_fraction` 和 ISO8601 `reset_time`，可准确区分两组和周额度。
- 不同意 `prd-opus.md` 靠「发消息看报不报错」来确认额度恢复：若 5 小时已恢复但周额度已满、或用户开了 AI Credit overages，盲发试探会违反 AC 5.2 并可能误扣付费 Credits（AC 8.5），必须先用 `agy usage --json` 预检。
- 降级与没查到：按 `modelName` 映射到 `gemini`/`3p`（未知型号只提醒）；无 `agy` 时退回解析 `error` 中的 `Resets in ...`（超过 5 小时按周额度，解析不到按 5 小时标「估计」）并提示无法保证不扣 Credits。桌面版真实用完额度时 `Stop` hook 是否必触发及 `error` 精确原文、以及 `Antigravity.app` 是否内置 `agy` 路径均**没查到**（只查到独立 CLI 路径 `~/.local/bin/agy`），不触发时改听 `transcript.jsonl`。

## 三、怎么在原来的对话里发消息、怎么确认它真的开工了

- 结论：App 通过本机 Unix socket 给插件 sidecar 发一次性指令，由 sidecar 调用 `agentapi send-message --as-user <conversationId> <prompt>` 在原对话续跑；用 `PreInvocation` hook 报告同对话新回合来确认开工。
- 理由：官方文档（<https://antigravity.google/docs/sidecars>）提供了 sidecar 调 `agentapi send-message <id> <prompt>` 的能力，`prd-opus.md` 实测 `--as-user` 可按用户消息进入原对话且不弹窗（但官网**没查到** `--as-user` 正式文档，须纳入更新后自检）。
- 确认开工：`PreInvocation`（<https://antigravity.google/docs/hooks>）在每次调模型前上报 `conversationId`、`invocationNum` 与 `lastUserInput`；hook 仅校验 `lastUserInput` 是否带 `[refiLLMe]` 前缀并上报布尔值，App 见新 `invocationNum` 才记为 `.continued`。
- 没查到与对 PRD 的修正：官网**没查到** `agentapi` 查队列/撤回子命令、禁扣 AI Credits 参数，也**没查到**按对话 ID 跳转的 `antigravity://conversation/<id>` 链接（仅查到 `antigravity://open?prompt=...`）；因此对 Antigravity 不做假撤回，点对话名先仅激活 App（修正 AC 6.5）。

## 四、怎么保证不重复发、不该发的时候不发（包括 App、插件或 Antigravity 中途退出，Mac 睡着又醒来）

- 结论：坚持「App 先写 `state.json` 为 `.sending` 并生成唯一 `dispatchId` → sidecar 按 `dispatchId` 幂等发一次 → 不明结果绝不重试」；权限读不到或含高危放行规则一律只提醒。
- 理由：Antigravity 无可撤回队列，发送中途崩溃、超时或断连一律进 `Engine` 的 `.unclear`，只等 `PreInvocation` 确认或通知用户；sidecar 内存记录已受理 `dispatchId`，重启后不重放未完成指令。
- 发前四道闸：（1）非暂停/未退出，且 `OtherTools.swift` 扩展检出 `Antigravity_Auto-Resume`、`unsnooze`、`agent-auto-resume` 无撞车；（2）`PreInvocation` 与 `transcript.jsonl` 无更新回合；（3）`agy usage --json` 该组 `5h` 与 `weekly` 均有余量；（4）权限非 `Turbo`（<https://antigravity.google/docs/permissions> 写明 `Turbo` 关闭沙箱免确认）且无 `command(*)`/`write_file(*)` 等通配 `Allow`。
- 退出与睡眠：App 退出即断 socket，sidecar 无定时逻辑不自作主张；sidecar 崩溃靠 `sidecar.json` 的 `restart_policy: "on-failure"` 拉起并重连；Mac 睡眠沿用 `SleepWatch`/`MacSensors` 停发，醒来联网后补发。
- 不同意 PRD 两处：（1）AC 4.6 后台拉起 Antigravity 应设单次握手超时（如 20 秒），超时转 `.attention` 而非死循环拉起；（2）AC 8.5 不能只靠读 `permission_preset`（其对话级落盘 schema 官网**没查到**），自定义 `Allow` 通配规则也算完全访问，解析失败一律 `.unreadable`。

## 五、数据怎么存，哪些不能落盘

- 结论：复用 `~/Library/Application Support/refiLLMe/` 下的 `Store.swift`（`state.json`/`settings.json`/`refillme.log`、`0600` 权限、原子写与 `flock` 锁），不另建 SQLite 或插件持久化库；App 与插件经 `0600` 本机 Unix socket 加每次启动随机 token 通信。
- 理由：记录量级小且状态机已通过数万次随机测试，单真源可杜绝 App 与插件双写分叉；`QuotaStop` 仅增可选 `pool` 字段，`version` 保持 `1` 不破坏既有升级降级。
- 严禁落盘与外传：对话正文、工具输出、`lastUserInput` 原文（hook 侧就地判定 `[refiLLMe]` 标记后丢弃原文）、任何登录凭证/OAuth token/API key，以及未脱敏的报错路径或完整对话 UUID（日志统一走 `LogText.clean`，只留 ID 后 6 位）。

## 六、插件怎么安装、更新、卸载、打包（数据库和运维以后归你）

- 结论：插件随 `refiLLMe.app/Contents/Resources/AntigravityPlugin/` 一并打包签名，包含 `plugin.json`、`hooks.json`、`sidecars/refillme/sidecar.json` 与单个 Swift 编译的无依赖桥接二进制（零 Python/Node 依赖）。
- 理由：官方文档（<https://antigravity.google/docs/plugins>）写明全局插件目录为 `~/.gemini/config/plugins/<name>/`，且提供 `agy plugin install/uninstall/validate`；用户点「开启」后 App 优先走 `agy plugin install`，无 `agy` 时经用户同意复制到该目录，并引导完成 Antigravity 的 sidecar 权限确认弹窗。
- 更新与卸载：App 启动检查已装 `plugin.json` 版本号，落后时原子替换并提示重确认；卸载（US-12）时调 `agy plugin uninstall` 或仅删除 `refillme/` 插件目录与 socket 文件，绝不动 `~/.gemini` 里用户其他配置或对话。
- 打包与 CI 运维：`package.sh` 增加通用架构（arm64+x86_64）桥接二进制构建并随插件清单打进 `.app` 统一 `codesign --verify --strict`；CI 增加 `plugin.json`/`hooks.json`/`sidecar.json` 结构校验（可用 `agy plugin validate --strict`）与包体检查。

## 七、怎么测，还有哪些事没有把握

- 结论：分三层验证——Linux 单元测试（`Engine` 双 `pool` 隔离、`Stop`/`PreInvocation` 与 `agy usage --json` 契约样本、权限 fail-closed）、本机假 sidecar 集成测试（覆盖发后断连、重启、睡眠、去重）、macOS 实机端到端与真实耗尽额度验收。
- 理由：沿用现有随机世界与脱敏样本测法，可把核心并发与状态迁移在 CI 测透；真实环境只用来验证 Antigravity 外部契约。
- 尚未把握的 5 件事（开工前先逐条实测）：（1）桌面版真实耗尽 5h/周额度时 `Stop` hook 是否必触发及报错格式；（2）`--as-user` 稳定性与后续版本兼容性；（3）仅装桌面版未装 `agy` 时能否调用 `usage` 查询；（4）对话级 `permission_preset` 与自定义 `Allow` 规则的真实磁盘位置及格式（官网**没查到**）；（5）对话正忙或刚被用户打断时 `agentapi send-message` 的返回码与实际行为。

## 八、没选的做法和风险

- 结论：放弃了四条路线——在 `Stop` hook 里 `sleep` 等重置再返回 `continue`、直连未公开内部 RPC/直写库、模拟键鼠输入、把计时和状态机放进插件。
- 理由：长睡 `Stop` hook 会撞 `timeout`、阻塞会话收尾且跨睡眠/崩溃不可恢复（**明确反对** PRD 把它当作备选）；未公开内部 RPC 和直写库有违条款风险且极易随版本静默失效；模拟输入要辅助功能权限且锁屏不可用；状态机放插件会与 Codex 逻辑分裂，且关掉 Antigravity 后菜单栏失明。
- 剩余风险与对策：Antigravity 仍在快速迭代，`hooks.json`、`agentapi --as-user`、`agy usage --json` 或权限文件格式都可能变动；对策是复用 `SelfCheck` 思路，检测到 Antigravity 更新即先跑无额度契约自检（插件清单、桥接握手、`agentapi --help`、`agy usage --json` 样本解析），任何一项不符就切 `.incompatible` 停发并通知用户。
