# 第 31 章 高算力平台——SoC、Hypervisor 与 Adaptive AUTOSAR

> 智驾域控、座舱域控、中央计算平台用的是另一类芯片：SoC。本章说明 SoC 与 MCU 在内存管理、执行单元、启动链上的三个差别、Hypervisor 怎样在一颗 SoC 上让 Linux 与实时系统共存、Adaptive AUTOSAR 的执行管理与状态管理各做什么，以及域控制器里那颗安全 MCU 为什么要盯着 SoC。

到这里，本书一直在讲的 ECU 都是一颗 MCU 加一套 Classic 软件。本章讨论另一类芯片：片上系统（System on Chip，SoC），以及它与 MCU 怎样配合。

## 一、从 MCU 到 SoC：三个变化

**有了内存管理单元。** 第 1 章的 MCU 只有一张固定的地址表和内存保护单元。SoC 有内存管理单元（Memory Management Unit，MMU），能把每个进程看到的虚拟地址翻译成不同的物理地址。于是每个进程有自己的地址空间，一个进程的野指针踩不到另一个进程；内核可以给物理内存不连续的区域映射出连续的虚拟地址；可以用交换分区在 RAM 不够时把页换出去。这是 Linux 上「进程」概念的基础。

**执行单元分两层。** MCU 上的 RTOS 只有任务，所有代码在同一个地址空间、同一个特权级。SoC 上分成用户态和内核态：应用在用户态，不能直接访问硬件，要通过系统调用进内核；内核在内核态，管理进程调度、内存、驱动、文件系统、网络栈。第 20 章讲的 TCP/IP 在 MCU 上是一个库，在 Linux 上是内核的一部分。

**启动链变长。** MCU 是「复位向量、FBL、APP」三段。SoC 是「Boot ROM、二级程序加载器（初始化 DRAM）、U-Boot（加载内核）、Linux 内核、根文件系统、init、应用」，六七段。每一段只做当前条件下能做的事，再把下一段加载进内存跳过去。第 21 章的 FBL 在这里对应 U-Boot，第 3 章的复位处理函数对应 Boot ROM。

![配图：启动链](../assets/boot-chain.svg)

## 二、Hypervisor：一颗 SoC 上的几个世界

一颗座舱 SoC 要同时运行仪表（有功能安全要求，需要确定性）、娱乐系统（Linux，应用多）、一个实时控制任务。三个世界对操作系统的要求互斥。Hypervisor 在硬件之上加一层，把 SoC 切成几个虚拟机，每个虚拟机运行自己的操作系统：

- 仪表用一个小的实时 OS，分配 2 个核和一条 GPU 通道
- 娱乐用 Linux，分配 4 个核和大部分外设
- 实时控制用一个裸机或 RTOS 的分区，直通访问几个关键的定时器

![配图：Hypervisor 的分区](../assets/hpc-hypervisor-partitions.svg)

Hypervisor 的价值是隔离：娱乐系统死机不影响仪表。它的代价是分区间通信要走 Hypervisor 提供的进程间通信，比同一个系统内的进程间通信慢；而且功能安全认证要分别认证 Hypervisor 和每个分区。

## 三、Adaptive AUTOSAR

Adaptive AUTOSAR 是在 POSIX 系统（Linux、QNX、PikeOS）上的一层平台。它与 Classic 的根本差别是执行模型：Classic 的软件组件是被 OS 调度的函数，Adaptive 的应用是进程。

Adaptive 平台由一组功能集群（Functional Cluster）组成，每个功能集群是一组服务或库：

- 执行管理（Execution Management，EM）：启动和监控进程，按机器状态和应用的清单决定谁先启动。
- 状态管理（State Management，SM）：维护机器状态（启动、运行、关机），与 EM 配合做状态切换。
- 通信管理：第 30 章的 SOME/IP 绑定，提供代理和骨架。
- 平台健康管理（Platform Health Management，PHM）：收集进程的健康状态，决定重启还是降级。
- 持久化（Persistency）：给进程提供键值存储。
- 诊断管理、更新与配置管理、时间同步、加密、日志等。

![配图：Adaptive AUTOSAR 的三层结构与 ARA](../assets/ap-three-layer-ara.svg)

