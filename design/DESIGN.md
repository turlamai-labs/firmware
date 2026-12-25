# 嵌入式软件是怎么立起来的 · 阅读设计

本书以正式出版质量为目标；[编辑纪律](../AGENTS.md) 是页面取舍的上位约束。

书站采用 [Folio 的静读设计](https://github.com/turlamai-labs/folio/blob/main/design/DESIGN.md)：暖纸底、克制强调色、三栏断点布局、Ctrl/⌘+K 搜索、章末勘误入口。首页只放书名、作者、简介和按六部分折叠的正式目录。

按[构建指南](../pollen-pilot/README.md)运行预览。用 1440、900 和 390 px 检查桌面、平板和手机；用第 4 章的链接脚本代码块和附录 A 的术语表复核代码块、表格在窄屏下的可读性。

## 目录结构

首页目录使用 Folio 的 `grouped-directory`，分组定义在 [directory.rktd](../pollen-pilot/directory.rktd)：序章单独一组，六部分各一组，附录一组；40 个内容页各出现一次。章节地址为 `ch/<源文件名>.html`，发布后不再变更。

## 插图

全书 54 张 SVG 位于 `assets/`，由章节以 `../assets/<名称>.svg` 引用，替代文字以「配图：」开头说明图的内容。图为手写 SVG，宽 650、带 viewBox，在窄屏下按容器宽度缩放；深色模式下以浅色底色块保证可读。

## 本书验收清单

- 全部源文件通过 `racket ~/Sync/ZCode/skills/tlai-note/scripts/lint.rkt --mode=format chapters/`（章节首行 `#` 标题除外）。
- `raco folio build && raco folio check` 成功：40 个内容页、首页分组目录与 directory.rktd 一致、所有插图与本地链接可解析、表格全部渲染。
- CI 以固定 Chromium 检查 390/900/1440 px 三档布局、双主题截图、键盘展开目录与全书搜索。
- 每章开头的 blockquote 写明读完能回答的问题；章末过渡指向的「下一章」与实际章序一致；正文中的「第 N 章」引用与章号一致。
- 附录 A 的每个术语标注正确章号；附录 C 的每个问题标注正确章号。
- 区分示意代码与实机验证；未验证的内容不得写成实测结论。
