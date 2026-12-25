# 第 15 章 AUTOSAR 为什么长成这样：分层、配置与契约

> 读完本章，你能画出 AUTOSAR 的三层架构并说出每一层挡住的是哪种变化，解释「AUTOSAR 不是软件是契约」这句话的含义，说清 ARXML 文件里配置的三个层次，以及前面十四章里讲过的每个部件在 AUTOSAR 里对应哪个模块。

前面十四章写了一台 ECU 的全部零件：启动代码、RTOS、驱动、通信栈、诊断、存储、刷写、安全启动。一个有经验的团队可以用两年时间把它们写出来并调稳定。但一辆车有几十个 ECU、几家供应商、每几年换一代芯片，每家都从头写一遍不现实。AUTOSAR 是汽车行业对「这些零件怎么分工、怎么拼起来」给出的答案。

## AUTOSAR 是什么

AUTOSAR（AUTomotive Open System ARchitecture）是一套规范，不是软件。你从官网下载到的是几百份 PDF 和 XML schema，没有一行可以直接烧进芯片的代码。规范定义了：

- 软件分几层，每层负责什么
- 层与层之间的接口长什么样（函数签名、数据类型、调用方向）
- 配置怎么描述（ARXML 格式）
- 开发流程怎么走（从系统设计到 ECU 提取）

实现由厂商做：Vector、EB、ETAS 提供 BSW 的实现和配置工具，芯片厂商提供 MCAL。只要大家都遵守规范，OEM 用 Vector 的工具配置的应用层，理论上可以和 EB 的 BSW 一起工作。这就是「AUTOSAR 是契约」的含义：它规定的不是「代码怎么写」，而是「各家交付物之间怎么对接」。

## 三层架构

AUTOSAR Classic 把 ECU 软件分成三层：

- **应用层**：若干 SWC（Software Component），每个是一段功能逻辑加若干 Port。SWC 不直接调用任何 BSW 函数，只通过 Port 和外界交互
- **RTE**（Runtime Environment）：应用层和 BSW 之间的 glue，由工具根据 SWC 的连接关系生成代码。它把「SWC A 的输出口」连到「SWC B 的输入口」，把「SWC 对某个服务的调用」连到 BSW 的对应模块
- **BSW**（Basic Software）：分三层。服务层（Services）提供系统服务，比如诊断、存储、通信管理、加密；ECU 抽象层（ECU Abstraction）把外设抽象成与芯片无关的接口；MCAL（Microcontroller Abstraction Layer）是唯一直接操作寄存器的层，由芯片厂商提供

![配图：AUTOSAR 分层架构与 MCAL 的位置](../assets/autosar-layered-architecture-mcal-position.svg)

另有 CDD（Complex Device Drivers）放在 BSW 旁边，给规范没覆盖的外设或者对时序有特殊要求的驱动留位置。

## 每一层挡住一种变化

分层不是为了好看，每一层对应一种会变的东西：

| 层 | 下面这层变了，上面不动 | 例子 |
| --- | --- | --- |
| SWC 与 RTE 之间 | 应用逻辑挪到另一个 ECU 上 | 一个雨量感应 SWC 从车身控制器挪到域控，SWC 代码不变 |
| RTE 与 BSW 之间 | 整个 BSW 换供应商 | 从 Vector 换到 EB，SWC 不变 |
| 服务层与 ECU 抽象层之间 | 换一种外设的实现方式 | 从片内 Flash 换到外置 SPI Flash，NvM 不变 |
| ECU 抽象层与 MCAL 之间 | 换芯片 | 从 Infineon TC3xx 换到 NXP S32K，服务层不变 |

![配图：分层如何划分变更与所有权](../assets/autosar-layers-change-ownership.svg)

这张表就是「AUTOSAR 的四层不是为了复用，每一层挡住一种变化」。代价是每次跨层都有一次函数调用或者数据拷贝，运行时开销比手写代码大；配置参数动辄几千个，学习和调试成本高。量产项目接受这些代价，是因为换芯片和换供应商的频率足够高。

