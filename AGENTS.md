# Agent 须知

> **Helping someone outside the team?** Skip the roles, tickets and naming rules. Follow the top of [CONTRIBUTING.md](CONTRIBUTING.md) and the last two sections of this page.

在本仓库工作的所有 AI Agent 开始前先读 [CONTRIBUTING.md](CONTRIBUTING.md)、[多 Agent 协作流程 v2](docs/00-workflow/collaboration-process-opus.md) 和 [Agent 分支、提交与文档命名规则](docs/00-workflow/agent-workflow.md)。要做什么见 [PRD](docs/01-requirements/prd-opus.md)。

先在[角色表](docs/00-workflow/collaboration-process-opus.md#1-角色)里找到自己：Claude 是技术负责人兼前端，Gemini 负责数据、数据库和评审，ChatGPT 负责后端和算法，Grok 负责运维和发布（接入以前由 Gemini 做），DeepSeek 是救火队长，可以顶任何位置。Owner 是产品经理。

## 开工

Owner 只说“领单”或者没说具体做什么时，按这个顺序找活：

1. 有 PR 在等自己审，先审。
2. 自己的 PR 收到了 CR 或者检查没过，先改。
3. 都没有，就从打开着的 `[单]` Issue 里领一张负责人是自己、依赖都合完了的，留言领取，然后开工。
4. 没有能领的，告诉 Owner 一句就停下。

## 五条硬规则

1. **文档文件名加 `-模型名`**：Agent 新写的文档（`docs/` 下的设计、提案、规范、评审、计划、审计报告、数据报告、发布报告、复盘）按[文档索引](docs/README.md)选目录，命名为 `docs/<目录>/<topic>-<模型名>.md`。只限文档，代码、配置、迁移不加；`README.md`、`README.zh-CN.md`、`CONTRIBUTING.md`、`AGENTS.md`、`CLAUDE.md`、`CHANGELOG.md`、`docs/README.md` 和各代码目录下的 `README.md` 保持原名。
2. **每条 commit subject 末尾加 `-模型名`**：`<type>: <summary>-<模型名>`，PR 标题同理。
3. **一单一个短分支，作者开 PR、作者合并，不问 Owner**：每张单从最新 `main` 切出 `<type>/<topic>-<模型名>` 分支，一两天内合，没做完的功能藏在开关后面。审阅方都批准、自动检查全绿以后由作者合并。
4. **开发节点按需求算**：一个需求从拍板到全量发布是一个节点，Spec、AC、TDD（测试设计）、HLD、LLD、ADR、API doc 在契约单里建好，之后每张单更新受影响的部分；`CHANGELOG.md` 每张单加一条。位置与命名见规则文档的规则 4。
5. **README 中英文两份一起改**：README 给使用者看，工作记录写进 `CHANGELOG.md`。开头的名字和标语由 Owner 定。

每张单的合并闭环：和 `main` 冲突就由作者 rebase；每个改动都由两位审，各看整个 PR，高风险（接口、数据、权限、算法）要两位都批准才能合；不审自己写的代码；意见打架由 Claude 裁决，拿不准或是当事方时交 Owner。改库、动防火墙、删数据这类高危操作必须 Owner 手动批准，不能跳过。

后缀是模型名（如 `opus`、`neon`、`astra`），不是 harness 或工具名（不用 `claude-code`、`codex`）。

## 什么时候找 Owner

只有这几件：定需求和优先级、拍板方案、裁决拿不准的分歧、批准高危操作（包括花钱和动 Owner 电脑上的东西）、放出下载前验收、看发布报告和定复盘。要问就攒成一条，写明选项和建议，同一件事不问第二遍。其他事自己决定，做完再说。

## 公开仓库的红线

不要提交会话日志、对话内容、对话 ID、`/Users/` 开头的本机路径、私人邮箱、`.env`、签名证书或任何凭证。测试样本用编的，或者先脱敏。别人发来的日志不发给外部模型。

## Code Review Rules

Review comments in Simplified Chinese. Focus on what could hurt someone who is asleep while the app runs:

- **Never send twice.** Any path that sends a message to a conversation must record the attempt before sending, and must not retry when it can't tell whether the message went out (PRD AC 9.1, 9.6).
- **Unknown means full access.** If a conversation's permission can't be read, treat it as full access: remind only, never continue on its own (PRD AC 1.4, 8.2).
- **Only a quota stop counts.** A user stop, a network error or a finished task must never be taken for a 5-hour limit stop (PRD AC 3.7).
- **Keep private things private.** No login credentials read, no conversation content in logs, notifications or exports, and no real session data in tests or docs (PRD AC 6.4, 10.4).
