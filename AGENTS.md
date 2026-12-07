# AGENTS.md — 订货台 AI 编程助手指南

> 供 AI 编程助手读取。**每次会话开工前只读两份**：本文件 + `docs/context.md`。
> 其余文档（`WORKFLOW.md`、`versions/`、`design/` 等）**按阶段查**，不要开工时全读——把上下文留给任务本身。
> 不确定该读哪份时，查 §6 文档导航。

## 0. 部署与变更管控（最高优先级，人机同规）

> ⚠️ 本节是所有线上行为的第一约束，优先级高于任何自动化默认逻辑与历史习惯。完整规则见 `DEPLOYMENT.md`。

**总原则：本地开发自由，线上变更一律人工当次确认。一次确认只对一次「环境 + 版本」有效。**

### 边界清单

| 动作 | 默认 | 何时允许 |
|------|------|---------|
| 部署构建 / rsync·scp 上传 | ❌ 禁止 | 人工确认本次发布后 |
| 服务 stop/start（禁止热替换） | ❌ 禁止 | 发布窗口内且人工确认 |
| 发布/回滚脚本 | ❌ 禁止 | 人工确认 + 脚本闸门输入 |
| ssh 登录（含只读） | ❌ 禁止 | 人工确认后，仅只读命令 |
| 服务器配置 / crontab / 证书 | ❌ 禁止 | 人工确认，改前备份、改后验证 |
| 服务器 DB 写入 / 数据同步 | ❌ 禁止 | 人工确认（高危需双人复核 + 快照） |
| 本地代码改动 / 本地 DB / git push | ✅ 自由 | 本地 DB 不得与服务器同步 |

**AI 行为协议（强制）**：

1. **不主动部署**：出现"部署/上线/发布/同步/上传"时，只输出变更单（环境、版本、内容、影响面、回滚点、停服时长、验证方式），然后**停住等人工确认**。
2. **确认话术必须精确**：`确认部署 prod vX.Y.Z` / `确认回滚 prod`。"看着办""上次那样"不算确认。
3. **不得绕过闸门**：禁止环境变量确认、`yes |`、后台任务、内联 rsync 跳过脚本确认。
4. **不碰真实凭证**：不读取、不打印、不上传私钥与 `.env.production`。
5. **误操作即上报**：立即停止、保留现场、按手册回滚并告知人工，不得隐瞒。

## 1. 项目概述

订货台：给签约经销商用的**批量订货管理台**。订货员在 PC 上录入几十行 SKU 的订单，财务在对账页核对、导出、打印。
**不支持手机下单**（理由见 `docs/design/05-视觉方案.md` §5）。

| 项 | 内容 |
|---|---|
| 技术栈 | React 18 + TypeScript / Node 20 + Fastify / PostgreSQL 16 / Redis 7 |
| 单仓结构 | `web/`、`server/`、`shared/`（契约与金额计算，**两端共享**）、`e2e/` |
| 生产地址 | `https://order.example.com`（内网白名单） |
| 当前版本 | v1.4.0（见 `docs/versions/registry.md`） |
| 部署形态 | 单实例 + 本地 Redis 会话，**故发布需停服**，见 `docs/cicd/02` §3.1 |

## 2. 仓库结构
```
web/src/
  features/orders/      订单列表、详情、录入（按业务域切，不按类型切）
  features/reconcile/   对账报表（含 ECharts 主题消费）
  features/auth/
  components/           跨域复用组件（按钮、表格、弹层）
  theme/tokens.css      设计令牌唯一实现，色值只在这里出现
  theme/echarts-*.ts    ECharts 主题，只在这里改图表配色
server/src/
  order/                含 state-machine.ts（状态迁移唯一真源）
  payment/              含回调幂等处理
  inventory/
shared/
  contract/             OpenAPI schema + 由它生成的 TS 类型（**手改无效，改 schema**）
  money/                金额计算（独立覆盖率门限 95%）
```

**三条容易被破坏的结构约定**：

1. `shared/` 里**不许 import 任何端专属依赖**——它被前后端同时编译，引入 `fs` 或 `window` 会让另一端构建失败。
2. `features/` 之间**不许互相 import**，共享的东西上提到 `components/`。跨域引用是腐化最快的路径。
3. `web/src/theme/tokens.css` 是色值唯一出处。页面里出现 `#xxxxxx` 一律算缺陷，见 D5。

## 3. 关键约定

