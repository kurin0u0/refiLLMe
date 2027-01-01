# 文档目录

文档按开发流程环节分文件夹，编号即阅读顺序。每个环节先读“规范 / 定稿”，再按需看提案与评审。

| 文件夹 | 环节 | 放什么 |
| --- | --- | --- |
| [00-workflow](00-workflow/) | 协作流程 | 角色分工、每张单的流程、发布审批，Agent 分支、提交、PR 规则 |
| [01-requirements](01-requirements/) | 需求与规划 | PRD、User Story 和验收标准；数据报告放 `data-reports/` |
| [02-design](02-design/) | 方案设计 | 各方向的设计提案、合成方案与设计稿；按 `frontend/`、`backend/` 等方向分 |
| `03-specs` | 规范与契约 | 已定稿、可据以实现和验收的规范；按 `frontend/`、`api/`、`data/` 分 |
| `04-reviews` | 评审 | 代码与方案的同行评审记录 |
| `05-delivery` | 开发、交付与部署 | 本地开发、CI/CD、发布要求；发布报告放 `releases/` |
| `06-post-launch` | 上线后 | 上线后的数据分析和复盘 |
| [images](images/) | — | 两份 README 用的图 |

没有链接的文件夹还没建，写第一份文档时再建。

## 00 协作流程

- [多 Agent 协作流程 v2（Opus）](00-workflow/collaboration-process-opus.md)：角色泳道、什么时候找 Owner、需求到上线后的六个阶段、每张单的合并闭环；原图 [collaboration-flow.webp](00-workflow/collaboration-flow.webp)
- [Agent 分支、提交与文档命名规则](00-workflow/agent-workflow.md)，包括 README 两份一起改的规则
- 需求、数据需求单、派活单用 GitHub Issue 模板，PR 用 [PR 模板](../.github/pull_request_template.md)

## 01 需求与规划

- [PRD（Opus）](01-requirements/prd-opus.md)：目标、不做的事、12 个 User Story 和 62 条验收标准、12 月 23 日的实测结果、开发顺序、同类工具
- [每周额度和邮件提醒：需求文档（Opus）](01-requirements/weekly-quota-alerts-prd-opus.md)：面板里显示三家的周额度，用到设定的比例时发通知和 Gmail 邮件；US-13 到 US-15，三家能从哪里读、Gmail 的几种发法。Owner 2027-01-01 定稿，排 P1
- [Antigravity 自动继续：摸底报告（Neon）](01-requirements/data-reports/antigravity-probe-neon.md)：桌面版 2.43.1 对 #15 方案第 3、4、9 节的 17 项实测结果（hook 字段、忙时/停止/归档发送、`--model` 与沙箱权限对照）

## 02 方案设计

- [Codex 自动继续：技术方案（Opus）](02-design/backend/codex-auto-continue-proposal-opus.md)：结构、一次中断从头到尾、怎么保证不重复发、分几张单
- [Antigravity 自动继续：合成方案（Opus）](02-design/backend/antigravity-auto-continue-final-opus.md)：结构、怎么保证不重复发、三份方案逐条对比、分几张单。Owner 12 月 24 日拍板
  - 合成自三份，互不看写的，留作背景：[技术方案（Opus）](02-design/backend/antigravity-auto-continue-proposal-opus.md)、[独立方案（Neon）](02-design/backend/antigravity-auto-continue-proposal-neon.md)、[可行性和工作量（Astra）](02-design/backend/antigravity-auto-continue-feasibility-astra.md)
- [续杯茶屋：面板改版（Opus）](02-design/frontend/tea-house-panel-opus.md)：三位角色、什么状态什么表情、杯子的水位、图片的许可

## Codex 自动继续（节点 `codex-auto-continue`）

- [Spec](codex-auto-continue/spec-opus.md)：范围、比 PRD 更严的两处、目录和负责人
- [验收表](codex-auto-continue/ac-opus.md)、[测试清单](codex-auto-continue/tdd-opus.md)
- [概要设计](codex-auto-continue/hld-opus.md)、[详细设计](codex-auto-continue/lld-opus.md)、[接口说明](codex-auto-continue/api-opus.md)
- 技术决策：[0001 Swift Package，一个进程](adr/0001-swift-package-single-process-opus.md)、[0002 用 `root_turn_id` 认一次中断](adr/0002-root-turn-identity-opus.md)、[0003 宁可少发一条，不多发一条](adr/0003-at-most-once-send-opus.md)

## 每周额度和邮件提醒（节点 `weekly-quota-alerts`）

- [Spec](weekly-quota-alerts/spec-opus.md)：需求阶段的草稿，范围、三家各做到哪、数据和接口要动什么、风险等级、目录和负责人
- [验收表](weekly-quota-alerts/ac-opus.md)
- 测试清单、概要设计、详细设计、接口说明和技术决策在方案拍板后的契约单里建

## 新文档放哪里

节点文档按[规则 4](00-workflow/agent-workflow.md#规则-4开发节点按需求算) 放在 `docs/<node>/`，技术决策统一放在 `docs/adr/`。各阶段产出放哪里见[协作流程第 10 节](00-workflow/collaboration-process-opus.md#10-产出放哪里)，其他材料按下列步骤归档。

1. 先判断环节：数据报告放 `01-requirements/data-reports/`；三份方案、合成方案和设计稿放 `02-design/<方向>/`；定稿、可验收的放 `03-specs/<方向>/`；评审记录放 `04-reviews/`；发布报告放 `05-delivery/releases/`；上线后的分析和复盘放 `06-post-launch/`。
2. 文件名保留模型后缀（`-opus`、`-neon`、`-astra`），见 [Agent 规则](00-workflow/agent-workflow.md)。
3. 新增或移动文档时同步更新本页，并检查相对链接。
