# 在线阅读站点（docsite）

> 本目录放**独立站点**的配置骨架。`docs/` 里的 Markdown 是唯一真源，站点是生成物——**绝不在站点侧直接编辑内容**，否则立刻产生双真源。
> 如果只想在应用内嵌 `/help`，用 `help/` 的方案即可，不需要本目录。

## 〇、两个方案怎么选

| 方案 | 适合 | 依赖 | 产物 |
|------|------|------|------|
| **VitePress** | 项目本身是 Node/Vite 生态，或需要 Vue 组件嵌入文档 | Node 18+ | 静态站点，可部署到 GitHub Pages / 任意静态托管 |
| **MkDocs** | 纯 Python 团队，或已有 Python 工具链 | Python 3.9+ | 静态站点，Material 主题开箱即用 |

两者都只读 `docs/` 下的 Markdown，不复制、不改写。选一个删掉另一个配置文件即可。

## 一、VitePress 落地

1. 在项目根装依赖（已装则跳过）：

   ```bash
   npm i -D vitepress
   ```

2. 把本目录的 `vitepress.config.mts` 复制到项目根的 `docs/.vitepress/config.mts`：

   ```bash
   mkdir -p docs/.vitepress
   cp docsite/vitepress.config.mts docs/.vitepress/config.mts
   ```

3. 在 `package.json` 加脚本：

   ```json
   { "scripts": { "docs:dev": "vitepress dev docs", "docs:build": "vitepress build docs" } }
   ```

4. 本地看：`npm run docs:dev`；产出静态文件：`npm run docs:build`（输出到 `docs/.vitepress/dist/`）。

## 二、MkDocs 落地

1. 装依赖：

   ```bash
   pip install mkdocs mkdocs-material
   ```

2. 把本目录的 `mkdocs.yml` 复制到项目根：

   ```bash
   cp docsite/mkdocs.yml ./mkdocs.yml
   ```

3. 本地看：`mkdocs serve`；产出静态文件：`mkdocs build`（输出到 `site/`）。

## 三、导航怎么维护

站点导航**不要另写一份**：VitePress 配置侧用 `srcDir: '../..'` 直接读 `docs/`，MkDocs 用 `docs_dir: docs`；侧边栏从文档目录自动生成。手工维护第二份目录树是这套体系最典型的双真源事故——文档加了、导航没加，站点上就永远看不到。

若必须手工配导航（例如要对顺序做精调），把导航表写进 `docs/README.md`，站点侧只做读取，不写第二份。

## 四、发布

静态站点产物是**生成物**，不进 `docs/` 的验收范围（verify 只查 Markdown 真源）。发布方式二选一：

- GitHub Pages：Actions 里跑 build 后推 `gh-pages` 分支；
- 自有静态托管：把 `dist/` 或 `site/` 作为部署产物上传。

### 本项目的决定：**不发布独立站点**

| 项 | 结论 |
|---|---|
| 托管平台 | **不托管**——本项目不做 docsite |
| 部署地址 | 无 |
| 触发条件 | —（永不触发） |

**理由**：这套文档的读者只有三种人——我（开发者）、财务（看帮助页）、以及将来的接手者。

- 财务需要的是 `help/` 里的**应用内页面**（已内嵌 `/help` 路由），不需要一个独立的 VitePress 站点；
- 我读 Markdown 用编辑器比用浏览器快，不需要站点；
- 将来的接手者读的是仓库里的 `docs/`，不是某个可能已经挂掉的 Pages 域名。

**维护一个没人访问的站点，代价不是"零"**：CI 多一个 job、依赖多一份 `vitepress`（约 40 MB）、
每次改文档结构都可能让导航构建失败，而这三种成本都要有人付。

> 所以本文件保留在这里**是作为方案说明，不是待办事项**。要用的时候照着 §一/§二 落地即可——
> **模板给的是"如果需要，怎么做"，不是"你应该做"。** 判断不需要时，明确写下"不做 + 为什么"，
> 比留一个 TODO 好——TODO 会在每次审查时被重新读一遍，而"已判断不做"只需读一次。