| 约定 | 规则 | 违反了会怎样 |
|---|---|---|
| 前后端契约 | 只改 `shared/contract/*.yaml`，TS 类型由 `npm run gen:types` 生成。**禁止手改生成物** | 下次生成被覆盖，且两端字段悄悄不一致 |
| 金额 | 一律用整数「分」运算，`shared/money` 统一四舍五入。**禁止浮点乘除** | `0.1+0.2` 类误差累积到对账差额 |
| 时间 | 服务端存 UTC，前端按用户时区显示。**禁止在服务端做本地时区格式化** | 跨时区用户看到差一天的日期 |
| 数据来源 | 生产数据只读拉取，**不得**同步到本地库 | 本地改动污染生产是最高危事故 |
| 第三方 Mock | 短信、支付在 dev/test 为 Mock；**prod 必须真实**，且有启动自检 | 上了生产但功能不工作，见 `docs/config/01` §二 |
| 状态流转 | 只能走 `state-machine.ts` 定义的白名单迁移 | 出现「已取消→已发货」这类不可逆脏数据 |

## 4. 开发命令

```bash
npm ci                      # 安装（不用 npm install，会改 lockfile）
npm run dev                 # 同起前后端；前端 5173，后端 3000
npm run verify:local        # 提交前必跑：lint + 类型 + 单元测试
npm run test:integration    # 需本地 PG/Redis（docker compose up -d）
npm run test:e2e            # 全量 6 分 40 秒，PR 由 CI 跑，本地非必要不跑
npm run gen:types           # 改过 contract 后必跑
npm run smoke -- --env=test # 冒烟
```

> **`verify:local` 是提交前的最低门槛**，等价于 CI 的 lint + test-unit。
> 绕过它只是把红灯挪到 PR 里，不会消失。

## 5. 编码规范

**通用**：TypeScript `strict: true`，不用 `any`（不得已用 `unknown` + 收窄）；
ESLint + Prettier 由 CI 卡，本地可 `--fix`。

**后端**：
- 每个路由**必须**声明入参 schema，由 schema 校验而非手写 if。手写校验迟早和契约漂移。
- 数据库访问只经仓储层（`*/repo.ts`），路由里**不许**出现 SQL。
- 事务边界写在 service 层，一个业务动作一个事务；**禁止嵌套事务**。
- 外部调用（支付、短信）必须有超时 + 重试上限 + 幂等键。

**前端**：
- 状态分三类，别混：服务端数据走 TanStack Query（不塞进 Redux）；表单走 react-hook-form；UI 局部状态用 `useState`。
- 样式只用 CSS Modules + `var(--token)`。**禁止**内联色值、`!important`、`z-index` 硬编码。
- 表格列必须标 P0/P1/P2 优先级（见 `docs/design/05` §5），否则响应式退化无依据。
- 提交按钮必须防重复点击（提交中禁用 + 请求去重），**并保证 loading 不改变尺寸**。

**金额相关改动**（额外的硬要求）：
- 动了 `shared/money/` 或折扣/税/分摊逻辑，**必须**同时补单元测试覆盖边界（0、负数、极大值、舍入半值）。
- 这类改动的 PR 描述里要写「改动前后的一个具体算例」，不接受"逻辑等价"。

## 6. 文档导航

> 下表是**路由表**，不是阅读清单。开工只读本文件 + `context.md`，其余按「何时读」列到点再读。

| 文档 | 何时读 |
|------|--------|
| `DEPLOYMENT.md` | ⚠️ 任何涉及线上/服务器的动作前**必读** |
| `docs/blockers.md` | ⚠️ 涉及发布/第三方/通知/i18n 前必读 |
| **`docs/versions/registry.md`** | ⚠️ **动手写代码前必读**——★ **唯一仲裁点**：先拿号，拿不到不许动手 |
| `docs/design/` | ⚠️ 涉及数据/接口/架构变更前必读 |
| `docs/context.md` | **每次会话开工必读**（已含在开头两份里） |
| `docs/WORKFLOW.md` · `docs/versions/README.md` | 走完整流水线 / 要发版、查某阶段放行条件时 |
| `docs/prd/` · `docs/architecture/` | 澄清需求、写验收标准 / 改动触及模块边界时 |
| `docs/testing/` · `docs/cicd/` · `docs/config/` | 写用例 / 改流水线、发布回滚 / 涉及环境变量与开关时 |
| `docs/help/` · `docs/changelog.md` | 用户可见功能变更 / A-B 级改动归档时 |
| `docs/adoption/00-接入盘点.md` | 存量项目接入阶段（接完即冻结） |

## 7. 有意偏离设计文档

| 偏离项 | 原设计 | 实际实现 | 原因 |
|--------|--------|----------|------|
| 支付收银台 | 设计稿含我方风格的自建收银页 | 跳转第三方托管页 + 二次确认弹窗 | 托管页免 PCI 合规成本；代价是收银页不可控，故 `05-视觉方案.md` §1 声明不覆盖 |
| 暗色模式 | 初版设计含暗色稿 | **不做** | 见 `docs/design/05` §2.1「深色模式：本期不做」三条代价 |
| 对账双 Y 轴 | 初版报表用双 Y 轴叠金额与单量 | 改为上下两图共享 X 轴 | 双 Y 轴可让任意两条线"看起来相关"，是论证工具的根本缺陷 |
| `<768` 响应式 | 初版设计为单列卡片化 | 降为只读模式 | 手机批量录 SKU 本身是错误交互，做了也没人用，还占测试成本 |
| 视觉回归测试 | 计划接 Chromatic | 不做，改人工 G7 走查 | 中文换行导致截图比对误报率高，维护成本超收益 |