应用以「可执行文件加清单（Manifest）」的形式交付。清单声明它提供哪些服务、需要哪些服务、启动参数、资源需求。EM 读取清单，按依赖顺序启动进程，进程启动后向 EM 报告「已就绪」。一个进程崩溃，PHM 通知 EM 重启它，重启次数超过阈值就报告故障。

这与 Classic 的静态配置是一个思路的两种实现：Classic 在编译时决定所有任务和连接，Adaptive 在运行时按清单组装，但组装的规则也是预先声明的。

## 四、域控制器：安全 MCU 加 SoC

一个典型的域控制器里有两颗芯片：一颗 SoC 运行感知、融合、规划这些计算密集的任务，一颗安全 MCU 运行 Classic AUTOSAR，负责与整车的 CAN、以太网通信、功能安全逻辑、刷写和 OTA 的底层。两者的分工：

| 对比项 | 安全 MCU | SoC |
| --- | --- | --- |
| 操作系统 | Classic AUTOSAR OS | Linux / QNX / Adaptive |
| 任务 | 整车通信、安全监控、执行器控制 | 感知、融合、规划、AI 推理 |
| 安全等级 | ASIL B 到 D | 通常是 QM 到 ASIL B |
| 启动时间 | 几十毫秒 | 几秒到十几秒 |

![配图：域控制器里 MCU 与 SoC 各自的 AUTOSAR 分层](../assets/adas-mcu-autosar-layers.svg)

SoC 启动慢，而且会死机。整车不能等它，也不能在它死机时失控。于是安全 MCU 承担「监护人」的角色：

- 上电后 MCU 先起来，接管整车的通信，让车辆进入一个安全的基本状态（例如告警、限制功能）
- SoC 起来之后定期向 MCU 发送心跳，MCU 检查心跳和其中携带的 SoC 健康状态
- SoC 心跳丢失或自报故障，MCU 执行安全状态：切断 SoC 对执行器的访问、请求驾驶员接管、点亮警告灯
- MCU 控制 SoC 的电源和复位，必要时重启 SoC

两者之间的通信走 SPI、以太网或片内进程间通信（如果是多核一芯的芯片），通信内容除了业务数据，还有心跳和故障状态，并且要用第 27 章的 E2E 保护。

## 五、OTA 在 SoC 上

SoC 的 OTA 比 MCU 复杂：固件不是几 MB 的一个映像，而是一个根文件系统加内核，几百 MB 到几 GB。

- A/B 分区是标配：两个根文件系统，当前运行 A，升级写入 B，B 校验通过后修改启动标志。
- 差分升级：新旧版本的二进制差分，几百 MB 的镜像差分后只有几 MB 到几十 MB。
- 回滚：新版本启动失败若干次，Bootloader 自动回退到旧版本。

这些机制与第 21 章的 A/B 分区是同一思路，只是粒度从「一个 APP 映像」变成「一个文件系统」。

## 六、对嵌入式工程师的意义

高算力平台没有取代 MCU，而是与 MCU 并存。一个嵌入式工程师在 SoC 时代要做的事：理解 Linux 的进程模型、文件系统、设备树、内核模块；理解 Hypervisor 的分区与通信；理解 Adaptive AUTOSAR 的执行管理和清单；理解 SoC 与 MCU 之间的心跳与安全机制。前面三十章的知识在这里仍然有用：SoC 上也有启动链、也有驱动、也有通信栈，只是实现方式不同。

## 七、实践：观察一颗 SoC 的启动

在一块运行 Linux 的开发板上，打开串口日志，记录从 Boot ROM 到登录提示符的每一阶段和时间。找到设备树文件，辨认 CPU、内存、外设节点的描述。再用 `ps` 看进程列表，对比 MCU 上任务的列表。

## 八、知识检验

- SoC 与 MCU 在内存管理、执行单元、启动链上有哪三个差别？
- Hypervisor 怎样让 Linux 与实时系统共存？代价是什么？
- Adaptive AUTOSAR 的执行管理和状态管理各做什么？
- 域控制器里安全 MCU 为什么要盯着 SoC？它怎样监控？
- SoC 上的 OTA 与 MCU 上的刷写有什么不同？

进阶方向：Linux 设备树与驱动模型、Hypervisor 的类型与认证、Adaptive AUTOSAR 的清单与执行管理、功能安全与 SoC 的关系（ASIL D 分解）、中央计算平台的架构。
