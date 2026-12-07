# 订货台 文档中心

本目录存放 `订货台` 的全部工程文档。文档与代码同仓、同 PR、同 tag；Markdown 是唯一真源，站点与知识库是生成物。

## ⭐ AI 助手必读

**每次会话开工前只读两份**（合计约 3k token，别把下面「按阶段查」的也一起读）：

| 必读 | 内容 |
|------|------|
| [../AGENTS.md](../AGENTS.md) | 项目规范、agent 边界与协作规则、AI 工作流 |
| [context.md](./context.md) | 当前实现状态快照：已完成/待办/关键决策 |

**按阶段查**（不是开工必读，做到对应阶段再读）：

| 文档 | 什么时候读 | 内容 |
|------|-----------|------|
| [WORKFLOW.md](./WORKFLOW.md) | 走完整流水线、或要查某阶段的放行条件时 | 人机协同流水线：S0–S10 + S6.5 提交工序、四道人门禁 + CI、热修旁路、门禁留痕、双闭环；第六节是阶段技能注册表 |
| [WORKFLOW.md §六 阶段技能注册表](./WORKFLOW.md) | 到某阶段该调用哪个 skill、要不要安装时；要定分支拓扑与多环境提升线路时 | 阶段 → skill → `auto` / `suggest` / `manual` → 安装命令的唯一真源；含 `env-promotion` 在 S5 的线路落点；不复制方法论 |
| [versions/README.md](./versions/README.md) | 要发版、或不清楚版本信息该写哪 | 版本目录索引与分工表 |
| [versions/registry.md](./versions/registry.md) | **动手写代码前**（拿号是强制第一步） | **版本号注册表（抢占制）**：动工前先在这里拿号 |

> **为什么不是全部必读**：AGENTS.md 与 context.md 之外的文件都只在特定阶段才用得上，每次会话都整份读会白烧 8k+ token，并且挤掉项目本身的上下文。**不确定该读哪份时，先读 AGENTS.md 的文档导航表。**

### 目录 ↔ 工序对应（按 [WORKFLOW.md](./WORKFLOW.md) 的 S 阶段查文档）

> 目录沿用主题编号，不按 S 编号物理重排（避免破坏历史链接）；下表给出每个工序阶段的产物落点。

| 工序阶段 | 产物目录 / 文件 |
|----------|----------------|
| S0 备忘录 | `note.md` |
| S1 澄清立项 | `context.md`、`blockers.md` |
| S2 PRD | `prd/` |
| S3 设计 | `design/`、`assets/`（设计稿与参考图、`architecture/adr/`） |
| S4 测试设计 | `testing/` |
| S5 计划 | `versions/registry.md`（先占号）+ `versions/planned/` |
| S6–S6.5 编码与提交 | 代码仓 + `AGENTS.md` + S6.5 commit/tag/push |
| S7 测试验收 | `audit/` |
| S8 部署 | `cicd/` + `DEPLOYMENT.md`（人工确认） |
| S9 归档 | `versions/implemented/`、`changelog.md`、`help/`、`versions/assets/`（上线截图） |
| S10 回流复盘 | `blockers.md`、`AGENTS.md` 反例节、`audit/` |

## 文档导航

| 目录 | 内容 |
|------|------|
| [prd/](./prd/) | 产品需求文档（要做什么） |
| [design/](./design/) | 技术设计与专题方案（怎么做） |
| [architecture/](./architecture/) | 架构与 ADR（关键取舍） |
| [testing/](./testing/) | 测试策略与分层 |
| [audit/](./audit/) | **跨版本审查体系**：审查基线（三档深度 + 触角）、审查台账（触发判据 + 锚点）、报告模板、历次报告 |
| [config/](./config/) | 配置清单、多环境差异、开关 |
| [cicd/](./cicd/) | 流水线、发布与回滚 |
| [help/](./help/) | 内嵌帮助手册源（用户怎么用） |
| [docsite/](./docsite/) | 在线阅读站点配置（VitePress / MkDocs，站点只读本目录真源） |
| [versions/](./versions/) | 版本中心（已实现/规划/归档） |
| [assets/](./assets/) | 视觉与设计资源（设计稿 / 参考图 / UI Demo / 切图 / 图标 / 字体 / 样机） |
| [adoption/00-接入盘点.md](./adoption/00-接入盘点.md) | 存量接入盘点（每个既有文档的去向都记在这里） |
| [blockers.md](./blockers.md) | 人工阻塞事项唯一权威清单 |
| [note.md](./note.md) | 未实现/待决/暂缓备忘录 |
| [changelog.md](./changelog.md) | 变更日志（最近 40 版） |
| [optimizations.md](./optimizations.md) | 优化/技术债 backlog |

## 阅读建议

1. **建立上下文**：先读 context.md + AGENTS.md，再按需查 versions/。
2. **产品/运营**：从 prd/README.md 开始。
3. **开发**：context.md → versions/implemented/（已实现功能）→ design/。
4. **规划**：note.md + versions/planned/ + design/版本路线图。
5. **测试**：PRD 各模块验收标准 + testing/。

## 维护铁律

1. 同一信息只写一处（见 versions/README.md 第〇节分工表），其余放链接。
2. 功能落地时按 AGENTS.md §8.1 DoD 同步对应文档并打 tag。
3. 用户可见变更须同步更新 help/；帮助讲"怎么用"，版本中心讲"改了什么"。
