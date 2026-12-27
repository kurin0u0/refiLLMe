# Antigravity 自动继续：技术方案（Opus）

- 状态：提案。[流程第 4 节](../../00-workflow/collaboration-process-opus.md#4-方案)的三份之一，还没有和另外两份合成，Owner 还没拍板。
- 需求：[PRD](../../01-requirements/prd-opus.md) 的 US-4，加上 US-1 到 US-10 里和 Antigravity 有关的部分。
- 标着「实测」的，是 2026-12-23 在 Owner 的 Mac 上用新建的对话试出来的（Antigravity 2.43.0）；标着「官方」的，在 [hook](https://antigravity.google/docs/hooks) 和 [sidecar](https://antigravity.google/docs/sidecars/) 两页文档里写着。

## 1. 给 Owner 看的一页

**做什么。** Antigravity 桌面版的对话因为 5 小时额度停下以后，和 Codex 一样：等到重置，在原来的对话里发一句「接着做」，再看着它重新开工。还是同一个杯子、同一个面板，每一行写明是哪一家的对话。

**和 Codex 不一样的三点。**

1. **要往 Antigravity 里装一个小插件。** App 先说明装什么、装在哪里，点「开启」才装，关掉就删干净。装好就能用，不用重启 Antigravity（实测）。
2. **到点以后直接发，不能先问额度。** Antigravity 没有给外面查额度的接口。还没恢复的话，对话会再停一次，App 按新的时间接着等；连续 3 次都这样就停下，通知你。
3. **发出去就撤不回来。** Codex 有一个排队的地方，Antigravity 没有，消息一到就开工。所以能撤的只有「还没交给 Antigravity」的那一两秒。

**一件没有把握的事。** 桌面版真的用完额度时，会不会把中断告诉插件。命令行版有人[用真实额度跑通过](https://github.com/google-antigravity/antigravity-cli/pull/1985)，桌面版要等下一次自然用完才知道。先按会来做，同时备好另一条路，见第 9 节。

**这次不做。** 命令行版和编辑器版，改发送的那句话（US-11），公开下载。

## 2. 结构

`RefillCore` 照旧做所有决定，新加一个 `AntigravityAgent` 接上家。插件只做两件事：报告对话开工和停下，替 App 发消息。它不计时，也不决定发不发。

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
| 插件 `~/.gemini/config/plugins/refillme/` | `plugin.json`、`hooks.json`、一个 sidecar，加上小程序 `refill-bridge`。hook 和 sidecar 都用这一个小程序，和 App 一起编译、一起更新 |
| `conversations/<对话 ID>.json` | hook 写，每个对话只留最新的一份：这个回合什么时候开始，是不是我们发的消息开的头，停下没有、为什么停、几点重置，用的哪一组模型，文件夹名 |
| `requests/`、`answers/` | App 写要发的对话和消息，sidecar 取走、发送、写回结果 |
| `bridge.lock` | sidecar 开着就一直锁住。App 靠它知道插件在不在跑 |

**插件不能妨碍 Antigravity。** 每次调用模型之前都会触发 hook，所以小程序只读几个字段就退出，出任何错都当作没事发生，返回空的 `{}`。App 超过 30 天没打开过，hook 就什么也不做了。

**不该写的不落盘。** hook 会收到用户的原话（`lastUserInput`），只看它是不是以 `[refiLLMe]` 开头，不保存。报错原文也不保存，只留认出来的结果。

## 3. 一次中断从头到尾

| 步骤 | 做法 |
| --- | --- |
| 发现中断 | `Stop` hook 报告 `terminationReason: ERROR`，报错里写着额度用完（官方示例：「Individual quota reached … Resets in 2h11m50s」）。用户点停止是 `USER_CANCELED`，做完是别的值，都不算。认不出的报错也不算 |
| 算重置时间 | 停下的时间加上报错里的「Resets in」。读不出来就按 5 小时算，标明「估计」 |
| 哪一组额度 | hook 给的 `modelName`：Gemini 一组，Claude 和 GPT 一组。没见过的名字单独算一组，不去猜 |
| 5 小时还是周 | 报错里写明是周额度的，或者离重置超过 5 小时的，按周额度处理，只提醒 |
| 权限 | 依次看对话、项目、全局的 `permission_preset`（实测）。读不出来只提醒。等的时候用户可能改权限，发送前再读一次 |
| 到点以后 | 再等 60 秒。看这个对话有没有新回合，有就不发，记成「你自己继续了」 |
| 发送 | 写一份请求，sidecar 取走，运行 `agentapi send-message --as-user <对话 ID> <消息>`。实测不到 1 秒开工，窗口不弹，模型和权限不变 |
| 确认开工 | `PreInvocation` 报告同一个对话有了新回合，而且开头是我们的标记，才写「已自动继续」 |

**Antigravity 没开着**：先在后台打开它，等 sidecar 起来（实测约 2 秒）。它重启以后会[自己恢复没做完的对话](https://antigravity.google/docs/changelog/?tab=ide)（2.35.1 起），所以多等 10 秒，这个对话没有自己动起来才发。

**子任务**：hook 给出 `rootConversationId`（官方，2.38 起）。只管主对话停下，只往主对话发。子任务因为额度停下时，主对话接到结果后自己也会停，算同一次。这一点还没实测，放在第 9 节。

## 4. 不重复、不漏

规则和 Codex 一样：先记账再发送，宁可少发一条。难点是中间隔着一个 sidecar，App 和它都可能在任何时候退出。

1. **一份请求只有一方拿得到。** sidecar 取走请求时给文件改名，App 要撤回时也是改名，系统保证只有一个成功。App 撤回成功，就确定没发。
2. **过期作废。** 请求写着有效到几点，最多 1 分钟。Mac 睡着又醒来，sidecar 不会把几小时前的请求发出去。
3. **取走了却没有回答**，就是分不清。先看对话有没有开头是我们标记的新回合，再看 Antigravity 自己给每次 `agentapi` 调用留的记录（官方，`sidecar_data/…/events/`）。都看不出来就标「要处理」，不再发。
4. **命令报错，不等于没发出去**，按第 3 条核对。命令根本没能启动的，才算没发出去，5 分钟后再试，最多 5 次。
5. **同一组的一个一个来。** 几个对话同时到点，先发最早停下的。它要是马上又停在额度上，同组的其他对话直接改用新的时间，不再一个个去碰。另一组照常。

## 5. 靠 Antigravity 的哪些东西，变了怎么办

| 用到的 | 官方写明了吗 | 变了会怎样 |
| --- | --- | --- |
| `Stop`、`PreInvocation` 和里面的字段 | 写了 | 自检不通过，不发送 |
| 插件文件夹、`hooks.json`、sidecar | 写了 | 插件起不来，显示「需要处理」 |
| `agentapi send-message` | 写了 | 同上 |
| `--as-user` | 只在命令自带的帮助里 | 自检时看帮助里还有没有它。没有就不发，因为消息会变成系统消息（实测） |
| 额度报错的写法 | 没有 | 认不出就不会等，也不会误发。写进日志「有一次没认出来的报错」，不写原文 |
| `permission_preset` | 没有 | 读不出来，只提醒 |

Antigravity 更新以后，自检只看帮助和文件，不发消息，不花额度。

[条款](https://antigravity.google/terms)允许用 hook 和插件扩展，禁止在官方程序之外用它的登录凭证。这个方案不读凭证，不连 Google 的服务器，也不调 Antigravity 内部的接口。

## 6. 选了什么，没选什么

| 选了 | 没选 | 原因 |
| --- | --- | --- |
| 插件只上报和转发，计时在 App 里 | 像官方仓库里那份示例一样，让 `Stop` hook 一直等到重置再返回 `continue` | 等的时候对话一直显示在工作；Antigravity 一退出就断了；App 看不到它，也叫不停。`--as-user` 哪天没了，就退到这个做法 |
| sidecar 发消息 | Antigravity 的 Automations | 它只能接着自己建的对话，[不能指定原来的对话](https://discuss.ai.google.dev/t/feature-request-persistent-automations-targeting-an-existing-conversation-surviving-restarts/206758) |
| 到点直接发 | 用内部接口 `RetrieveUserQuotaSummary` 查额度 | 同类插件这样做，但它不是给外面用的 |
| 这次不接 `agy usage --json` | 用它先确认额度 | 是官方命令，可是要另装命令行版、另外登录。以后可以在装了的 Mac 上多一层确认 |
| 编译好的小程序 | shell 脚本 | 每次调用模型都会跑，要快；「哪些不落盘」能写成单元测试 |
| 用文件传话 | 开一个本机端口 | 谁没开着都不丢，出了问题能直接打开看，也不用管端口被谁连上 |

## 7. 要改动现有代码的地方

`RefillRuntime` 和 `CodexAgent` 的行为不变。

| 地方 | 改什么 |
| --- | --- |
| `QuotaStop` | 多一项「哪一组额度」。旧的 `state.json` 里没有，按 Codex 的一组处理 |
| `AgentConnector.quota` | 问的时候带上是哪一次中断，好分清是哪一组 |
| `Engine` | 同组的对话共用一个重置时间，一个一个发 |
| `AgentHealth` | 多一种状态「需要开启」 |
| `AppModel` | 接上第二家；点对话名时，Antigravity 只打开 App |

## 8. 分几张单

负责人照 Owner 12 月 24 日定的分工：Claude 前端，ChatGPT 后端，Gemini 数据库和运维。每个 PR 都由另外两位审。

| 单 | 内容 | 风险 | 负责 | 依赖 |
| --- | --- | --- | --- | --- |
| 1 | 契约：规格、验收表、测试清单、设计、App 和插件之间的文件格式 | 普通 | Claude | 拍板 |
| 2 | 假的 Antigravity：照官方文档调用 hook、带起 sidecar，带一个假的 `agentapi`；编的报错样本 | 普通 | Gemini | 1 |
| 3 | `refill-bridge`：hook 和 sidecar，取请求、发送、写回结果 | 高 | ChatGPT | 1 |
| 4 | `AntigravityAgent` 和核心里的额度分组：认中断、读权限、发送、在后台打开、自检 | 高 | ChatGPT | 1、3 |
| 5 | 插件的安装、更新、删除；对话文件的版本和清理 | 高 | Gemini | 3 |
| 6 | 首次设置里的「开启」、设置页、面板里两家一起显示、测试按钮 | 高 | Claude | 4、5 |
| 7 | 把小程序编进 App，两种芯片都能用；CI 里跑假的 Antigravity，再在 GitHub 的 Mac 上走一遍 | 普通 | Gemini | 2 到 6 |
| 8 | 撞车检查认出 Antigravity 的同类插件；在 Owner 的 Mac 上走一遍 | 高 | Claude | 7 |

第 2 张和第 3 张可以同时做。工作量由 ChatGPT 评估，这里不替它估。

## 9. 怎么测

- **单元测试**：每种停下的原因、报错的各种写法、额度分组、权限三层、请求的取走、撤回和过期。样本全是编的。
- **假的 Antigravity**：一个脚本照官方文档扮演桌面版，让对话停在假的额度上，走完整条链路。每一步都杀一次 App 和 sidecar，消息最多一条。CI 每次都跑。
- **随机的世界**：现有的随机测试加上第二家，两组额度、两边随时退出，跑几万个。
- **真机**，都用新建的测试对话：没打开的对话、锁屏、Antigravity 没开着、子任务、两种权限。
- **真的用完额度**（V1）：等它自然发生，不为了测试故意去用完。Owner 的 Mac 上已经有一个只记录、不发消息的插件，下次用完就知道结果。

**V1 不通过怎么办。** 改成从 `transcriptPath`（官方字段）指的对话记录里找报错：一个回合开始了，却一直没有 `Stop`，就去看记录的最后一步。记录的格式官方没写，所以只当后备。「谁来认出中断」在第 4 张单里单独成一块，换过去时其他部分不动。

## 10. 要 Owner 定的

1. **范围和排期**：照第 1 节，这次只做桌面版。
2. **让另外两位写代码**：ChatGPT 和 Gemini 之前只读不写。要它们写，就得允许 Codex 和 Antigravity 在你的 Mac 上推分支、开 PR。

## 11. 风险

| 风险 | 怎么应对 |
| --- | --- |
| 桌面版额度用完时不触发 `Stop` | 第 9 节的后备做法 |
| 到点了额度其实没恢复，[有人遇到过重置时间一直不走](https://discuss.ai.google.dev/t/persistent-429-resource-exhausted-for-5-days-despite-5-hour-quota-timer-resetting/182743) | 连续 3 次就停下，通知用户 |
| 正在跑 `/goal` 的对话，编辑器版[有人遇到过](https://discuss.ai.google.dev/t/unbounded-infinite-loop-in-goal-stop-hook-upon-quota-exhaustion-429/183956)用完额度还不停地重试 | 不会真正停下，也就不归我们管。真机时试一次，写进说明 |
| 官方在收紧 sidecar 的权限（命令行版 1.5.27） | 只用文档里写明的命令；每次更新后自检 |
| 没有签名的小程序被系统拦下 | 由已经打开过的 App 写到插件文件夹里，不带「从网上下载」的标记。第 7 张单在 GitHub 的 Mac 上确认 |
