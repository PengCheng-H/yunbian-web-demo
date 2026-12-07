# 帮助手册源目录（内嵌 `/help`）

面向终端用户，讲"怎么用"，按用户真实业务生命流程排序。

## 文件

- `config.ts`：章节元数据 `{ id, tag, title, file }`，id 用于 `/help?doc=` 定位。
- [intro.md](./intro.md)：开篇章节（这个产品是什么、从哪开始）。
- [appendix.md](./appendix.md)：FAQ 与故障自查。
- `NN-*.md`：其余章节正文，场景化标题，步骤 + 截图（截图放应用 `public/help-assets/`）+ FAQ。

## 接入（应用侧）

```ts
const rawModules = import.meta.glob('./docs/*.md', { query: '?raw', import: 'default', eager: true })
const md = new MarkdownIt({ html: true, linkify: true })
// 渲染 md.render(raw) 到 v-html；给 table 加 class 以便全局样式命中
```

## 同步规则

凡用户可见的新功能/交互变更，版本落地时同步更新对应章节；纯内部实现/性能/部署类无需改。帮助讲"怎么用"，版本中心讲"改了什么"，互不复制原文。
