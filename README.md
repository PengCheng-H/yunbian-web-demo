# 订货台 · `eng-doc-system` 涉界面示例

这是一个**凭空虚构的 Web 项目**（一个 B2B 订货台），用来演示 [`eng-doc-system`](https://github.com/PengCheng-H/yunbian/tree/main/skills/eng-doc-system) 在**涉界面项目**上生成并填满的样子。

> **先读这一段再看别处。** 里面的公司、人、订单、发布记录、事故全部是编的，代码也不在这个仓库里。
> 它唯一的用途是回答一个问题：**一份填好的工程文档，到底该写多深？**

## 为什么还要有第二个示例

[yunbian-demo](https://github.com/PengCheng-H/yunbian-demo) 是纯后端形态（`ui=false`），它把「填满」讲透了，但**涉界面项目多出来的那部分它答不了**：视觉方案怎么定、资源目录怎么分层、发布与回滚记录怎么写、上线截图按版本怎么归档。这个仓库补的就是这些。

| 看什么 | 在哪里 |
|--------|--------|
| 发布运维篇（本项目重点） | [`DEPLOYMENT.md`](./DEPLOYMENT.md)、[`docs/cicd/`](./docs/cicd/) |
| 视觉方案与资源目录 | [`docs/design/05-视觉方案.md`](./docs/design/05-视觉方案.md)、[`docs/assets/`](./docs/assets/) |
| 5 个版本的真实演进轨迹 | [`docs/versions/implemented/`](./docs/versions/implemented/)、[`docs/changelog.md`](./docs/changelog.md) |
| 一次 S10-R 周期审查长什么样 | [`docs/audit/2026-12-03-首次.md`](./docs/audit/2026-12-03-首次.md) |
| 两条号段怎么分开计数 | [`docs/versions/registry.md`](./docs/versions/registry.md) §二 |
| 需求怎么编号、怎么验收 | [`docs/prd/`](./docs/prd/) |

## 三个刻意的「不做」

示例的价值有一半在**它拒绝做什么**，所以这几处都写了理由而不是留空：

1. **不发布独立文档站点**（[`docs/docsite/README.md`](./docs/docsite/README.md)）——维护一个没人访问的站点的成本不是零。
2. **`v1.1.0 / v1.3.0 / v1.4.1` 没有截图素材目录**（[`docs/versions/assets/README.md`](./docs/versions/assets/README.md)）——这三版界面零变化，硬凑一张反而误导。
3. **`miniprogram / android / ios` 三个载体目录已实际删除**（[`docs/assets/README.md`](./docs/assets/README.md)）——本项目只交付浏览器前端，空壳目录只会让人以为漏了。

## 怎么验证它没有偷偷腐坏

```bash
python3 <path-to>/eng-doc-system/scripts/verify_doc_system.py .
```

期望输出 **`全部通过 ✓`**、`0 处 TODO`、`0 处占位符`。任何一条不为零，说明有人填的时候偷了工。

## 一条诚实的边界

**填满不等于填对。** 这里的内容是按一个虚构项目自洽地写出来的，换一个项目结论大半不同——尤其那些标着"不适用"的地方，在真有对应场景的项目里恰恰是必填项。**照抄结论是错的，照抄"为什么这么判断"才对。**
