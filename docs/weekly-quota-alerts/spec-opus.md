# 每周额度和邮件提醒：Spec（Opus）

- 节点：`weekly-quota-alerts`。Owner 2027-01-01 定稿需求，排 P1。方案还没写，这一份是需求阶段的草稿，写代码之前按合成方案补齐。
- 来源：[需求文档](../01-requirements/weekly-quota-alerts-prd-opus.md)，需求 [#22](https://github.com/kurin0u0/refiLLMe/issues/22)。
- 其他文档：[验收表](ac-opus.md)。TDD、HLD、LLD、接口说明和 ADR 在方案拍板后的契约单里建（[规则 4](../00-workflow/agent-workflow.md#规则-4开发节点按需求算)）。

## 目标

在菜单栏面板里显示 Codex、Antigravity、Claude 三家这一周的额度用了多少、什么时候重置。用到用户选的比例时，发系统通知，接好 Gmail 的再发一封邮件。只用官方给出的读法，读额度不花额度。

## 范围

| User Story | 这个节点做什么 |
| --- | --- |
| US-13 看三家这一周用了多少 | 全部 |
| US-14 用到我选的比例时提醒我 | 全部 |
| US-15 接好 Gmail | 全部 |
| US-6 看状态、收提醒 | 最近记录里加上每封邮件的结果（15.8） |
| US-10 测试和排错 | 导出的日志里有读额度和发邮件的记录，没有邮箱地址和授权（10.4、15.10） |
| US-12 卸载干净 | 卸载时删掉钥匙串里的授权（15.9） |

不做：见需求文档的[不做的事](../01-requirements/weekly-quota-alerts-prd-opus.md#不做的事)。自动继续的规则一条不改：什么时候发、发不发、发什么，全部照旧。

## 三家各做到哪

| | Codex | Antigravity | Claude |
| --- | --- | --- | --- |
| 读 | `codex app-server` 的 `account/rateLimits/read`，沿用[现有的接法](../codex-auto-continue/api-opus.md)，每次 0.2 到 0.4 秒 | 等摸底 | 等摸底和方案 |
| 显示 | 读得到就显示 | 读得到就显示，读不到按 13.4 写原因 | 同左 |
| 提醒 | 是 | 读得到才提醒 | 同左 |

三家互相独立，和[通用要求](../01-requirements/prd-opus.md#对话状态和通用要求)的「隔离」一样：一家读不到或改了格式，不影响另外两家的显示和提醒。

## 和现有功能的边界

- **US-5 周额度用完：** 照旧由等待列表处理，默认只提醒。本周额度到 100% 时，面板两处的重置时间要一样（13.5）。用户选了「用完」这个比例、同时又有对话因为周额度停下时，系统通知只发一条。
- **系统通知（6.4）：** 额度提醒是第四种通知，可以单独关，连对话名也不写。
- **全部暂停（7.2）：** 只管自动继续，不管额度提醒（14.10）。
- **测试按钮（10.1）：** 不变。邮件另有「发一封测试邮件」（15.5），不碰任何对话。
- **茶屋：** 三位角色正好对上三家，大小姐是 Claude，绿色 GPT 是 Codex，猫是 Antigravity。周额度怎么画由设计稿定，信息不能只在画里（13.10）。

## 数据

字段在 LLD 定，这里只定放什么、不放什么。

| 放在哪 | 放什么 |
| --- | --- |
| `settings.json` | 每家显示还是隐藏；每家的提醒比例；提醒总开关；系统通知和邮件各自的开关；收件地址 |
| `state.json` 或新的文件，HLD 定 | 每家每种周额度最近一次读到的数字：已用的百分比、重置时间、读到的时间、从哪里读的；这一周已经提醒过的比例；今天已发的封数；每封邮件的结果 |
| 钥匙串 | Gmail 的授权或应用专用密码，只放在这里 |

- 不放：三家的登录凭证，对话名、对话内容和路径。
- 导出的日志里不写收件地址和授权。
- 本机记录加字段，发布时算「改库」，要 Owner 手动批准（[协作流程第 7 节](../00-workflow/collaboration-process-opus.md#7-合进-main-以后预发验收上线)）。旧版本读到新文件时不能出错，回滚时要用得上。

## 接口

外部要接的东西。命令、字段和错误码在接口说明里定。

| 接什么 | 用来做什么 | 现在 |
| --- | --- | --- |
| Codex `account/rateLimits/read` | 读 Codex 的周额度 | 已经在用，只读过 `codex` 这一份 |
| Antigravity | 读两组模型的周额度 | 等摸底。命令行版有 `agy usage --json`，只装桌面版的 Mac 上没有 |
| Claude Code statusline 的 `rate_limits.seven_day` | 读 Claude 的周额度 | 等方案：要改 Claude Code 的设置，只在 Claude Code 跑的时候更新 |
| Gmail | 发提醒邮件 | 等方案：需求文档里的 A、B、C 三种办法 |

App 第一次自己连外面的服务器，只连 Gmail。发布时算「动防火墙」，要 Owner 手动批准。

## 风险等级

拆单时用（[协作流程 6.2](../00-workflow/collaboration-process-opus.md#62-风险等级)）。

| 改动 | 等级 | 类别 |
| --- | --- | --- |
| 接三家的读法、接 Gmail | 高风险 | 接口 |
| 设置和状态加字段 | 高风险 | 数据 |
| 钥匙串、Gmail 授权，以及要改 Claude Code 设置的话 | 高风险 | 权限 |
| 跨过比例的判断、怎么认一周、不重复提醒、每天的上限 | 高风险 | 算法 |
| 只改面板和设置页的样子和文字 | 普通 | — |

## 功能开关

「本周额度」和「邮件提醒」各一个开关。没做完时默认关，全量发布后删掉开关和旧代码。

## 目录和负责人

按[协作流程 6.1](../00-workflow/collaboration-process-opus.md#61-按目录派单)，方案拍板后在契约单里定准。

| 目录 | 这个节点放什么 | 负责人 |
| --- | --- | --- |
| `Sources/refiLLMe/`、`Sources/RefillPanel/`、`Resources/` | 面板的「本周额度」、设置页、邮件和通知的中英文文字 | Claude |
| `Sources/RefillCore/` | 跨过比例的判断、怎么认一周、每天的上限 | ChatGPT |
| `Sources/CodexAgent/` | 读 Codex 的周额度 | ChatGPT |
| Antigravity 和 Claude 的读法、发信，目录在 HLD 定 | 读两家的周额度，发邮件 | ChatGPT |
| `Sources/RefillRuntime/` 的存盘部分、`tools/codex-lab/` | 新字段的存法；假的额度后端加上周额度；假的邮件服务器 | Gemini |
| 数据需求单 | 在真机上摸清 Antigravity 和 Claude 的周额度能从哪里读 | Gemini |
| `.github/workflows/`、`tools/app/`、`Package.swift` | 打包、联网和钥匙串要的设置 | Gemini，Grok 接入前 |

## 还没定的

见需求文档的[待定的事](../01-requirements/weekly-quota-alerts-prd-opus.md#待定的事)。
