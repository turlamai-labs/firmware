# 第 44 章 自适应 AUTOSAR——跑在 SoC 上的平台

> Classic AUTOSAR 把软件组件编译进一个映像，连接在编译时定死。本章说明自适应 AUTOSAR（Adaptive AUTOSAR）为什么把执行单元换成进程、执行管理与状态管理怎样按清单启动应用、自适应平台接口的通信层怎样与 SOME/IP 对接、持久化与平台健康管理各做什么，以及 Classic 与 Adaptive 怎样分工、什么时候选哪个。

第 31 到 43 章讲了 SoC 这一侧：启动链、内存、进程、系统调用、驱动、用户态程序、多核、调试、电源、存储和分区，域控制器的两颗芯片在最后。Classic AUTOSAR 跑在安全 MCU 上，第 24 到 28 章已经讲过；跑在 SoC 上的那一层平台叫自适应 AUTOSAR（Adaptive AUTOSAR），本章讨论它。

## 一、为什么需要另一种 AUTOSAR

Classic AUTOSAR 的前提是「一切在设计时确定」：有哪些软件组件、谁连谁、运行在哪个任务、多长的周期，全部写在 ARXML 里，编译进映像。这对 MCU 上的控制功能是优点：确定、可分析、可认证。

高算力平台上的软件不是这样。一个泊车应用今天用供应商 A 的感知算法，明天换成供应商 B 的；一个座舱应用要在不重启整颗 SoC 的情况下更新；一个功能需要同时用到另一个 ECU 上的服务，而那个服务在运行时才知道在哪里。这些要求 Classic 的静态配置满足不了。

Adaptive AUTOSAR 的回答是：把执行单元从「任务里的函数」换成「进程」，把配置从「编译时的 ARXML」换成「运行时读取的清单」，把通信从「RTE 生成的静态连接」换成「运行时绑定的服务」。它与 Classic 的关系是互补，不是替代：MCU 上跑 Classic，SoC 上跑 Adaptive，两者通过以太网上的 SOME/IP 服务互相调用。

## 二、平台的结构

Adaptive AUTOSAR 建立在 POSIX 兼容的操作系统上（Linux、QNX、PikeOS）。它的规范分两层：

- 自适应平台基础（Adaptive Platform Foundation）：执行管理、状态管理、通信、持久化、健康管理、时间同步、加密、日志等平台服务
- 自适应平台接口（Adaptive Platform Interfaces）：对标准化协议的接口，例如 SOME/IP、DDS、诊断（DoIP 与 UDS on IP）、更新与配置管理

![配图：Adaptive AUTOSAR 的三层结构与 ARA](../assets/ap-three-layer-ara.svg)

应用用 C++ 编写，通过自适应平台接口（Adaptive AUTOSAR Runtime for Adaptive，ARA）调用平台服务。平台本身是一组守护进程和库，启动时由执行管理拉起。

## 三、执行管理：按清单启动进程

执行管理（Execution Management，EM）是 Adaptive 平台的核心。每个应用以「可执行文件加清单（Manifest）」的形式交付。清单声明：它提供哪些服务实例、需要哪些服务实例、启动参数、资源需求、所属的功能组、启动顺序的依赖。

EM 启动时读取所有清单，构建一张依赖图，按依赖顺序拉起进程。一个应用需要的服务还没就绪，EM 就先启动提供者，再启动消费者。进程启动后向 EM 报告「已就绪」，EM 再允许依赖它的进程启动。

进程崩溃由平台健康管理（Platform Health Management，PHM）处理：PHM 收集进程的心跳与退出状态，按配置决定重启、降级还是报告给状态管理。重启次数超过阈值，PHM 把故障上报，状态管理决定整个机器要不要降级运行。

## 四、状态管理：功能组与机器状态

