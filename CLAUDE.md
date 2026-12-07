# CLAUDE.md

**本文件不是规则本身，是入口指针。** 项目规则全部在 [`AGENTS.md`](./AGENTS.md)。

开工前请读：

1. `AGENTS.md` —— 项目规范、agent 边界、AI 工作流（**唯一真源**）
2. `docs/context.md` —— 当前实现状态快照

其余文档（`docs/WORKFLOW.md`、`docs/versions/`、`docs/design/` 等）**按阶段查**，不要开工时全读。
各文档「何时读」见 `AGENTS.md` §6 文档导航。

> 为什么这里是空的：把 `AGENTS.md` 的内容复制进本文件会产生两份规则，必然漂移。
> 想让本文件与 `AGENTS.md` 合体，可改用软链（`ln -sf AGENTS.md CLAUDE.md`），
> 代价是 Windows / zip 分发包 / 部分 IDE 不跟随软链——所以默认用指针。