> 这张表的用处：下一个人看到「设计稿有暗色稿但代码没有」，不必再问"是不是漏了"。
> 没有它，每个偏离都会重新讨论一次，最后被"顺手补上"——而补上的方式通常是错的。

## 8. AI 助手工作流建议

1. **读上下文**：只读 AGENTS.md + `docs/context.md`。其余按阶段查，不开工时全读。
2. **查设计**：涉及数据/接口变更先读对应 design 文档。
3. **先占版本号**（要产出新版本时）：`./scripts/version-claim.sh claim vX.Y.Z --topic "主题"`，登记进 `docs/versions/registry.md` 并推到远端。**没占到号不要开工**——详见 §8.2。
4. **改代码**：遵循第 5 节规范。
5. **验证**：按 §8.1 改动级别选测试范围，非全量不跑全量测试。
6. **更新文档**：按 §8.1 变更同步清单逐项核对。
7. **落地并打 tag**：**commit → `./scripts/version-claim.sh land vX.Y.Z` → tag → push**。tag 号必须是第 3 步占到的那个。
   **land 必须在 commit 之后、tag 之前**——它把当前 HEAD 记进「tag 提交」列；顺序反了，记下的是改动**之前**的提交，事后反查"这次发版对应哪段代码"会指错。已打了 tag 才发现反了：`land vX.Y.Z --at vX.Y.Z` 改到 tag 实际指向的提交。

### 8.1 变更同步清单（DoD——代码完成 ≠ 任务完成）

| 级别 | 适用场景 | 测试范围 | 文档更新 | tag |
|------|---------|---------|---------|-----|
| A（全量） | 新功能/新接口/表结构/跨层 | 全量 + 冒烟 | changelog + context + 设计 + 帮助 + 知识库 | ✅ patch 递增 |
| B（标准） | 小功能/UI 优化/单端 | 改动端 + 类型检查 | changelog + context | ✅ patch 递增 |
| C（轻量） | 样式/文案/label/小 bug | HMR 验证 | 仅 context（约定变更时）+ 时间线一行 | ✅ patch 递增 |

不适用项须在回复中说明原因，不允许静默跳过。

### 8.2 tag 命名规则与版本号抢占

- 含代码改动走 `vX.Y.Z`（patch 递增，每次独立改动必打）；纯文档/治理走 `docs-vX.Y.Z`，独立号段；用过号**永久不复用**。
- 大功能 `vX.Y.0` 仅在实际功能新增/架构变更时递增。
- **版本号必须先占后用**，`docs/versions/registry.md` 是唯一仲裁点：

```bash
./scripts/version-claim.sh next                       # 只看下一个可用号
./scripts/version-claim.sh claim vX.Y.Z --topic "主题" # 占号（推到远端才算占到）
./scripts/version-claim.sh claim vX.Y.Z --if-free --topic "…"  # 被占自动顺延
./scripts/version-claim.sh land vX.Y.Z                # 落地（记当前 HEAD，须在 commit 后）
./scripts/version-claim.sh land vX.Y.Z --at vX.Y.Z    # 已先打 tag：登记改到 tag 指向的提交
./scripts/version-claim.sh release vX.Y.Z             # 弃号（号仍永久作废）
./scripts/version-claim.sh check                      # 注册表 vs 真实 tag 体检
./scripts/version-claim.sh worktree vX.Y.Z            # 建 ../<项目>-vX.Y.Z，分支 ver/vX.Y.Z
```

**三条硬规则（并行时缺一条就出事）**：

1. **先占号再动工。** 撞了要到提交阶段才发现，返工代价最大。
2. **占号必须推到远端。** 只改本地 `registry.md` 别人看不见，等于没占。
3. **不要 `git add -A`。** 共用工作区会卷进别人改到一半的文件，**diff 里还看不出来**。按路径显式添加，提交前 `git status --short` 逐条确认。

> worktree 隔离工作区与索引，但**不隔离 `refs`**（一个 worktree 建的 tag 另一个立刻可见），
> 所以它**解决不了抢号**；`.env`/`node_modules` 也不随 worktree 复制，建完第一件事是补环境。
> 详细理由、TTL 与弃号、CI `concurrency` 的并列防守见 [`docs/versions/registry.md`](docs/versions/registry.md)。与本文冲突以本文为准。
