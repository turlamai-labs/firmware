# 第 30 章 SOME/IP——服务在总线上的线格式

> 面向服务需要一种把方法调用和事件通知搬到总线上的协议。本章拆开 SOME/IP 的 16 字节报文头、说明它的序列化规则为什么高效但不自描述、描述服务发现的 Offer、Find、Subscribe 怎样收敛，以及 Classic 与 Adaptive 两种平台各自怎样实现 SOME/IP。

上一章讲了面向服务的架构。本章讲 AUTOSAR 选定的服务通信协议：SOME/IP（Scalable service-Oriented MiddlewarE over IP，基于 IP 的可扩展面向服务中间件）。它运行在 UDP 或 TCP 上。

## 一、16 字节报文头

SOME/IP 的报文头固定 16 字节：

| 字段 | 长度 | 含义 |
| --- | --- | --- |
| 报文 ID（Message ID） | 4 字节 | 高 16 位服务 ID，低 16 位方法 ID 或事件 ID |
| 长度（Length） | 4 字节 | 从请求 ID 开始的剩余长度 |
| 请求 ID（Request ID） | 4 字节 | 客户端 ID 加会话 ID，用于匹配请求和响应 |
| 协议版本（Protocol Version） | 1 字节 | 协议版本 |
| 接口版本（Interface Version） | 1 字节 | 服务接口版本 |
| 报文类型（Message Type） | 1 字节 | 请求、响应、通知、错误等 |
| 返回码（Return Code） | 1 字节 | 响应的结果码 |

![配图：SOME/IP 的 16 字节报头](../assets/someip-header-16-bytes-fig01.svg)

报文头之后是序列化的参数。一个方法调用的过程：客户端发送请求（报文类型为 REQUEST），服务端处理后回复响应（RESPONSE）或错误（ERROR）。一个事件的过程：客户端先订阅，服务端有事件时发送通知（NOTIFICATION）。一个字段的过程：客户端可以 Get、Set，也可以订阅变化。

## 二、序列化

SOME/IP 的序列化规则很朴素：基础类型按字节序排列，结构体按字段顺序排列，字符串和数组前面带长度，类型长度值（Type-Length-Value，TLV）用于可选字段。没有标签，没有自描述，所以效率高，但接口变了必须两边一起改。

这与谷歌协议缓冲区（Protocol Buffers）一类的框架不同：协议缓冲区有标签，可以向前兼容；SOME/IP 没有标签，效率更高但兼容性靠接口版本管理。车载系统选择 SOME/IP 的原因是在资源有限的 ECU 上，效率比灵活性重要。

## 三、服务发现

消费者怎样知道提供者在哪里？SOME/IP 服务发现（SOME/IP Service Discovery，SOME/IP-SD）用一个特殊的服务（服务 ID `0xFFFF`），通过 UDP 组播交换三类报文：

- 提供报文（Offer）：提供者周期性广播「我在某个 IP 和端口上提供某服务」。
- 查找报文（Find）：消费者启动时广播「谁有这个服务」，提供者收到后立即回复 Offer。
- 订阅（Subscribe）与订阅确认（SubscribeAck）：消费者向提供者请求订阅某个事件组，提供者确认。

![配图：SOME/IP 服务发现的流程](../assets/someip-service-discovery-flow.svg)

报文的内容是若干条目（Entry）加若干选项（Option）：条目描述「哪个服务、哪个实例、哪个事件组」，选项描述「在哪个 IP、端口、用 TCP 还是 UDP」。条目引用选项的索引。

收敛过程：消费者启动，发送 Find；提供者收到，回复 Offer；消费者解析 Offer 拿到地址，发送 Subscribe；提供者回复 SubscribeAck，之后开始发送 Notification。整个过程几百毫秒，之后连接保持，提供者掉线后停止 Offer，消费者在超时后重新 Find。

## 四、Classic 与 Adaptive 里的实现

Classic AUTOSAR 里 SOME/IP 是通信栈的一个上层：服务发现模块（Sd）管理服务发现，SOME/IP 转换模块（SomeIpXf）管理序列化和反序列化，套接字适配器（SoAd）把 SOME/IP 的端口映射到 TcpIp 的套接字，RTE 把软件组件的端口映射到服务接口。这套实现让一个 MCU 上的软件组件可以提供服务或消费服务，但接口仍然是静态配置的，不能在运行时动态绑定到新的提供者。

Adaptive AUTOSAR 里的实现是自适应通信（ara::com）：应用代码看到的是代理（Proxy，消费者）和骨架（Skeleton，提供者），由工具从服务接口定义生成。代理的方法调用是异步的，返回一个 future；骨架注册处理函数。服务发现和绑定在运行时完成，可以在进程启动后动态连接。

![配图：从信号到面向服务的范式转变](../assets/someip-signal-to-soa-paradigm-fig01.svg)

另一种实现是数据分发服务（Data Distribution Service，DDS），它把服务换成「主题的发布订阅」，内置服务发现和服务质量（QoS）配置，智驾领域用得多。AUTOSAR Adaptive 既支持 SOME/IP 也支持 DDS 绑定。

## 五、UDP 还是 TCP

SOME/IP 可以运行在 UDP 或 TCP 上。事件通知通常用 UDP：报文小，丢了就丢了，下一个通知很快就来。方法调用可以用 TCP：需要可靠传输，报文可能很大。服务发现固定用 UDP 组播。

选择 UDP 时要处理丢包和乱序：事件有顺序要求时，要在应用层加序列号。选择 TCP 时要处理连接管理：提供者掉线，消费者要重连。

## 六、与 CAN 信号的映射

一辆车里既有 CAN 信号又有 SOME/IP 服务，网关要做两种协议之间的转换。AUTOSAR 定义了信号到服务的映射：一个 CAN 信号可以映射到一个 SOME/IP 字段，一个 CAN 报文可以映射到一个 SOME/IP 事件。映射规则在 ARXML 里配置，由网关的软件组件执行。

这种映射让新旧架构可以共存：老的 ECU 用 CAN，新的 ECU 用 SOME/IP，网关做翻译。

## 七、实践：抓一次服务发现

在一个运行 SOME/IP 的演示工程里，用 Wireshark 抓取服务发现的组播报文，辨认 Find、Offer、Subscribe、SubscribeAck 四种报文，记录从 Find 到第一个 Notification 的时间。

## 八、知识检验

- SOME/IP 的报文头有哪些字段？
- SOME/IP 的序列化为什么高效但不自描述？
- 服务发现的 Offer、Find、Subscribe 各做什么？收敛过程是什么？
- Classic 与 Adaptive 里的 SOME/IP 实现有什么不同？
- 事件通知和方法调用各适合 UDP 还是 TCP？为什么？

进阶方向：SOME/IP 序列化的完整规则、服务发现的条目与选项、SOME/IP 与 DDS 的对比、信号到服务的映射配置。
