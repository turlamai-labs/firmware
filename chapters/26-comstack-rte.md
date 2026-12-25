# 第 26 章 通信栈与 RTE——一个信号的四层旅程

> 一个软件组件算出了车速，要发到 CAN 总线上，中间要经过 Com、PduR、CanIf、Can 四个模块。本章说明这四层各管一件事、接收方向怎样走、信号与 PDU 的区别、超时监控放在哪一层、网关怎样用 PduR 和 Com 实现路由，以及 RTE 怎样把软件组件的端口连到基础软件。

前两章讲的是 AUTOSAR 的结构和启动。本章讨论 AUTOSAR 里最常被初学者问「为什么要这么多层」的部分：通信栈。

## 一、信号、PDU 与帧

先分清三个词：

- 信号（Signal）：一个有物理意义的值，例如车速、车门状态。它有长度、字节序、换算系数、无效值。
- PDU（Protocol Data Unit）：一段字节数组，是通信栈各层之间传递的单位。一个 PDU 可以包含多个信号。
- 帧（Frame）：总线上一帧的格式。CAN 帧最多 8 字节，LIN 帧最多 8 字节，以太网帧最多 1500 字节。

在 CAN 上，一个 PDU 通常对应一帧，PDU 的 8 字节里打包了几个信号。AUTOSAR 的 Com 模块负责信号与 PDU 之间的打包与解包。

## 二、发送：四层各管一件事

一个软件组件算出了车速，要发到 CAN 总线上。在 AUTOSAR 里这条路径是：

1. 软件组件调用 RTE 生成的 `Rte_IWrite_<Port>_VehicleSpeed(value)`
2. RTE 把值写进 Com 的信号缓冲区。Com 是信号层的模块，它管理每个信号的值、长度、字节序、超时监控和发送条件
3. Com 按 PDU 的配置，把属于同一个 PDU 的所有信号打包成一段字节数组，调用 PduR 的 `PduR_<Com>_Transmit`
4. PduR（PDU Router，PDU 路由器）按配置把「这个 PDU 从 Com 来」路由到「CanIf 的某个发送 PDU」
5. CanIf 找到这个 PDU 对应的硬件对象，调用 Can 驱动的 `Can_Write`
6. Can 驱动把 ID 和数据写进发送邮箱，控制器赢得仲裁后发送出去

![配图：信号在通信栈中的流动](../assets/comstack-signal-flow.svg)

四层看起来冗余，每层各管一件事：Com 管信号和打包，PduR 管路由，CanIf 管总线抽象，Can 管寄存器。换 LIN 总线，Com 和 PduR 不变，CanIf 换成 LinIf，Can 换成 Lin。换以太网，Com 和 PduR 不变，CanIf 换成 EthIf 或 SoAd。

## 三、接收：反方向

接收是反方向：Can 中断收到帧，CanIf 按硬件对象找到对应的接收 PDU，调用 PduR，PduR 路由到 Com，Com 拆信号、更新缓冲区、检查超时，软件组件下次读的时候拿到新值。

接收有一个「周期信号超时」的问题。Com 为每个接收信号配置一个超时时间，每次收到新值就重置计时器；计时器到期还没收到，Com 把信号标记为超时，通知应用。应用可以决定使用上一个有效值，还是进入安全状态。

## 四、发送类型

Com 的发送不只有「周期发送」。AUTOSAR 定义了几种发送类型：周期（固定间隔）、事件（信号变化时发送）、混合（周期加事件）、周期内事件（事件发生时立即发送，之后重新计时）。发送类型和发送条件由 ARXML 配置，Com 按配置决定何时调用 PduR。

直接发送（Direct）与触发发送（Triggered）是另一个区分：直接发送是 Com 主动调用 PduR；触发发送是 Com 更新了信号但由上层（通常是应用的 `Com_TriggerTransmit`）决定什么时候发送。

## 五、网关

网关是 PduR 路由能力的一个应用：从一个通道收到的 PDU 直接路由到另一个通道发出，不经过 Com 的信号层。一个 PDU 从 CAN1 到 CAN2，PduR 收到 CanIf 的 `RxIndication` 后直接调用 CanIf 的 `Transmit`，中间不拷贝到应用。这叫 PDU 级网关，开销最小。

信号级网关更复杂：PDU 进入 Com，Com 拆出信号，RTE 把信号从一个虚拟的「网关软件组件」的输入口连到输出口，再从 Com 打包发出。这种方式可以做信号级的转换和条件过滤。

## 六、RTE：端口与连接

RTE 是 AUTOSAR 应用层与基础软件之间的粘合层。软件组件不调用基础软件函数，只通过端口与外界交互。端口有两种：

- 发送者接收者端口（Sender-Receiver）：用于数据传递。一个组件写，一个或多个组件读。
- 客户端服务器端口（Client-Server）：用于服务调用。一个组件调用，另一个组件执行。

RTE 的代码由工具生成。生成的代码里，`Rte_IWrite_<Port>_<Signal>` 是写信号的函数，`Rte_IRead_<Port>_<Signal>` 是读信号的函数，`Rte_Call_<Port>_<Operation>` 是调用服务的函数。它们背后是 Com 的信号缓冲区、NvM 的接口或者 Dem 的接口。

RTE 的另一个作用是可运行实体（Runnable Entity）的调度。软件组件的代码放在可运行实体里，每个可运行实体被映射到一个 OS 任务，由 OS 按周期调度。软件组件不知道自己运行在哪个任务里，RTE 负责映射。

## 七、通信栈与诊断栈的交叉

诊断报文也走通信栈，但走的不是 Com：CanIf 收到诊断 PDU，PduR 路由到 CanTp，CanTp 做分段与重组，交给 Dcm。诊断的发送也走 PduR 到 CanIf。所以 PduR 的路由表里既有 Com 的 PDU，也有 CanTp 的 PDU，还有 CanNm 的 PDU。

## 八、实践：抓一个信号的旅程

在一个 AUTOSAR 演示工程里，找到车速信号从软件组件到 Can 驱动的调用链，用调试器在 Com 的打包函数、PduR 的路由函数、CanIf 的发送函数和 Can 驱动的写邮箱函数处各设断点，记录调用顺序。再修改 Com 的发送类型，观察总线上的报文周期怎样变化。

## 九、知识检验

- 信号、PDU、帧各指什么？
- 发送方向上 Com、PduR、CanIf、Can 各管什么？
- 接收信号的周期超时怎样监控？超时后应用可以怎样处理？
- Com 有哪几种发送类型？
- PDU 级网关与信号级网关各怎样实现？
- RTE 的端口有哪两种？可运行实体怎样映射到任务？

进阶方向：PduR 的路由表配置、大型 PDU 的分段传输、Com 的信号组与位域、以太网上的 SOME/IP 与 Com 的关系。
