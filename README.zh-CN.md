# refiLLMe

**你去睡觉，它等续杯，续上接着干。**

<img src="docs/images/hero.zh-CN.svg" width="880" alt="额度用完时杯子见底，重置后续满，任务接着干">

[English](README.md) · 简体中文

Agent 干到一半，5 小时额度用完了。在 Claude Code 桌面版里勾一下 [Auto-continue when limits reset](https://code.claude.com/docs/en/whats-new/2026-w33)，重置后它自己会接着干。Codex 和 Antigravity 没有这个勾，活就停在那儿，等你回来打一句「继续」。

refiLLMe 是一个免费开源的 Mac 菜单栏 App，把这一下给它们俩都补上。

> [!IMPORTANT]
> **现在还没有能下载的版本。** Codex 这一半写好了，接下来在日常用的 Mac 上验收，然后做 Antigravity。想在第一版出来时收到通知，点页面上方的 **Watch → Custom → Releases**。

<img src="docs/images/panel.zh-CN.webp" width="880" alt="菜单栏面板。上面是一间小茶屋：红头发的大小姐端着茶壶，浅绿头发的 GPT 犯困，面前的杯子续到一半，旁边坐着一只猫。下面两个对话在等重置，一个周额度用完的对话带「重置后继续」按钮，再往下是最近的结果">

<sub>App 里的真面板，对话名和时间是编的。不想看角色，可以在设置里关掉。</sub>

## 它会做什么

- **从断的地方接着干。** 就在原来的对话里继续，模型和权限都不变。
- **先确认，再发送。** 到了重置时间，先确认额度真的回来了，只发一条消息，再看着 agent 重新开工。
- **有风险的先问你。** 「完全访问」的对话，你允许了才会自动继续。周额度用完时只提醒，想让它重置后接着干，点一下就行。
- **随时听你的。** 跳过某一个、全部暂停、马上继续，都在菜单栏里点。

## 它不会做什么

- **不绕过额度。** 不买额度，也不想办法多用，只是替你等。
- **不碰你的登录信息。** 不读 token 和密码，也没有自己的服务器。
- **不抢你的键盘鼠标。** 只用 Codex 和 Antigravity 提供的命令和插件机制，所以锁着屏也能续。

## 怎么做到的

| | Codex 桌面版 | Antigravity 桌面版 |
| --- | --- | --- |
| 发现中断 | 读你 Mac 上的会话日志 | 一个小插件，用 [`Stop` hook](https://antigravity.google/docs/hooks) |
| 知道几点重置 | 日志里的 `resets_at` | 报错里的「Resets in 2h11m50s」 |
| 在原对话继续 | [`codex queue --thread`](https://learn.chatgpt.com/docs/developer-commands?surface=cli) | 插件的 [sidecar](https://antigravity.google/docs/sidecars/) 调用 `agentapi send-message` |

**测到哪儿了：** 12 月 23 日在 Mac 上实测，两家的桌面版都能在原来的对话里自己接着干，模型不变，窗口不弹，锁着屏也行。早先的 Python 版还认得出 Codex 日志里 20 次真实的额度中断。还没测过的是真的用完额度，再等它重置。

12 个 User Story 和验收标准都在 [PRD](docs/01-requirements/prd-opus.md) 里。

## 进度

- [ ] **先测没把握的。** 两家都能在原来的对话里继续了。还差一件：真的用完额度时，Antigravity 会不会告诉插件？
- [ ] **先做 Codex。** 菜单栏 App，让 Codex 桌面版的对话自动继续。
- [ ] **再接 Antigravity。** 同一个面板，同一套规则。
- [ ] **第一次发布。** 能直接下载，附中英文安装说明。

先支持 macOS 14 以上、Apple 芯片上的两家桌面版。

## 现在就能帮上忙

你的 Codex 或 Antigravity 因为额度停过吗？[填一张简短的反馈](https://github.com/kurin0u0/refiLLMe/issues/new?template=0-limit-report.yml)，写上 App 版本和报错原文，发之前把项目名和文件路径删掉。

想写代码，先看[参与开发](CONTRIBUTING.md)。

## 名字怎么来的

念出来就是 refill me，「给我续杯」。额度是杯子，重置是续杯，中间还藏着一个 LLM。

## 许可证

代码用 [MIT](LICENSE) 许可证。角色图另有条件：大小姐和猫的形象来自 [ZipZipPipe](https://space.bilibili.com/4168597)，要署名，不可商用；GPT 来自 [AI 算法对抗大赛](https://github.com/chen-006/meow-ai-arena)，MIT 许可，角色形象设计参考：小叶子XIYZ（B 站），美术和制作：喵了个猫了个咪了个猫。详细见[图片的许可](Resources/Characters/LICENSE.md)。

refiLLMe 是独立项目，和 OpenAI、Anthropic、Google 没有关系，也没有得到它们的认可。产品名、商标和标志归各自的所有者。
