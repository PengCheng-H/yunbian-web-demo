// 帮助文档章节目录：顺序即用户业务生命流程
export interface HelpDocMeta { id: string; tag: string; title: string; file: string }
export const HELP_DOCS: HelpDocMeta[] = [
  { id: 'intro', tag: '简介', title: '系统是什么', file: 'intro.md' },
  { id: 'preface', tag: '序章', title: '开始前的前置知识', file: 'preface.md' },
  { id: 'ch01-start', tag: '第1章', title: '开始使用', file: 'ch01-start.md' },
  // TODO: 按项目业务旅程补充章节
]
