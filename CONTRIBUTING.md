# Contributing · 参与开发

**Not on the team? You can skip almost everything below.** refiLLMe is built by one person and a few AI agents, and this page is mostly their rulebook, in Chinese. All you need is this:

- **Codex or Antigravity stopped on a limit?** [Report it](https://github.com/kurin0u0/refiLLMe/issues/new?template=0-limit-report.yml). The exact error text is the most useful thing you can send. English or Chinese, both are fine.
- **Want to send a pull request?** Open an issue first if it's more than a small fix. In the PR, say what you changed and how you tested it. We take care of the naming rules.
- **Never paste raw session logs.** They contain your conversations. Take out project names, file paths, conversation IDs and account details first.

**不是团队成员？下面的规则基本不用看。** 碰到额度中断，[填一张反馈](https://github.com/kurin0u0/refiLLMe/issues/new?template=0-limit-report.yml)就很有用。想提 PR，写清改了什么、怎么测的就行，命名规则由我们来补。不要贴原始会话日志，先去掉项目名、文件路径、对话 ID 和账号信息。

---

下面是写给 Owner（产品经理）和五个 AI 角色（Claude、Gemini、ChatGPT、Grok、DeepSeek）的：Git 分支、每张单的合并流程、commit 和 PR 规范，以及自动检查的分工。谁在什么阶段做什么，见[多 Agent 协作流程 v2](docs/00-workflow/collaboration-process-opus.md)。规则照搬自 [CharADEs](https://github.com/kurin0u0/CharADEs/blob/main/CONTRIBUTING.md)，改了哪些见[协作流程第 12 节](docs/00-workflow/collaboration-process-opus.md#12-和-charades-版本的差别)。

## 1. 每张单怎么走（一单一分支 → 作者开 PR → 审阅 → 自动检查 → 作者合并）

本仓库采用 **主干 `main` + 一单一个短分支 + Pull Request 合并**：

```mermaid
flowchart LR
    M0["main"] --> B["type/topic-模型名<br/>一单一个短分支"]
    B -->|"和 main 冲突：作者 rebase"| B
    B --> PR["作者开 PR<br/>写清改了什么、怎么测的"]
    PR --> RV["审阅方一；高风险加审阅方二"]
    RV -->|"带 CR：作者改完发回复查"| PR
    RV -->|"都批准"| CI["自动检查全绿"]
    CI -->|"不过：作者修"| PR
    CI -->|"作者合并并删分支"| M1["main"]
    M1 --> REL["预发 → 验收 → 灰度 → 全量"]
```

**PR 不问 Owner。** 开、审、改、合都由 Agent 自己走完。只有[协作流程 1.1](docs/00-workflow/collaboration-process-opus.md#11-什么时候找-owner) 列的几件事才找 Owner。

### 方案阶段
- Claude、Gemini、ChatGPT 三方各自从最新 `main` 切 `docs/<topic>-proposal-<模型名>` 分支，**写完推送前互不看**。
- Claude 的合成分支把三份原稿的分支合进来（保留原作者提交），再加上合成方案，标清采纳了谁、没采纳为什么。Owner 拍板后，它和设计稿、接口设计文档、节点文档一起作为这个需求的第一张单（契约单）走合并闭环。不再给每份草案单独开 PR；三条草案分支没有 PR，不会被自动删除，合进合成分支后由 Claude 手动删除。

### 开发阶段
- Claude 按目录把需求拆成派活单，每单标好风险等级，派给目录负责人。代码目录定下来以前先按模块派，对照见[协作流程 6.1](docs/00-workflow/collaboration-process-opus.md#61-按目录派单)。
- 每张单从最新 `main` 切出一个短分支，**一两天内合**。做不完的功能先藏在功能开关后面。
- **作者开 PR，作者合并**：审阅方都批准、自动检查全绿以后，由作者自己合进 `main` 并删除分支。

### 开发节点
- 一个需求从 Owner 拍板到全量发布算一个开发节点。Spec、AC、TDD、HLD、LLD、ADR、API doc 在契约单里建好，之后每张单只更新受影响的部分，`CHANGELOG.md` 每张单追加一条，两份 README 在改了功能或用法时更新。详见[规则 4](docs/00-workflow/agent-workflow.md#规则-4开发节点按需求算)。

## 2. 分支命名与生命周期

**所有 Agent 上传前必须遵守 [Agent 分支、提交与文档命名规则](docs/00-workflow/agent-workflow.md)**。除非 Owner 已明确决定直接合入 `main`，每张单都先切新分支。分支名、每条 commit subject（含 merge / squash）、PR 标题以及 Agent 新写的文档文件名，都以执行者自己的**模型名**小写后缀结尾，例如 `-astra`、`-opus`、`-neon`。后缀是模型名，不是 harness 或工具名（不用 `-claude-code`、`-codex`）。

| 前缀 | 用途 | 示例 |
| --- | --- | --- |
| `docs/` | 方案、设计稿、规范、契约与文档更新 | `docs/codex-auto-continue-proposal-opus` |
| `feat/` | 新功能 | `feat/12-waiting-list-opus`、`feat/codex-queue-sender-astra` |
| `fix/` | Bug 修复、安全修复 | `fix/reset-time-parse-astra` |
| `test/` | 只加或改测试、评测集 | `test/limit-stop-eval-set-neon` |
| `ci/` | GitHub Actions、构建与发布脚本 | `ci/notarize-release-<后缀>` |
| `chore/` | 依赖升级、目录整理、工具脚本维护 | `chore/pin-swift-deps-astra` |
| `refactor/` | 不改变外部行为的重构 | `refactor/quota-clock-astra` |

**生命周期红线：**
- 所有非 `main` 分支都是**短生命周期分支**，一两天内合；合并或废弃后必须及时删除本地与远端分支。
- DeepSeek 接手别人的单时沿用原分支名，不改写已有提交，交回原作者后照常走审阅。
- 若某些云端工具（如 Claude Code Web）自动生成了随机名分支（如 `claude/project-thread-xxxx`），提交前先切到符合规则的分支；平台锁定了分支名、切不了的，或者已经推上去的，PR 合并或关闭后立刻删除。
- 本地定期清理已失效的远端跟踪引用：`git fetch --prune origin`。

## 3. Commit 与 Pull Request 规范

### Commit

```text
<type>: <concise summary>-<模型名>
```

示例：
- `docs: record device test results-opus`
- `feat: send through codex queue-astra`
- `test: add limit stop eval set-neon`

常用 `type`：`feat`、`fix`、`docs`、`test`、`ci`、`refactor`、`chore`。

### PR
- 按 [PR 模板](.github/pull_request_template.md)写清：关联的单、改了什么、怎么测的（命令和结果）、风险等级、高危操作、功能开关、更新了哪些节点文档。
- 审阅结论写成 PR 评论，第一行是 `审阅结论：批准` 或 `审阅结论：需修改（CR）`，末尾署名角色、后缀和审阅位。所有 PR 都由同一个 GitHub 账号开，没法点 Approve，以这条评论为准。Codex 在 GitHub 上的自动审阅以 👍 为准，见[协作流程 6.5](docs/00-workflow/collaboration-process-opus.md#65-怎样叫到审阅方)。
- 外面的人提的 PR 由 Claude 审，审完告诉 Owner 要不要收，Owner 点头后再合。

### 合并方式
- 由**作者**在审阅方都批准、CI 全绿后合并。默认 **Create a merge commit**，合并提交标题以执行合并者的后缀结尾，例如 `merge: integrate menu bar panel (#12)-opus`。只有作者自己的提交、而且琐碎提交较多时，可以用 **Squash and merge**，标题同样带后缀。PR 里有别的角色的提交（比如契约单合入了三份方案原稿，或 DeepSeek 接手写过）时不能 squash，必须用 merge commit 保留原作者的提交。
- **严禁对 `main` 执行 `git push --force`**，避免破坏 PR 关联记录与其他协作者/Agent 的本地基线。

## 4. AI Agent 协作硬约定

任何在本仓库工作的 AI Agent 均应遵循以下规则：

1. **先切分支再干活**：除非 Owner 已明确决定直接合入 `main`，每张单都先切出以 `-模型名` 结尾的短分支，不要直接 commit 或 push 到 `main`。
2. **署名用模型名后缀**：新写的文档文件名、每条 commit subject、PR 标题和分支名都以 `-模型名` 结尾（只有文档文件名需要后缀，代码不需要）。
3. **保持 `main` 工作区干净**：不要把未提交的草案文件留在 `main` 工作区，及时切到自己的分支保存。
4. **这是公开仓库，私人内容一律不进来**：
   - 严禁使用 `git add -f` 提交会话日志（`*.jsonl`、`*.jsonl.zst`）、本机状态文件、`.env`、签名证书或任何私钥、凭证。
   - 代码、测试、文档、issue 和 PR 里都不写真实的对话内容、对话 ID、`/Users/` 开头的本机路径和私人邮箱。要举例就用编的。
   - 别人发来的日志先脱敏再用，不发给外部模型。
5. **节点文档按需求带齐**：Spec、AC、TDD、HLD、LLD、ADR、API doc、CHANGELOG、README，见[规则 4](docs/00-workflow/agent-workflow.md#规则-4开发节点按需求算)。
6. **只改写自己的分支**：和 `main` 冲突时作者 rebase，之后只能对自己的单分支用 `git push --force-with-lease`；不改写别人的分支，不删除他人未合并的分支。
7. **不审自己写的代码**：审阅方一每次都要，高风险（接口、数据、权限、算法）加审阅方二；写过代码的人不能占审阅位。意见打架由 Claude 裁决，拿不准或是当事方（Claude 自己是作者或审阅方）时交 Owner。
8. **高危操作要 Owner 批**：改库、动防火墙、删数据，必须 Owner 手动批准，任何人顶班时都一样，不能跳过，也不能记为“未执行”。在这个 App 里各指什么，见[协作流程第 7 节](docs/00-workflow/collaboration-process-opus.md#7-合进-main-以后预发验收上线)。
9. **README 中英文两份一起改**，见[规则 5](docs/00-workflow/agent-workflow.md#规则-5readme-中英文两份一起改)。

## 5. GitHub 仓库设置（一次性配置）

从平台层面防止分支变乱：

1. **合并 PR 后自动删除分支**：`Settings → General → Pull Requests`，勾选 **Automatically delete head branches**。它只删远端的 PR 分支，本地分支、没开 PR 的方案草案分支仍要手动删。
2. **保护 `main`**：`Settings → Rules → Rulesets`，目标分支选 Default branch，开启：
   - **Restrict deletions**（禁止删除 `main`）
   - **Block force pushes**（禁止强推 `main`）
   - **Require a pull request before merging**。所有 PR 由同一个账号开，**不要**勾选 Required approvals，审阅以 PR 评论为准
   - **Require status checks to pass**：勾选 CI 的检查项 `repo-hygiene`，以后新增的检查项也加进来
3. **提交不带私人邮箱**：GitHub 账号的 [Emails 设置](https://github.com/settings/emails)里打开 **Keep my email addresses private**，不然在 GitHub 上合并 PR 会把账号的邮箱写进公开的提交记录。
4. **自动审阅**：在 [Codex 设置](https://chatgpt.com/settings/code-review)里选本仓库，打开 **Automatic review**。审什么写在 [AGENTS.md](AGENTS.md) 的 Code Review Rules 里。
5. **高危操作审批**（等有了发布任务以后）：`Settings → Environments`，为发布任务建一个环境，**Required reviewers** 只填 Owner。在那之前，Grok 在 PR 或派活单里写明要做哪些高危操作，Owner 回复批准以后再执行。
6. **标签**：`待补审` 用来标还差审阅方二的 PR，见[协作流程 6.5](docs/00-workflow/collaboration-process-opus.md#65-怎样叫到审阅方)。需求的优先级写在 Issue 标题里（`[需求][P1] …`），不靠标签。

## 6. 云端 CI 与本地验收分工

云端 CI 在 [.github/workflows/ci.yml](.github/workflows/ci.yml)，每次向 `main` 发起 PR、合并到 `main` 以及手动触发（`workflow_dispatch`）时自动运行：

| 检查项 | 运行环境 | 覆盖内容 |
| --- | --- | --- |
| `repo-hygiene` | GitHub Actions（云端） | 运行 `tools/repo/check_private.py`，拦截误提交的会话日志、凭证文件、本机路径和邮箱；运行 `tools/docs/check_docs.py`，检查文档链接、两份 README、流程图文字、PR 和 Issue 模板 |

仓库里还没有代码，所以目前只有这一项。本地跑法：

```bash
pip install pyyaml
python3 tools/repo/check_private.py
python3 tools/docs/check_docs.py
```

协作流程要求的五类自动检查是代码规范、单元测试、契约测试、安全扫描和评测集回归。和现状的对照、还缺哪些，见[协作流程 6.4](docs/00-workflow/collaboration-process-opus.md#64-自动检查对照)。缺的检查补上之前，PR 里写明哪些是在本地跑的。

还没有发布流水线。预发、高危操作审批、Owner 验收、灰度和全量怎么走，见[协作流程第 7 节](docs/00-workflow/collaboration-process-opus.md#7-合进-main-以后预发验收上线)。