Classic 的 EcuM 管理「一台 ECU 的状态」，Adaptive 的状态管理（State Management，SM）管理的是「功能组的状态」。一个功能组（Function Group）是一组互相排斥的功能状态，例如「驾驶模式」功能组有「待机、正常、运动」三个状态。应用在清单里声明自己属于哪个功能组、在哪个状态下运行；状态管理切换功能组的状态，执行管理就按新的状态启停进程。

机器状态（Machine State）是功能组的一种，它表示整个 SoC 的运行模式，例如启动、运行、关机。OTA 时更新与配置管理（Update and Configuration Management，UCM）请求切换到「更新」状态，状态管理让不相关的应用退出，UCM 完成更新后再切回运行状态。

## 五、通信：代理与骨架

Adaptive 的通信管理在应用侧呈现为代理（Proxy，消费者）和骨架（Skeleton，提供者），由工具从服务接口定义生成。代理的方法调用是异步的，返回一个 future；骨架注册处理函数。服务发现和绑定在运行时完成，可以在进程启动后动态连接。线格式用 SOME/IP（第 30 章），也可以选 DDS。

与 Classic 的 RTE 相比，Adaptive 的通信没有生成「把端口连到端口」的代码，连接关系在运行时由服务发现决定。代价是通信的延迟比 Classic 的直接函数调用高得多，所以 Adaptive 上的应用不会用它做微秒级的控制回路，而是做毫秒级以上的服务交互。

## 六、持久化与健康管理

持久化（Persistency）给应用提供键值存储，应用可以把需要在重启后保留的数据写进去，由平台负责写到文件系统并保证原子性。它对应 Classic 的 NvM，但粒度是「一个应用的键值文件」而不是「一个块号」。

平台健康管理前面讲过。它监控的是进程，不是 Classic WdgM 的检查点。两者的共同点是：都在检测「该运行的有没有运行」，只是 Adaptive 的检测对象是进程的存活与心跳。

## 七、诊断与更新

Adaptive 的诊断管理（Diagnostics Management，DM）实现 UDS 在 IP 上的服务，应用通过 DM 注册诊断服务。更新与配置管理（UCM）管理软件包的安装、更新、删除，它和 SoC 上的 A/B 分区（第 31 章）配合：UCM 下载软件包、校验签名、安装到备用分区、切换启动标志。

## 八、Classic 与 Adaptive 的分工

| 对比项 | Classic | Adaptive |
| --- | --- | --- |
| 执行单元 | 任务里的可运行实体 | 进程 |
| 配置 | 编译时的 ARXML | 运行时读取的清单 |
| 连接 | 设计时静态 | 运行时服务发现 |
| 语言 | C | C++ |
| 操作系统 | AUTOSAR OS（静态） | POSIX（Linux、QNX） |
| 典型周期 | 毫秒到微秒 | 毫秒到秒 |
| 安全等级 | 可到 ASIL D | 通常 QM 到 ASIL B |

选择的原则：控制回路、整车通信、诊断入口、刷写在 Classic；感知、规划、AI 推理、云端交互、OTA 在 Adaptive。一台域控制器同时有两者，它们之间用以太网服务连接，安全相关的结果回到 MCU 上由 Classic 落到执行器。

## 九、实践：读一份清单

找一个开源的 Adaptive AUTOSAR 实现（例如 Eclipse 的 S-CORE 或御狐的演示工程），读一个应用的清单：找到它提供的服务实例、需要的服务实例、所属的功能组和启动顺序。再对照执行管理的日志，看它按什么顺序拉起进程。

## 十、知识检验

- Adaptive AUTOSAR 与 Classic 的三个根本差别是什么？
- 执行管理怎样按清单启动进程？进程崩溃由谁处理？
- 功能组与机器状态各管理什么？
- 代理与骨架各是什么？连接在什么时候建立？
- Classic 与 Adaptive 怎样分工？一台域控制器上两者怎样交互？

进阶方向：Adaptive 平台的完整功能集群、ARA 的 C++ 接口、S-CORE 或御狐的实现、Adaptive 与 SOVD（面向服务的诊断）的关系、Adaptive 平台的功能安全。
