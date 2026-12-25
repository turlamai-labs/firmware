# 嵌入式软件是怎么立起来的

> 沿一台 ECU 上电后的顺序，从复位向量讲到面向服务的架构，把嵌入式的技术栈一层层叠起来。

一本面向汽车电子工程师的嵌入式入门书。读者写过 MCU 代码、看得懂原理图，却在 ARM、启动文件、链接脚本、RTOS、CAN、诊断、FBL、AUTOSAR 这些名词之间找不到连接线。本书从「对软件来说一颗芯片就是一张地址表」讲起，经复位向量、C 启动代码、链接脚本、裸机与 RTOS、驱动与板级总线、CAN 与 LIN、UDS、TCP/IP、FBL 与安全启动，到 AUTOSAR 的分层与启动主线、功能安全与信息安全，最后从单台 ECU 走到整车的面向服务架构。每一层只依赖前面讲过的层；全书围绕同一台虚构的车规 ECU 展开，每个名词都在它上电后的某个步骤里被迫出现。

## 结构

| 部 | 章节 | 主题 |
|---|---|---|
| 序章 | 00 | 导论与阅读地图：技术栈为什么串不起来 |
| 第一部：芯片与启动 | 第 1-5 章 | 地址表与寄存器 / 复位向量与异常模型 / C 程序进入 main 之前 / 链接脚本与 Flash 分区 / 裸机主循环与看门狗 |
| 第二部：RTOS 与驱动 | 第 6-9 章 | 上下文切换与调度 / 中断与驱动的分层 / UART、I2C、SPI / Flash、Fee 与 NvM |
| 第三部：通信、诊断与刷写 | 第 10-14 章 | CAN 与 LIN / UDS 诊断 / 以太网、lwIP 与 Socket / FBL 与刷写 / 安全启动与安全刷新 |
| 第四部：AUTOSAR | 第 15-17 章 | 分层、配置与契约 / OS、EcuM、BswM、ComM 的启动接力 / 功能安全与信息安全落到代码 |
| 第五部：从 ECU 到整车 | 第 18-20 章 | SOA 与 SOME/IP / SoC、Hypervisor 与 Adaptive AUTOSAR / 两条时间线贯通全书 |
| 附录 | A-B | 术语表（按层排列，标注章节）/ 嵌入式技术栈自查清单 |

附录 B 的二十五个自查问题覆盖全书五部分，可以单独抽出来检验自己能否把任意一个新技术名词放回它所在的层。

## 本地构建与预览

使用 Racket 9.3 完整发行版。按[构建指南](pollen-pilot/README.md)安装固定版本的 Folio，再到书籍仓运行：

```sh
raco folio build
raco folio check
python3 -m http.server 8765 --directory dist
```

访问 `http://localhost:8765/`。Pollen 生成纯静态多页书站，章节地址为 `ch/<文件名>.html`。

## 部署

GitHub Actions 从默认分支验证并发布 `dist/` 到 GitHub Pages，自定义域名为 `firmware.jrtx.site`。Folio 版本按完整提交号固定在 [book-validation.yml](.github/workflows/book-validation.yml) 中。

## 设计契约

参见[阅读设计与验收清单](design/DESIGN.md)。阅读器和排版随固定版本的 Folio 一起更新。

## 写作规范

- 叙事教学体：每章开头的引用块写明读完能回答什么问题；正文从贯穿全书的那台 ECU 遇到的一个具体问题出发，先给代码或数据，再讲原理；章末一句话过渡到下一章。
- 按上电顺序组织：每一层只依赖前面已经讲过的层，引入新名词时先说它解决的是下面哪一层留下的问题。
- 首次引入核心术语时给出标准中文、英文名称和常用缩写；定义与机制先于类比。
- 不回避必要的代码、寄存器、协议字段和计算；代码以 Cortex-M 和 GCC 为主，偶尔对照 IAR、TASKING 的写法，不依赖任何一款具体芯片，并明确标注它是示意代码还是经过实机验证的代码。
- 区分原理、具体实现（FreeRTOS、lwIP、各厂商 AUTOSAR 方案）与具体芯片；参数给典型区间并说明适用边界。
- 排版遵循 tlai-note 共享创作规范（盘古之白、段落长度、加粗上限等）；交付前运行 `racket ~/Sync/ZCode/skills/tlai-note/scripts/lint.rkt --mode=format chapters/` 全量检查，章节首行的 `#` 标题是书稿格式要求，不在该规则的适用范围内。
- 源文件为 `chapters/*.md`，首行 `# 第 N 章 标题`（序章与附录用 `# 序章 …`、`# 附录 A …`），次行 blockquote 为章节摘要，文件名数字前缀定序；改内容只改 md，再运行 Folio 出版流程。

## 状态

- 2026-12-25 立项：完成定位、全书目录与 20 章正文初稿及两个附录；接入 Folio 出版流程与 Pages 部署。
- 正文初稿由作者多年 MCAL、BSW 与雷达固件的工程积累整理而成，尚未逐章技术审校；代码示例为示意代码，未在具体芯片上逐条实机验证。
- 自定义域名 `firmware.jrtx.site`（CNAME 指向 `turlamai.github.io`），DNS 由作者配置后生效。