## 把前面的零件放回图上

前面十四章讲的东西，在 AUTOSAR 里几乎都有对应：

| 前面讲的 | AUTOSAR 里 |
| --- | --- |
| 启动代码（第 3 章） | 仍然由芯片厂商或工具链提供，在 AUTOSAR 之外 |
| RTOS（第 6 章） | AUTOSAR OS，加 SchM 负责给 BSW 模块提供临界区和 MainFunction 的调度 |
| 驱动（第 7 章） | MCAL：Dio、Port、Adc、Spi、Uart、Can、Lin、Eth、Fls、Wdg |
| 驱动上层的抽象 | ECU 抽象层：IoHwAb、CanIf、LinIf、SpiHandler、Fls 的 Fee |
| CAN 收发和信号处理（第 10 章） | Can、CanIf、PduR、Com |
| 诊断（第 11 章） | CanTp、Dcm、Dem、Fim |
| TCP/IP（第 12 章） | Eth、EthIf、TcpIp、SoAd |
| Fee 和 NvM（第 9 章） | Fee、Ea、NvM、MemIf |
| FBL（第 13 章） | 在 AUTOSAR 之外，但刷写时要和 Dcm 配合 |
| 安全启动、HSM（第 14 章） | CryIf、Csm、Crypto Driver，HSM 固件本身在 AUTOSAR 之外 |

![配图：基础软件里的几条通信栈](../assets/arch-bsw-stacks.svg)

这张表说明一件事：AUTOSAR 没有发明新东西，它把一台 ECU 必须有的零件按「谁实现、谁能换」重新排了位置。

## 配置：AUTOSAR 的另一半

AUTOSAR 的 BSW 模块是通用的，行为由配置决定。一个 Can 驱动可以配成 2 路控制器、32 个硬件对象，也可以配成 1 路、16 个。配置存在 ARXML 文件里，这是一种 XML，内容遵循 AUTOSAR 定义的 schema。

一个模块的配置（ECUC，ECU Configuration）由三种东西组成：

- **容器**（Container）：一组相关配置的集合，可以嵌套。比如 `CanController` 是一个容器，里面有几个 `CanHwObject` 子容器
- **参数**（Parameter）：容器里的一个值，比如 `CanControllerDefaultBaudrate = 500000`
- **引用**（Reference）：指向另一个容器或者定义，比如 `CanHardwareObjectRef` 指向上层 CanIf 里的某个对象

配置工具（EB tresos、Vector DaVinci Configurator）读 ARXML，按 schema 校验，生成 C 代码里的结构体和宏。这就是「配置驱动开发」：BSW 模块的源代码不变，变的是生成的配置文件。

![配图：从 SWS 规范到配置再到代码的三层流水线](../assets/autosar-spec-three-layer-pipeline.svg)

配置的变体有三种：Pre-compile（编译前固定，生成宏）、Link（链接时固定，生成常量）、Post-build（运行时从 NvM 读）。一个参数能做成哪种变体，由规范规定；做成 Post-build 的好处是换配置不用重新编译固件，刷 NvM 就行。

## 方法论：从整车到 ECU

AUTOSAR 还规定了开发流程：OEM 在系统层面描述整车有哪些 SWC、怎么连接、部署在哪个 ECU 上（System Description）；然后为每个 ECU 从中抽取它需要的那部分（ECU Extract）；Tier1 拿到 ECU Extract，配置 BSW、生成 RTE、集成 SWC。SWC 的接口描述（ARXML）在 OEM、Tier1、算法供应商之间传递，各方按同一份描述开发。

这就是为什么 AUTOSAR 项目里文件那么多：每个 SWC 一份 ARXML，每个 ECU 一份 ECU Extract，BSW 配置一份或者多份 ARXML，加起来几千个文件。工具链的价值就是管理这些文件之间的一致性。

下一章把这些模块按时间排一次：从复位到 ECU 进入 RUN 模式，AUTOSAR 的启动主线是怎么由 OS、EcuM、BswM、ComM 接力完成的。