// VitePress 配置骨架：放在 <项目根>/docs/.vitepress/config.mts
// 真源是 docs/ 下的 Markdown；本文件只负责导航与站点外壳，不承载正文。
import { defineConfig } from 'vitepress'

export default defineConfig({
  lang: 'zh-CN',
  title: '订货台 文档',
  description: '订货台 工程文档体系',
  // 文档根目录设为 config 文件的上两级（即 docs/），站点只读真源
  srcDir: '../..',
  ignoreDeadLinks: 'localhostLinks',
  themeConfig: {
    nav: [
      { text: '首页', link: '/' },
      { text: '文档导航', link: '/README' },
      { text: '工序地图', link: '/WORKFLOW' },
    ],
    sidebar: [
      {
        text: '开始',
        items: [
          { text: '文档导航', link: '/README' },
          { text: '当前状态', link: '/context' },
          { text: '工序地图', link: '/WORKFLOW' },
        ],
      },
      {
        text: '需求与设计',
        items: [
          { text: '产品需求', link: '/prd/' },
          { text: '技术设计', link: '/design/' },
          { text: '架构与 ADR', link: '/architecture/' },
        ],
      },
      {
        text: '交付与维护',
        items: [
          { text: '测试', link: '/testing/' },
          { text: '版本中心', link: '/versions/' },
          { text: '变更日志', link: '/changelog' },
        ],
      },
    ],
    search: { provider: 'local' },
    outline: [2, 3],
    lastUpdated: true,
  },
})
