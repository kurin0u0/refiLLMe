# Antigravity 自动继续：合成方案（Opus）

- 状态：等 Owner 拍板。[流程第 4 节](../../00-workflow/collaboration-process-opus.md#4-方案)的合成稿。
- 合成自三份：[技术方案（Opus）](antigravity-auto-continue-proposal-opus.md)、[独立方案（Neon）](antigravity-auto-continue-proposal-neon.md)、[可行性和工作量（Astra）](antigravity-auto-continue-feasibility-astra.md)。三方写的时候互不看。
- 需求：[PRD](../../01-requirements/prd-opus.md) 的 US-4，加上 US-1 到 US-10 里和 Antigravity 有关的部分。
- 「实测」是 2026-12-23 在 Owner 的 Mac 上用新建的对话试出来的（Antigravity 2.43.0），「官方」是 Antigravity 官网文档写明的。

## 1. 给 Owner 看的一页

**做什么。** Antigravity 桌面版的对话因为 5 小时额度停下以后，和 Codex 一样：等到重置，在原来的对话里发一句「接着做」，再看着它重新开工。同一个杯子，同一个面板，每一行写明是哪一家的对话。

**和 Codex 不一样的三点。**

1. **要往 Antigravity 里装一个小插件。** App 先说明装什么、装在哪里，点「开启」才装，关掉就删干净。装好就能用，不用重启 Antigravity（实测）。
2. **到点以后直接发，不能先问额度。** 没恢复的话，对话会再停一次，App 按新的时间接着等；连续 3 次都这样就停下，通知你。
3. **发出去就撤不回来。** 能撤的只有还没交给 Antigravity 的那一两秒。

**一件没有把握的事。** 桌面版真的用完额度时，会不会把中断告诉插件，要等下一次自然用完才知道。先按会来做，备用做法见第 8 节。

**对你的账号有没有风险。** 有一点。[现在的条款](https://antigravity.google/terms)写明可以用插件和 hook 扩展，这个方案只用这两样，不碰登录凭证。但条款没有提到「自动继续」。10 月还是旧条款的时候，[官方论坛上的答复](https://discuss.ai.google.dev/t/supported-automation-into-an-existing-antigravity-conversation-on-a-consumer-plan/188220)是个人套餐不支持从外面往已有的对话里自动塞消息；条款是 11 月底才放宽的（[第三方网站的记录](https://antigravityban.com/terms)）。条款写明的后果是停用 Antigravity，可以申诉，不影响 Google 账号。

**这次不做。** 命令行版和编辑器版，先查额度再发（第 6 节第 3 行），改发送的那句话（US-11），公开下载。

## 2. 结构

所有决定都在 App 里，和 Codex 共用同一套规则和同一本账。插件只做两件事：报告对话开工和停下，替 App 发消息。它不计时，也不决定发不发。

```mermaid
flowchart LR
    subgraph app["refiLLMe.app"]
        ENG["RefillCore<br/>等待列表、账本、规则、计时"]
        AG["AntigravityAgent<br/>认中断、分额度、读权限"]
    end
    subgraph files["App 的数据文件夹"]
        CON["conversations<br/>每个对话现在怎样"]
        REQ["requests / answers<br/>要发的，发完的结果"]
    end
    subgraph agy["Antigravity 桌面版"]
        HOOK["hook<br/>Stop、PreInvocation"]
        SIDE["sidecar"]
        CONV["原来的对话"]
    end
    AG <--> ENG
    HOOK --> CON --> AG
    AG --> REQ --> SIDE
    SIDE -->|agentapi send-message| CONV --> HOOK
```

| 部分 | 管什么 |
| --- | --- |
| 插件 `~/.gemini/config/plugins/refillme/` | `plugin.json`、`hooks.json`、一个 sidecar，加上小程序 `refill-bridge`。hook 和 sidecar 都用它，和 App 一起编译、一起更新 |
| `conversations/<对话 ID>.json` | hook 写，每个对话只留最新的一份：这个回合什么时候开始，是不是我们发的消息开的头，停下没有、为什么停、几点重置，用的哪一组模型，文件夹名 |
| `requests/`、`answers/` | App 写要发的对话和消息，每份一个不重复的编号；sidecar 取走、发送、写回结果 |
| `bridge.lock` | sidecar 开着就一直锁住。App 靠它知道插件在不在跑 |

- **信箱不是账本。** 这些文件只记「看到了什么」。等不等、发没发过，只写在 `state.json` 里，只有 App 写。
- **不妨碍 Antigravity。** 每次调用模型之前都会触发 hook，所以小程序只读几个字段就退出，出任何错都当作没事发生，返回空的 `{}`。App 超过 30 天没打开过，hook 就什么也不做了。
- **不该写的不落盘。** hook 会收到用户的原话（`lastUserInput`），只看它是不是以 `[refiLLMe]` 开头，不保存。报错原文也不保存，只留认出来的结果。文件夹和文件都只有本人能读写（`0700`、`0600`）。

## 3. 一次中断从头到尾

| 步骤 | 做法 |
| --- | --- |
| 发现中断 | `Stop` hook 报告 `terminationReason: ERROR`，报错又写着额度用完，才算。用户点停止是 `USER_CANCELED`，做完是别的值，都不算 |
| 认报错 | 「… quota reached」「Quota exceeded」「weekly limit」算。「Resource has been exhausted (e.g. check quota)」是[一时太忙](https://github.com/Rahularya01/pi-antigravity/issues/49)，不算。认不出的也不算，只在日志里记一次「没认出来」，不写原文。这几种写法来自命令行版和同类工具，桌面版的原文等 V1 的结果再核对 |
| 算重置时间 | 停下的时间加上报错里的「Resets in」。写明额度用完却没写时间的，按 5 小时算，标明「估计」 |
| 哪一组额度 | hook 给的 `modelName`：Gemini 一组，Claude 和 GPT 一组。没见过的名字单独算一组，不去猜 |
| 5 小时还是周 | 报错里写明是周额度的，或者离重置超过 5 小时的，按周额度处理，只提醒 |
| 权限 | 依次看对话、项目、全局的设置（实测）。`TURBO` 是完全访问；自己加了规则、放开所有命令或所有写文件的（`command(*)`、`write_file(*)`）也是。读不出来只提醒。发送前再读一次 |
| 到点以后 | 再等 60 秒。看这个对话有没有新回合，有就不发，记成「你自己继续了」 |
| 发送 | 先记账，再写一份请求。sidecar 取走，运行 `agentapi send-message --as-user <对话 ID> <消息>`。实测不到 1 秒开工，窗口不弹，模型和权限不变 |
| 确认开工 | `PreInvocation` 报告同一个对话有了新回合，而且开头是我们的标记，才写「已自动继续」 |

**Antigravity 没开着**：在后台打开它，只开这一次。60 秒内插件没有起来，就标「要处理」，通知用户。起来以后多等 10 秒，因为它重启后会[自己恢复没做完的对话](https://antigravity.google/docs/changelog/?tab=ide)，这个对话没有自己动起来才发。

**子任务**：hook 给出 `rootConversationId`（官方，2.38 起）。只管主对话停下，只往主对话发。

## 4. 不重复、不漏

规则和 Codex 一样：先记账再发送，宁可少发一条。难点是中间隔着一个 sidecar，App 和它都可能在任何时候退出。

1. **一份请求只有一方拿得到。** sidecar 取走请求时给文件改名，App 要撤回时也是改名，系统保证只有一个成功。App 撤回成功，就确定没发。
2. **过期作废。** 请求写着有效到几点，最多 1 分钟。Mac 睡着又醒来，sidecar 不会把几小时前的请求发出去。
3. **取走了却没有回答**，就是分不清。先看对话有没有开头是我们标记的新回合，再看 Antigravity 自己给每次 `agentapi` 调用留的记录（官方，`sidecar_data/…/events/`）。都看不出来就标「要处理」，不再发。
4. **命令报错，不等于没发出去**，按第 3 条核对。命令根本没能启动的，才算没发出去，5 分钟后再试，最多 5 次。
5. **同一组的一个一个来。** 几个对话同时到点，先发最早停下的。它要是马上又停在额度上，同组的其他对话直接改用新的时间，不再一个个去碰。所以周额度也用完的时候，一组最多白发一条。另一组照常。

## 5. 靠 Antigravity 的哪些东西，变了怎么办

| 用到的 | 官方写明了吗 | 变了会怎样 |
| --- | --- | --- |
| `Stop`、`PreInvocation` 和里面的字段 | 写了 | 自检不通过，不发送 |
| 插件文件夹、`hooks.json`、sidecar | 写了 | 插件起不来，显示「需要处理」 |
| `agentapi send-message` | 写了 | 同上 |
| `--as-user` | 只在命令自带的帮助里 | 自检时看帮助里还有没有它。没有就不发，显示「需要处理」，因为消息会变成系统消息（实测） |
| 额度报错的写法 | 没有 | 认不出就不会等，也不会误发 |
| 权限设置的位置和写法 | 没有 | 读不出来，只提醒 |

Antigravity 更新以后，自检只看帮助和文件，不发消息，不花额度。

## 6. 逐条对比

大方向两份方案一样：官方插件加 sidecar，`Stop` 发现中断，`PreInvocation` 确认开工，计时、去重和存盘都留在 App 里，旧的 `state.json` 照样能读。下面是不一样的地方。

| 条目 | 采纳谁的 | 没采纳的和原因 |
| --- | --- | --- |
| 1. App 和插件怎么传话 | Opus：文件 | Neon 用本机端口（Unix socket）。hook 报告中断时 App 可能没开着，端口没人听，还得再写一份文件。只用文件少一套东西，两边中途退出以后也看得出做到哪一步。Neon 说的「每个请求一个不重复的编号」「只有本人能读写」采纳了 |
| 2. 报错里没写时间 | 两份都改了 | 两份都写「读不出来按 5 小时算」。查到一时太忙的报错也带 quota 这个词，所以改成先认准是额度用完，再估时间 |
| 3. 发之前查额度 | Opus：这次不查 | Neon 要先运行 `agy usage --json`。它说的问题是真的：周额度也用完时不该发。登录倒不是问题，官方写明[本机的几个客户端共用登录](https://antigravity.google/docs/install/)。但只装桌面版的 Mac 上没有这条命令，要多装一个命令行版；返回的字段官网没写；[官方论坛 11 月 23 日的答复](https://discuss.ai.google.dev/t/policy-clarification-using-agy-p-usage-output-format-json-for-a-personal-local-dashboard-google-ai-pro/203369)说个人套餐不支持让别的程序去调它，条款改写以后没有新的说法。Neon 后来补充说，同意不能当必需的前提。所以改用第 4 节第 5 条，把白发压到一组一条。以后可以给本来就装了命令行版的人多加一层确认 |
| 4. 没见过的模型名 | Opus：单独算一组 | Neon 只提醒。新模型出得很勤，只提醒等于每出一个就停用一次；单独算一组，最坏是多试一条 |
| 5. 自己加的权限规则 | Neon：放开所有命令的也算完全访问 | Opus 只看 `permission_preset`，会漏掉这一种 |
| 6. 后台打开 Antigravity | Neon：只开一次，超时就提醒 | Opus 没写超时。Neon 建议 20 秒，这里放宽到 60 秒，因为刚打开时可能在更新或者登录 |
| 7. `--as-user` 没了怎么办 | Neon：停下来提醒 | Opus 和 PRD 想退到「让 `Stop` hook 一直等到重置」。Neon 反对得对：对话一直显示在工作，Mac 一睡、Antigravity 一退出就断了 |
| 8. sidecar 退出以后 | Opus：`always`，一直拉起来 | Neon 用 `on-failure`。官方写明这一种只给一次性的命令用 |
| 9. 怎么装插件 | Opus：App 直接写进插件文件夹 | Neon 优先用 `agy plugin install`。同样要先装命令行版，而且多一种装法就多一套测试。Neon 提的 `agy plugin validate --strict` 放进 CI |
| 10. 装好以后要不要用户确认 | 都不用 | Neon 写了要引导确认弹窗。官方写明 sidecar 声明了权限或参数才弹，这两样都不声明，Neon 也同意。插件没起来时，提示用户去 Antigravity 的 Plugins 页看一眼 |
| 11. 先试再写 | Neon：写代码之前先把没把握的事逐条试掉 | Opus 把真机测试放在最后。放前面，方案错了改得早 |
| 12. 撞车检查 | 两份合在一起 | 认出 PRD 里列的三个同类工具：Auto-Resume for Antigravity、unsnooze、agent-auto-resume |

ChatGPT 的评估和工作量见第 7 节。

## 7. 分几张单

负责人照 Owner 12 月 24 日定的分工：Claude 前端，ChatGPT 后端，Gemini 数据库和运维。每个 PR 都由另外两位审。

| 单 | 内容 | 风险 | 负责 | 依赖 | 工作量 |
| --- | --- | --- | --- | --- | --- |
| 1 | 摸底：用新建的测试对话把没把握的事逐条试掉，见第 8 节 | 普通 | Gemini | 拍板 | 待评估 |
| 2 | 契约：规格、验收表、测试清单、设计、App 和插件之间的文件格式，顺带改 PRD | 普通 | Claude | 1 | 待评估 |
| 3 | 假的 Antigravity：照官方文档调用 hook、带起 sidecar，带一个假的 `agentapi`；编的报错样本 | 普通 | Gemini | 2 | 待评估 |
| 4 | `refill-bridge`：hook 和 sidecar，取请求、发送、写回结果 | 高 | ChatGPT | 2 | 待评估 |
| 5 | `AntigravityAgent` 和核心里的额度分组：认中断、读权限、发送、在后台打开、自检 | 高 | ChatGPT | 4 | 待评估 |
| 6 | 插件的安装、更新、删除；对话文件的版本和清理 | 高 | Gemini | 4 | 待评估 |
| 7 | 首次设置里的「开启」、设置页、面板里两家一起显示、测试按钮 | 高 | Claude | 5、6 | 待评估 |
| 8 | 把小程序编进 App，两种芯片都能用；CI 里跑假的 Antigravity，再在 GitHub 的 Mac 上走一遍 | 普通 | Gemini | 3 到 7 | 待评估 |
| 9 | 撞车检查；在 Owner 的 Mac 上走一遍；安装和验收说明 | 高 | Claude | 8 | 待评估 |

## 8. 怎么测

- **先摸底**（第 1 张单），都用新建的测试对话：对话正忙、刚被点了停止时，`send-message` 会怎样；`lastUserInput` 是不是带着我们的标记；自己加的权限规则存在哪里；Antigravity 没开着时能不能在后台打开；子任务停下时主对话会怎样；插件删掉以后留下什么。
- **单元测试**：每种停下的原因、报错的各种写法、额度分组、权限、请求的取走、撤回和过期。样本全是编的。
- **假的 Antigravity**：一个脚本照官方文档扮演桌面版，让对话停在假的额度上，走完整条链路。每一步都杀一次 App 和 sidecar，消息最多一条。CI 每次都跑。
- **随机的世界**：现有的随机测试加上第二家，两组额度、两边随时退出，跑几万个。
- **真的用完额度**（V1）：等它自然发生，不为了测试故意去用完。Owner 的 Mac 上已经有一个只记录、不发消息的插件，下次用完就知道结果。

**V1 不通过怎么办。** 改成从 `transcriptPath`（官方字段）指的对话记录里找报错：一个回合开始了，却一直没有 `Stop`，就去看记录的最后一步。记录的格式官方没写，所以只当后备。「谁来认出中断」在第 5 张单里单独成一块，换过去时其他部分不动。

## 9. 跟着要改的 PRD

Owner 拍板以后，在第 2 张单里一起改：

| 地方 | 改成 |
| --- | --- |
| 4.2 | 报错写明额度用完、只是没写时间的，才按 5 小时算。一时太忙的报错不算中断 |
| 4.6 | 后台打开只试一次，60 秒内插件没起来就提醒 |
| 5.2 | Antigravity 没法先查额度。周额度也用完的时候，一组最多白发一条，然后按周额度处理 |
| 8.2 | 自己加了规则、放开所有命令或所有写文件的，也算完全访问 |
| 实测结果里 `--as-user` 那一条 | 去掉「让 `Stop` hook 等到重置」这条后路，改成停下来提醒 |

## 10. 风险

| 风险 | 怎么应对 |
| --- | --- |
| Google 改主意，不允许这样用 | 只用官方写明的扩展方式，不读凭证，不调内部接口。首次开启时把第 1 节那段话告诉用户 |
| 桌面版额度用完时不触发 `Stop` | 第 8 节的后备做法 |
| 到点了额度其实没恢复，[有人遇到过重置时间一直不走](https://discuss.ai.google.dev/t/persistent-429-resource-exhausted-for-5-days-despite-5-hour-quota-timer-resetting/182743) | 连续 3 次就停下，通知用户 |
| 用户开着「用完额度就扣 AI Credits」 | 这个开关是用户在 Antigravity 里自己设的，App 不改。开着的时候，额度用完会[直接改扣 Credits](https://antigravity.google/docs/plans/)，对话不会停，也就轮不到我们。只剩一种情况：停下以后才打开它，周额度又正好用完，我们发的那一条会扣 Credits。摸底时看这个开关能不能读到，读得到就改成只提醒，读不到就写进首次设置的说明 |
| 正在跑 `/goal` 的对话，编辑器版[有人遇到过](https://discuss.ai.google.dev/t/unbounded-infinite-loop-in-goal-stop-hook-upon-quota-exhaustion-429/183956)用完额度还不停地重试 | 不会真正停下，也就不归我们管。摸底时试一次，写进说明 |
| 没有签名的小程序被系统拦下 | 由已经打开过的 App 写到插件文件夹里，不带「从网上下载」的标记。第 8 张单在 GitHub 的 Mac 上确认 |
