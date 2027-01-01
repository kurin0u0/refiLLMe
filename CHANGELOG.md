# Changelog

一个需求从拍板到全量发布是一个开发节点（[规则 4](docs/00-workflow/agent-workflow.md#规则-4开发节点按需求算)）。每张单合并时在「未发布」末尾加一行；节点全量发布时，把属于它的行移到新的一节。不上线部署的节点（纯文档、流程或本地工具）合并时直接写在节点的标题下。格式：

```text
## 未发布
- <新增/变更/修复/移除>：<一句话>（#PR，节点 <node>）

## <日期> · <节点名> · <模型名>
- 新增 / 变更 / 修复 / 移除：……
- 节点文档：docs/<node>/
```

## 未发布

- 新增：中英文 README、[PRD](docs/01-requirements/prd-opus.md)（12 个 User Story 和验收标准）、MIT 许可证和示意图
- 变更：PRD 和 README 写进 12 月 23 日在 Mac 上的实测结果，新增 AC 3.8（#1）
- 新增：从 [CharADEs](https://github.com/kurin0u0/CharADEs) 搬来的[多 Agent 协作流程](docs/00-workflow/collaboration-process-opus.md)、[参与开发](CONTRIBUTING.md)、PR 和 Issue 模板，给所有人用的额度中断反馈表，CI 的 `repo-hygiene` 检查（#2）
- 新增：[Codex 自动继续的技术方案](docs/02-design/backend/codex-auto-continue-proposal-opus.md)和[节点文档](docs/codex-auto-continue/spec-opus.md)：规格、验收表、测试清单、设计、接口、三条技术决策（#3，节点 codex-auto-continue）
- 新增：App 骨架：Swift Package、打包脚本、中英文文案文件，CI 里编译、测试、打包，并在 GitHub 的 Mac 机器上试通知和开机自启（#4，节点 codex-auto-continue）
- 新增：等待列表、规则和账本：`RefillCore` 决定等、发、只提醒还是停下，`RefillRuntime` 先存盘再动手（#5，节点 codex-auto-continue）
- 新增：读 Codex 的日志：认出额度中断，把子任务归到主对话，算重置时间，读权限；开发用的 `refillctl scan`（#6，节点 codex-auto-continue）
- 新增：接上 Codex：查额度、发送、核对、撤回、后台唤起；真的 Codex 加假额度的端到端测试，在 CI 里跑（#7，节点 codex-auto-continue）
- 修复：两位审阅提出的 13 处：看不出是谁开的新回合先去撤回；命令启动前最后再确认一次；重启后先读完日志再动手；存盘失败会一直重试并告诉界面；重置时间刚过、数字过时的时候不会错认成周额度（#7，节点 codex-auto-continue）
- 新增：菜单栏图标、面板和通知，中英文；自动找到桌面版里的 Codex；CI 里画出界面，不用 Mac 也能看（#8，节点 codex-auto-continue）
- 新增：首次设置、设置页、登录时打开；启动时和每 5 分钟检查有没有别的自动继续工具，用户选好之前不发（#9，节点 codex-auto-continue）
- 新增：断网、睡眠、合盖没插电时不发；接着电源、有对话在等时不让 Mac 自己睡着；退出前先问，撤不回来的消息会说清楚；打包好的 App 在 GitHub 的 Mac 上配真的 Codex 走一遍（#10，节点 codex-auto-continue）
- 修复：Mac 上启动 Codex 的命令时，把环境变量照旧带过去；之前一个也没带，设了 `CODEX_HOME` 的人会查不到额度（#10，节点 codex-auto-continue）
- 修复：两位审阅对 #8、#9、#10 提出的 15 处。会多发或者误发的：Mac 刚要睡着、刚断网时不再启动命令；查不到有没有别的自动继续工具时，不当成没有，上次查的时候没有也一样；交给别的工具管了但列表没存成，重启后不再接着发；没见过的审批设置算读不出权限。会卡住或者误报的：重启后先读完日志，再管已经排着的消息，一时读不了的日志多读两遍；断网、睡眠时不白白唤起；取消时马上去队列里找；分不清新回合是谁开的，多看两次再下结论；App 没开着时点通知不会没反应；还没答应发通知时，通知改由脚本编辑器代发；续上的回合在暂停、撞车时不拦睡眠。另外，用户点了再发一条以后，要撤时撤的是新的那条（#10，节点 codex-auto-continue）
- 新增：设置里的测试按钮；Codex 更新后自动检查还能不能用，不能就不发；可以导出的日志，没有对话名和内容；App 图标（#11，节点 codex-auto-continue）
- 变更：每个改动都由 Gemini 和 ChatGPT 两位审，不再只限高风险；高风险的要两位都批准才能合；写明怎样叫到他们；方案照原来的规矩三方各出一份；分工写清楚：Claude 前端，ChatGPT 后端，Gemini 数据库和运维（#12）
- 修复：macOS 26 上，退出前的提问可能一直出不来，App 也跟着不动：对话框要等系统的图标服务，那个服务几分钟都不回话。图标改成 App 自己读；`on_mac.py` 等提问出现了再点，卡住时打印卡在哪一步（#13，节点 codex-auto-continue）
- 新增：面板换成「续杯茶屋」：大小姐、绿色 GPT 和猫守着柜台，杯子随着等待的时间慢慢变满，每个对话是一张茶单；设置里可以关掉角色。角色图不是 MIT，来源和条件见 [LICENSE](Resources/Characters/LICENSE.md)（#14）
- 修复：ChatGPT 复查 #8 到 #11 留下的 5 处：审批设置读不出来时，沙箱写着完全访问也只提醒；队列一时读不出来，隔一分钟再看，三次都不行才请用户处理，断网时也数次数；测试按钮启动命令前再看一眼有没有别的工具、断没断网；导出日志时整份再清一遍（#16，节点 codex-auto-continue）
- 变更：茶屋里的 GPT 换成 [AI 算法对抗大赛](https://github.com/chen-006/meow-ai-arena) 的 GPT 大姐 Astra（MIT，角色形象设计参考：小叶子XIYZ（B 站）；美术和制作：喵了个猫了个咪了个猫），署名和 MIT 全文跟图片放在一起；大小姐和猫的头饰改回原作的菊花和四角星（#19）
- 新增：[Antigravity 自动继续的合成方案](docs/02-design/backend/antigravity-auto-continue-final-opus.md)，合成自 Claude、Gemini、ChatGPT 三份独立写的方案。Owner 12 月 24 日拍板，还没有代码（#15，节点 antigravity-auto-continue）
- 修复：Gemini 审 #16 时提的 3 处，和复审时又提的几处：新版本 Codex 的权限（`permission_profile`）先于沙箱看，不套沙箱或者所有文件都开着算完全访问，交给别的程序隔离（`external`）、没见过的种类、缺字段、`null` 都算读不出来，只提醒，沙箱写着什么都一样；导出日志时两份文件各自分行，旧的那份最后一行断了也不会和新的接在一起；App 正在退出时，测试按钮不再发消息。Codex 0.170 起日志里不再写沙箱，普通权限的对话现在只提醒，补上它的是 #20（#18，节点 codex-auto-continue）
- 新增：[每周额度和邮件提醒的需求文档](docs/01-requirements/weekly-quota-alerts-prd-opus.md)：面板里显示 Codex、Antigravity、Claude 三家的周额度，用到设定的比例时发通知和 Gmail 邮件，3 个 User Story、30 条验收标准，Owner 1 月 1 日定稿，排 P1；节点的 [Spec](docs/weekly-quota-alerts/spec-opus.md) 和验收表；PRD 里「不做的事」「隐私」「联网」跟着改。还没有方案和代码（#23，节点 weekly-quota-alerts）
- 新增：[Antigravity 自动继续摸底报告（Gemini / -neon）](docs/01-requirements/data-reports/antigravity-probe-neon.md)：完成 #17 实测摸底，覆盖忙时 `send-message` 排队注入、`--as-user` 标记、回合信号、`PostInvocation` 时序、子任务、hook 串行延迟与删装插件行为，并备妥待启动的冷启动脚本（#21，节点 antigravity-auto-continue）
