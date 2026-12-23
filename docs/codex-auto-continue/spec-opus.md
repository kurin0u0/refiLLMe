# Codex 自动继续：Spec（Opus）

- 节点：`codex-auto-continue`。Owner 2026-12-24 拍板开工。
- 来源：[PRD](../01-requirements/prd-opus.md)、[技术方案](../02-design/backend/codex-auto-continue-proposal-opus.md)。
- 其他文档：[验收表](ac-opus.md)、[测试清单](tdd-opus.md)、[概要设计](hld-opus.md)、[详细设计](lld-opus.md)、[接口说明](api-opus.md)、ADR [0001](../adr/0001-swift-package-single-process-opus.md) [0002](../adr/0002-root-turn-identity-opus.md) [0003](../adr/0003-at-most-once-send-opus.md)。

## 目标

Codex 桌面版的对话因为 5 小时额度停下以后，等到重置，确认额度回来了，在原来的对话里发一句「接着做」，让它自己跑下去。同一次中断最多发一条。

## 范围

| User Story | 这个节点做什么 |
| --- | --- |
| US-1 首次设置 | 1.1、1.2、1.4 到 1.6。Antigravity 一栏先显示「还没支持」 |
| US-2 不撞车 | 全部，只管 Codex 这一家 |
| US-3 Codex 自动继续 | 全部 |
| US-5 周额度 | 全部，只管 Codex 这一家 |
| US-6 看状态、收提醒 | 全部 |
| US-7 跳过、暂停、马上继续 | 全部 |
| US-8 没人看着也安全 | 全部 |
| US-9 不重复、不漏 | 全部 |
| US-10 测试和排错 | 全部，只管 Codex 这一家 |
| US-11 改发送的那句话 | 只做 11.1 里的默认消息，修改放到正式发布前 |

不做：US-4（Antigravity，下一个节点）、US-12（一键卸载）、公开下载、苹果签名、Codex 的命令行版和编辑器版。

## 比 PRD 更严的两处

都是审阅时发现的安全问题，往更保守的方向改，验收时告诉 Owner。

| PRD | 这里怎么做 | 原因 |
| --- | --- | --- |
| 8.2 看不出权限的对话，按「完全访问」的选择处理 | 看不出权限的一律只提醒，用户允许了「完全访问也自动继续」也一样 | 读不出来多半是 Codex 改了格式，这时不该替用户做主 |
| 7.2、7.5 暂停和退出后不再发送 | 已经排进 Codex 队列、还没开工的那条也撤回来。撤不回来就明说「可能还会执行」 | 消息进了 Codex 的队列就不归 App 管了，不撤回的话，用户以为停了，其实没停 |

再加一条 PRD 没写的：装 App 之前就停下的对话只提醒，不会一装上就自己跑起来。

## 数据

本机两个文件，都在 `~/Library/Application Support/refiLLMe/`：`state.json`（等待列表和最近记录）、`settings.json`（设置）。字段见[接口说明](api-opus.md#3-本机文件)。不联网，不收集。

## 目录和负责人

| 目录 | 放什么 | 原定负责 |
| --- | --- | --- |
| `Sources/RefillCore/`、`Sources/RefillRuntime/` 和各自的测试 | 等待列表、规则、账本、存盘、定时 | ChatGPT |
| `Sources/CodexAgent/`、`Tests/CodexAgentTests/` | 读日志、查额度、发送、核对、撤回 | ChatGPT |
| `Sources/refiLLMe/`、`Sources/RefillPanel/`、`Resources/` | 界面、通知、系统功能、图标、中英文文案 | Claude |
| `Sources/refillctl/` | 开发用的命令行，不给用户 | ChatGPT |
| `tools/codex-lab/` | 假的额度后端和端到端测试 | Gemini |
| `tools/app/`、`.github/workflows/`、`Package.swift` | 编译、打包 | Grok |

这个节点的单都由 Claude 先写，ChatGPT 用 Codex 审。
