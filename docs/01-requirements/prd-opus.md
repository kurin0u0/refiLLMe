# refiLLMe：PRD、User Story 和 AC

2026-12-23 · 初稿，还没开始写代码 · [返回 README](../../README.zh-CN.md)

refiLLMe 是一个免费开源的 Mac 菜单栏 App，给所有用 Codex 或 Antigravity 的人用。对话因为 5 小时额度用完而中断时，它等到额度重置，再在**原来的对话**里发一句「接着做」，让任务自己跑下去。

Codex 部分沿用早先一个脚本的做法，Antigravity 部分走官方的插件机制。第一版支持两家的桌面版，有 10 个 User Story，另外 2 个放到正式发布前。

12 月 23 日在 Mac 上实测，两家的桌面版都能在原来的对话里自动继续，窗口也不会弹出来。还有一个不确定点：真的用完额度时，Antigravity 会不会把中断告诉插件。这要等下一次自然用完才知道。

## 背景与问题

Codex 和 Antigravity 用完 5 小时额度后，正在跑的任务会停在半路。额度重置后，两家都不会自动接着做，得有人回来点一下「继续」。睡觉或出门时碰上，几个小时就白白空着。

- **Claude Code：** 桌面版从 8 月起，额度用完时[勾一下就行](https://code.claude.com/docs/en/whats-new/2026-w33)，重置后它会自己接着做。另外两家没有。
- **Codex：** 用户多次向 OpenAI 提过这个功能，[11 月 22 日的帖子](https://community.openai.com/t/feature-request-automatically-resume-codex-tasks-after-usage-limits-reset/1419383)到 12 月 22 日还有人跟帖，没有官方答复。
- **Antigravity：** [官方更新记录](https://antigravity.google/docs/changelog/?tab=ide)里 10 到 12 月没有这个功能。有人向官方 CLI 仓库[提交了一个示例](https://github.com/google-antigravity/antigravity-cli/pull/1985)，到 12 月初还没有合并。

这个项目最早是一个只管 Codex 的 Python 脚本。它认得出额度中断，用模拟额度也跑通过，但**真实额度下还没有续过一次**。它要用终端命令操作，看不到正在等什么，也管不了 Antigravity，所以改成 App。

## 目标和不做的事

目标是让额度中断不再需要人守着，同时不多发一条消息。下面的数字是建议值，前提是电脑开着并且联网。

| 目标 | 第一版要达到 |
| --- | --- |
| 该续的都续上 | 因 5 小时额度中断、允许自动继续的对话，95% 以上在重置后 5 分钟内接着做 |
| 不重复发 | 同一次中断发出两条消息的情况为 0 |
| 不用终端 | 从首次打开到两家都显示「可用」，5 分钟内完成 |
| 不拖慢电脑 | 平时 CPU 占用低于 1%，内存低于 100 MB |

第一版不做这些：

- 绕过或延长额度，自动购买额度
- Claude Code 的自动继续，它自带这个功能
- Codex 和 Antigravity 的命令行版和编辑器版，等桌面版稳定后再加
- Windows 和 Linux
- 用量统计图表，[cc-bar](https://github.com/nanvon/cc-bar) 等现成工具已经在做。每周额度只显示这一周的数字（US-13）
- 多账号切换

## 怎么接上两家

发消息只走官方提供的命令和插件机制，不读登录凭证，也不模拟键盘鼠标。按这个设计，锁屏时也能继续。

| 步骤 | Codex 桌面版 | Antigravity 桌面版 |
| --- | --- | --- |
| 发现中断 | 读本机会话日志，最后一个回合的错误是 `usage_limit_exceeded` | [`Stop` hook](https://antigravity.google/docs/hooks) 在对话停下时报告 `terminationReason: ERROR` 和报错文字 |
| 知道几点重置 | 日志里的 `resets_at` | 报错文字里的「Resets in 2h11m50s」 |
| 确认额度回来 | `codex app-server` 的 `account/rateLimits/read` | 发送后看会不会再报额度不足 |
| 在原对话继续 | [`codex queue --thread`](https://learn.chatgpt.com/docs/developer-commands?surface=cli)，对话没加载时用 `codex://threads/wake/` 链接在后台唤起 | [sidecar](https://antigravity.google/docs/sidecars/) 调用 `agentapi send-message`，加 `--as-user` |
| 确认开工 | 日志里出现新回合 | `PreInvocation` hook 报告同一个对话有新回合 |
| 实测情况 | 12 月 23 日通过：约 3 秒开工，不弹窗。早先的脚本还认得出真实日志里的 20 次中断。真的用完额度后还没续过 | 12 月 23 日通过：不到 1 秒接上，不弹窗。真的用完额度后还没续过，命令行版有人[跑通过](https://github.com/google-antigravity/antigravity-cli/pull/1985) |

hook 是 Antigravity 在特定时刻调用的小程序，sidecar 是随 Antigravity 启动的后台小程序。App 把两者打包成一个插件装进 Antigravity。插件只上报中断和发送消息，计时和去重都放在 App 里，只有一份。

Antigravity [条款第 6 节](https://antigravity.google/terms)和[官方 FAQ](https://antigravity.google/docs/faq)都允许用 hook 和插件扩展，禁止在官方程序之外使用它的登录凭证。这个方案按允许的方式设计，但没有查到 Google 专门针对「自动继续」的说明。

## 第一版长什么样

第一版没有主窗口，只有一个菜单栏图标、点开后的面板，加上设置页和首次设置向导。图标是一只杯子：满杯表示没有对话在等，空杯表示在等额度重置，带感叹号表示需要处理。

![菜单栏面板示意图，右侧标出每一部分对应的 User Story](images/panel-annotated.webp)

图里的对话名和时间都是示例。

## User Story 和 AC

US-1 到 US-10 是第一版必须做的，US-11 和 US-12 在正式发布前补上。US-13 起是之后加的需求，写在[每周额度和邮件提醒](weekly-quota-alerts-prd-opus.md)里。每条 AC 都能单独测，测过就打勾。

### US-1 首次设置

作为同时用 Codex 和 Antigravity 的人，我想打开 App 点几下就设好，这样不用碰终端。

- [ ] 1.1 首次打开时，App 自动检查两家，各显示一种状态：可用、未安装、版本太旧或需要开启。
- [ ] 1.2 只装了其中一家时，另一家显示「未安装」，不影响已装的那家。
- [ ] 1.3 开启 Antigravity 前，App 说明会装一个插件、装在哪里，用户点「开启」后才安装。Antigravity 要求确认权限时，App 引导用户完成。
- [ ] 1.4 App 询问「完全访问、不询问」的对话要不要自动继续。没回答之前，这类对话只提醒，不自动继续。
- [ ] 1.5 全程不要求输入密码或 API key，也不要求「辅助功能」权限。
- [ ] 1.6 登录电脑后 App 自动在后台运行，可以在设置里关掉。

### US-2 不和别的工具撞车

作为已经在用别的自动继续工具或脚本的人，我想让 App 先发现它，这样同一个对话不会收到两条消息。

- [ ] 2.1 首次设置和每次启动时，App 检查有没有别的自动继续工具在运行，包括文末列出的同类工具和早先的脚本。
- [ ] 2.2 发现后，App 说明是哪个工具、管哪一家，让用户二选一：停掉那个工具，或者这一家不由 App 管。
- [ ] 2.3 用户选好之前，App 不给这一家的任何对话发消息。
- [ ] 2.4 App 只告诉用户怎么停掉别的工具，不替用户停，也不动它的文件。

### US-3 Codex 对话自动继续

作为把长任务交给 Codex 的人，我想在额度重置后让原来的对话自己接着做，这样不用守着时间。

- [ ] 3.1 对话因 5 小时额度用完而中断后，1 分钟内出现在等待列表，显示对话名、重置时间和倒计时。
- [ ] 3.2 到点后先向 Codex 确认额度已经恢复，再发送；没恢复就按新的重置时间接着等。
- [ ] 3.3 消息出现在原来的对话里，不新建对话；模型、文件夹和权限都和中断前一样。
- [ ] 3.4 电脑开着并联网时，重置后 5 分钟内原对话开始新的回合，锁屏时也一样。
- [ ] 3.5 Codex 没打开时，App 在后台打开它再继续。
- [ ] 3.6 看到新回合开始，才显示「已自动继续」。消息发出但没开工时，显示「已排队，等你打开对话」，并通知用户。
- [ ] 3.7 用户自己点停止、网络出错或任务正常做完，都不会被当成额度中断。
- [ ] 3.8 继续时 Codex 不会弹到最前面。后台唤起失败、只能用普通链接时除外。

### US-4 Antigravity 对话自动继续

作为把长任务交给 Antigravity 的人，我想要和 Codex 一样的自动继续，这样两边不用分开操心。

- [ ] 4.1 桌面版的对话因 5 小时额度用完而中断后，1 分钟内出现在等待列表，显示对话名、重置时间和倒计时。读不到对话名时显示文件夹名。
- [ ] 4.2 重置时间取自 Antigravity 的报错。读不到时按中断后 5 小时算，并标明「估计」。
- [ ] 4.3 消息出现在原来的对话里，不新建对话，也不生成副本；模型和权限都和中断前一样。
- [ ] 4.4 发送后 5 分钟内又报额度不足时，算一次新的中断，按新的重置时间重新等。连续 3 次都这样，就停下并通知用户。
- [ ] 4.5 Gemini 一组，Claude 和 GPT 一组，[两组额度分开算](https://antigravity.google/docs/cli/commands/usage/)。一组用完时，只有用这组模型的对话进入等待。
- [ ] 4.6 Antigravity 没打开时，App 在后台打开它再继续。
- [ ] 4.7 US-3 里的 3.4、3.6、3.7 和 3.8 同样适用于 Antigravity。

### US-5 周额度用完时只提醒

作为额度有限的人，我想分清用完的是 5 小时额度还是周额度，这样知道要等几小时还是几天。

- [ ] 5.1 周额度用完时，列表标明「周额度」和重置日期，通知用户一次，默认不自动继续。
- [ ] 5.2 即使 5 小时额度已经恢复，只要周额度也用完了，就不发送，按 5.1 处理。
- [ ] 5.3 在设置里打开「周额度重置后也自动继续」后，到周重置时间再自动继续。
- [ ] 5.4 只有周额度的套餐按同一条规则处理，例如 [ChatGPT Pro](https://help.openai.com/en/articles/20001625-understanding-chatgpt-and-codex-shared-usage-limits) 和 [Antigravity 免费版](https://antigravity.google/docs/plans/)。
- [ ] 5.5 报错里分不清是哪种额度时，离重置超过 5 小时的按周额度处理。

### US-6 看状态、收提醒

作为同时开着好几个对话的人，我想一眼看到谁在等、几点继续，这样不用挨个点开检查。

- [ ] 6.1 菜单栏图标能区分三种情况：没有对话在等、有对话在等、需要处理。
- [ ] 6.2 面板里每个对话显示来源、名称、状态和重置时间。
- [ ] 6.3 面板保留最近 20 条记录，写明结果：已自动继续、用户自己继续了、已跳过或失败原因。
- [ ] 6.4 开始等待、已自动继续、需要处理时各发一条系统通知，每种都能单独关掉。通知只写对话名，不写对话内容。
- [ ] 6.5 点对话名打开对应的 App，Codex 直接跳到那个对话。

### US-7 跳过、暂停、马上继续

作为中途会改主意的人，我想随时叫停或提前继续，这样 App 不会替我做不想做的事。

- [ ] 7.1 对等待中的对话点「这次不续」，这次就不再发送，下次中断照常处理。
- [ ] 7.2 点「全部暂停」后不发任何消息。恢复后，已经到点的对话先确认额度再继续。
- [ ] 7.3 发送前再检查一次，用户已经自己继续的对话不再发送，记为「你自己继续了」。
- [ ] 7.4 点「马上继续」会立刻试一次；额度还没恢复时，告诉用户还要等多久。
- [ ] 7.5 退出 App 后不再自动继续。还有对话在等时，退出前先提醒。
- [ ] 7.6 只提醒的对话，通知和面板里都有「重置后继续」按钮。点一下，这一次就等到重置后自动继续。

### US-8 没人看着时也安全

作为睡觉时让任务接着跑的人，我想先划好边界，这样醒来不会发现它闯了祸。

- [ ] 8.1 App 不改变对话的权限。原来要用户批准的操作，继续之后仍会停下来等批准。
- [ ] 8.2 「完全访问、不询问」的对话有明显标记，是否自动继续按 1.4 的选择。看不出权限的对话也按这条处理。
- [ ] 8.3 同一个对话连续自动继续 10 次后停下并通知用户，次数可以改。用户自己发过消息后重新计数。
- [ ] 8.4 重置后超过 24 小时才有机会发送的对话，不再自动继续，只通知用户，时长可以改。
- [ ] 8.5 App 不花钱买额度，也不动用 AI Credits 或存下的额度重置次数。

### US-9 不重复、不漏

作为把事情交给 App 的人，我想它在崩溃、重启和睡眠之后也不出错，这样才敢放手。

- [ ] 9.1 同一次中断最多发出一条消息。发送途中 App 崩溃或电脑重启，也不会再发第二条。
- [ ] 9.2 App 或电脑重启后，等待列表还在，按原来的重置时间接着等。
- [ ] 9.3 电脑睡眠时不会继续；错过重置时间的，醒来并联网后 5 分钟内补上。
- [ ] 9.4 有对话在等并且接着电源时，电脑不自动睡眠；没有对话在等时，不影响睡眠。
- [ ] 9.5 合上盖子又没插电时不发送，等开盖或接上电源再发。
- [ ] 9.6 确定没发出去的消息，每 5 分钟重试一次，最多 5 次。分不清有没有发出去时不重试，直接通知用户。
- [ ] 9.7 好几个对话同时到点时，按中断的先后依次发送，其中一个失败不影响其他的。
- [ ] 9.8 子任务（subagent）中断时，只在它所属的主对话里继续一次。

### US-10 测试和排错

作为第一次用的人，我想确认整条链路是通的，这样不会到半夜才发现没生效。

- [ ] 10.1 两家各有「测试」按钮，往用户选的空闲对话发一条只要求回复「收到」的消息，3 分钟内显示通过，或卡在哪一步。
- [ ] 10.2 测试前说明会用掉一点额度，并让用户确认是哪个对话。
- [ ] 10.3 Codex 或 Antigravity 更新后，App 自动做一次不花额度的检查。发现不兼容就显示「需要处理」，修好之前不发送。
- [ ] 10.4 可以导出日志，里面没有对话内容和登录凭证。

### US-11 改发送的那句话

作为对结果有要求的人，我想自己写继续时发的那句话，这样任务会按我的习惯接着做。

- [ ] 11.1 两家各有一条默认消息，开头标明是 refiLLMe 自动发的：先检查进度，再接着做，不重做已完成的步骤，有失败的子任务先恢复。可以修改，也可以恢复默认。
- [ ] 11.2 可以给某个等待中的对话单独写一句，只用这一次。

### US-12 卸载干净

作为试用后不想留下的人，我想一次卸载干净，这样不会留下后台程序。

- [ ] 12.1 点「卸载」后，移除登录启动项和 Antigravity 插件；两家的对话和其他设置不变。
- [ ] 12.2 卸载并重启电脑后，没有残留的后台进程。

## 对话状态和通用要求

一次额度中断只有四种结果：已自动继续、只提醒、结束等待，或者等用户处理。

![一次额度中断的状态变化：哪种额度，等待重置，确认额度并发送，最后走到四种结果之一](images/states.webp)

| 方面 | 要求 |
| --- | --- |
| 系统 | macOS 14 以上，Apple 芯片 |
| 技术 | 用 Swift 和 SwiftUI 原生开发，用户不用另装 Python 或 Node |
| 隐私 | 不读 Codex、Antigravity 和 Claude 的登录凭证，不收集数据；日志只记对话 ID、时间和结果。Gmail 的授权是用户专门给 refiLLMe 的，只存在钥匙串里（US-15） |
| 联网 | App 没有自己的服务器，平时只调用本机的 Codex 和 Antigravity；用户打开邮件提醒以后，再连 Gmail 发信（US-15） |
| 语言 | 第一版就有中文和英文，界面和默认消息都跟随系统语言 |
| 隔离 | Codex 和 Antigravity 两部分互相独立，一家改版不影响另一家 |

## 实测结果

动手写 App 之前要确认四件事，其中三件已经通过，V1 要等额度真的用完一次。12 月 23 日在一台 Mac 上测的（macOS 15.3，ChatGPT App 26.1218，Antigravity 2.43），只用了新建的测试对话。

| 验证 | 结果 | 测出来的 | 还没测的 |
| --- | --- | --- | --- |
| V1 Antigravity 桌面版额度用完时会触发 `Stop` hook | 等待 | 正常停下时会触发。命令行版有人[用真实额度跑通过](https://github.com/google-antigravity/antigravity-cli/pull/1985) | 桌面版真的用完额度。不触发的话，改从本机对话记录里找报错 |
| V2 插件能让原对话继续 | 通过 | 插件建的和亲手建的对话都能继续：不到 1 秒接上，2 到 4 秒在同一个对话里回复完，模型和权限没变，窗口没弹，锁屏时也一样。插件放进文件夹就生效，不用重启 | 真的用完额度 |
| V3 Codex App 会接手排队的消息 | 通过 | 出错停下的对话 3 秒内开工，没加载的先在后台唤起。模型、推理强度和权限都没变，窗口没弹，锁屏时也一样 | 真的用完额度，App 没打开时 |
| V4 能读到对话的权限设置 | 通过 | 两家都分得出「完全访问」。Codex 记在日志的 `turn_context` 里。Antigravity 要依次看对话、项目和全局设置，对话自己的设置在本机的 `permission_preset` 里 | 无 |

测出来要写进设计的几点：

- **用户手动停掉的对话不会自动继续。** Codex 会暂停这种对话的排队消息，实测等了 190 秒也没开工，正好符合 3.7。正在执行 `/goal` 的对话也[可能卡住](https://dev.to/gabrielanhaia/queue-work-into-a-running-codex-session-from-another-shell-codex-queue-step-by-step-1j9)，还没测。
- **额度恢复了再排队。** Codex App 一看到排队的消息就会发，所以 3.2 的确认要放在排队之前。
- **普通链接会弹窗。** `codex://threads/<对话 ID>` 会把 Codex 弹到最前面，`codex://threads/wake/<对话 ID>` 不会。后一种不在[官方链接列表](https://learn.chatgpt.com/docs/reference/commands)里，失效时退回前一种。
- **发给 Antigravity 时要加 `--as-user`。** 不加的话，消息会标成系统消息，模型可能不当成用户的要求。命令自带的帮助里写了这个选项，官网还没写。如果以后不能用，就让 `Stop` hook 等到重置再返回 `continue`，这是[官网写明的做法](https://antigravity.google/docs/hooks)。
- **等周额度时要认压缩过的日志。** Codex 日志满 7 天没有新内容，就会压缩成 `.jsonl.zst`。
- **接口可能变。** OpenAI 写明 `codex app-server` [主要用于开发和调试，可能随时改动](https://learn.chatgpt.com/docs/developer-commands?surface=cli)，Antigravity 的 `permission_preset` 也是内部格式。每次更新后都要按 10.3 重新检查，权限读不到时按「完全访问」处理。
- **等重置时别让电脑睡着。** 锁屏测试只锁了 1 分多钟，而且特意防止了睡眠。真要等几个小时，靠的是 9.4。

## 开发顺序

先验证风险最大的部分，再做马上能用的 Codex，最后接 Antigravity。

1. **验证。** V2 到 V4 已经通过。V1 要等额度自然用完一次，不耽误先做 Codex。
2. **Codex 先能用。** 做菜单栏界面和 Codex 的自动继续。US-1 到 US-10 里和 Codex 有关的部分都在这一步完成。
3. **接入 Antigravity。** 完成 US-4，补上其他几条里 Antigravity 的部分，再把两家一起连续用一周，核对每次中断的结果。
4. **正式发布。** 完成 US-11 和 US-12，写好中英文安装说明，放出可以直接下载的版本。

## 发布安排

名字和公开方式已经定了，许可证先用 MIT。只有签名还没定，放出下载之前再决定。

| 事项 | 安排 | 原因 |
| --- | --- | --- |
| 名字 | refiLLMe | refill me 是「给我续杯」，中间藏着 LLM。名字里不带 Codex 和 Antigravity，避免商标问题 |
| 仓库 | 从第一天起公开 | 想帮到所有碰到这个问题的人；没验证过的部分在 README 里写明 |
| 许可证 | MIT | 谁都能用、能改。参考同类 MIT 项目的代码时，要保留原作者的声明 |
| 签名 | 放出下载之前再定 | 苹果开发者账号[每年 99 美元](https://developer.apple.com/support/enrollment/)；不办的话，每个人第一次打开都要去[系统设置里手动放行](https://support.apple.com/en-us/102445) |

## 同类工具

Codex 和 Antigravity 各自都有免费的现成工具，但截至 12 月 23 日，没有查到一个带界面的 App 能同时管两家的桌面版。refiLLMe 要补的就是这个空缺。

| 工具 | 管哪家 | 形式 | 和 refiLLMe 的差别 |
| --- | --- | --- | --- |
| [Codex Reset](https://codexresets.org/) | Codex 桌面版 | 菜单栏 App，MIT | 不管 Antigravity；备用方案需要「辅助功能」权限 |
| [Codex Resumer](https://github.com/manikpruthi/codex-resumer) | Codex 桌面版 | 菜单栏 App | 不管 Antigravity；靠模拟输入，会把 Codex 弹到最前面 |
| [Codex Limit Companion](https://github.com/CreateSun/codex-limit-companion) | Codex | 菜单栏 App | 不管 Antigravity；同样用 `codex queue`，但发送失败不重试 |
| [Auto-Resume for Antigravity](https://github.com/Vadson159/Antigravity_Auto-Resume) | Antigravity | 插件，MIT | 不管 Codex；界面在 Antigravity 里面，要另装 Node.js |
| [AI Auto Resume](https://marketplace.visualstudio.com/items?itemName=RoccoCaruso.ai-auto-resume) | Claude Code、Codex、Antigravity | VS Code 扩展 | 面向 VS Code 和命令行版；Antigravity 只能接最近一个对话，VS Code 要一直开着 |
| [unsnooze](https://github.com/saaranshM/unsnooze) | Claude Code、Codex、Antigravity 等 | 命令行工具，MIT | 没有图形界面；Antigravity 只管终端里的版本 |
| [agent-auto-resume](https://github.com/romenko/agent-auto-resume) | Claude Code、Codex、Antigravity | 命令行工具，MIT | 没有图形界面；桌面版要改动 App 内部的程序，Antigravity 标为实验性 |

Auto-Resume for Antigravity 用的也是 `Stop` hook 加 sidecar，还会读 Antigravity 的内部接口。refiLLMe 尽量只用官方写明的扩展方式；没写进文档的几处都留了后备做法，因为它们随时可能变。
