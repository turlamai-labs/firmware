# 第 16 章 AUTOSAR 的启动主线：OS、EcuM、BswM、ComM 怎么接力

> 读完本章，你能按顺序说出从复位到 ECU 进入 RUN 的七个阶段、指出每个阶段由哪个模块主导、说清 BswM 的「规则到动作」怎么把 EcuM 的状态和 ComM 的网络模式接起来，以及一个信号从 SWC 写出到 CAN 总线要经过哪四个模块。

第 15 章把 AUTOSAR 的模块按层排了。这一篇把它们按 **时间** 排一次，看一台 AUTOSAR ECU 从上电到开始对外通信，这一路上每个模块什么时候出现、做什么。

## 七个阶段

AUTOSAR 的启动可以分成七个阶段。每一段有一个主导者，它调用一批模块的初始化函数，然后把控制权交给下一个。

| 阶段 | 主导者 | 发生什么 |
| --- | --- | --- |
| 1 复位与启动代码 | 硬件、启动文件 | 第 2、3 章的内容，搭好 C 环境 |
| 2 `EcuM_Init` | EcuM | 初始化 MCAL 的一部分（时钟、看门狗、Port），读复位源，设置唤醒源 |
| 3 各模块 `xxx_Init` | 集成代码 | 按依赖顺序调用 BswM_Init、ComM_Init、Com_Init、PduR_Init、CanIf_Init、Can_Init…… |
| 4 `StartOS` | OS | 启动调度器，开始跑任务和中断 |
| 5 `EcuM_StartupTwo` | EcuM | 进入 `STARTUP_TWO`，继续初始化依赖 OS 的模块，运行安全相关的自检 |
| 6 `BswM` 规则 | BswM | EcuM 报告 RUN，BswM 触发「打开通信」的动作 |
| 7 通信栈起来 | ComM、CanSM、Can | 网络模式从 `NO_COMMUNICATION` 到 `FULL_COMMUNICATION`，总线打开 |

![配图：AUTOSAR 的启动主线](../assets/autosar-boot-spine.svg)

把这张表和前面的章节对一遍，会发现第 1 阶段就是前五章，第 4 阶段就是第 6 章的「启动调度器」，第 7 阶段就是第 10 章的 CAN 驱动被打开。AUTOSAR 没有改变这些事情，它规定了每件事由谁在什么时候调用。

## EcuM 的状态机

EcuM（ECU State Manager）管的是整个 ECU 的「睡还是醒」。它有一个状态机：

- **STARTUP**：上电后的初始化，分 ONE 和 TWO
- **RUN**：正常工作
- **`POST_RUN`**：RUN 和 SHUTDOWN 之间的过渡，有些 ECU 在这里等待总线关闭
- **SHUTDOWN**：下电，分 SLEEP（低功耗等待唤醒）和 OFF（彻底断电）

![配图：EcuM 的状态机](../assets/ecum-states.svg)

EcuM 不直接决定「现在该不该睡」，它只负责状态机本身和唤醒源的验证：上电时读复位寄存器，判断这次唤醒是正常的点火、还是 CAN 唤醒、还是看门狗复位，把结果记下来供别的模块查询。决定「要不要睡」的是 BswM。

## BswM：规则到动作

BswM（Basic Software Mode Manager）是一个规则引擎。它的配置是一组「规则」，每条规则是「条件加动作」：

```text
Rule: enable_comm
  IF  EcuM_State == RUN
  AND ComM_User_Request == FULL_COMMUNICATION
  THEN  ComM_RequestComMode(FULL_COMMUNICATION)
        WdgM_SetMode(PERFORM)

Rule: go_sleep
  IF  EcuM_State == RUN
  AND ComM_CurrentMode == NO_COMMUNICATION
  AND NvM_AllJobsDone
  THEN  EcuM_GoSleep()
```

条件和动作里的对象来自各个模块：EcuM 报告状态，ComM 报告网络模式，Dcm 报告会话，NvM 报告作业是否完成，WdgM 接受监控模式切换。BswM 自己不做任何具体的事，它只是把「A 模块的状态变化」翻译成「B 模块的调用」。这就是为什么前面讲 EcuM 是编排者：它和 BswM 一起，把几十个模块的初始化和模式切换串成一条线，而不是让每个模块各自决定。

BswM 的规则可以是即时的（条件满足立刻执行），也可以是延迟的（条件满足后等一段时间再执行，防止抖动）。

## 通信栈怎么打开

通信栈的打开是从上往下发起的。BswM 调用 `ComM_RequestComMode(FULL_COMMUNICATION)`，之后：

1. **ComM** 把这个 ECU 上所有 CAN 通道的模式改成 `FULL_COMMUNICATION`，通知 CanSM
2. **CanSM** 按配置的状态机驱动 CanIf：先 `CanIf_SetControllerMode(STARTED)`，再 `CanIf_SetTrcvMode(NORMAL)`
3. **CanIf** 调用 Can 驱动和 CanTrcv 驱动，控制器离开睡眠模式，收发器打开
4. **CanNm** 开始发网络管理报文，维持总线唤醒状态

关网络的方向相反：ComM 收到请求，先让 Com 停止发送，CanNm 等一段时间确认没有节点还需要网络，CanSM 把控制器和收发器切回睡眠，EcuM 进 SLEEP。

这一套分层的意义在于：应用（或者 BswM）只需要说「我要网络」，不用知道网络怎么开；网络什么时候真的能用了，由 ComM 通过回调通知。

## 一个信号的旅程

一个 SWC 算出了车速，要发到 CAN 总线上。在 AUTOSAR 里这条路径是：

1. SWC 调用 RTE 生成的 `Rte_IWrite_<Port>_VehicleSpeed(value)`
2. RTE 把值写进 **Com** 的信号缓冲区。Com 是信号层的模块，它管每个信号的值、长度、字节序、超时监控和发送条件
3. Com 按 IPDU 的配置，把属于同一个 IPDU 的所有信号打包成一段字节数组，调用 PduR 的 `PduR_<Com>_Transmit`
4. **PduR** 是路由器，它按配置把「这个 IPDU 从 Com 来」路由到「CanIf 的某个 Tx PDU」
5. **CanIf** 找到这个 PDU 对应的硬件对象，调用 Can 驱动的 `Can_Write`
6. **Can** 驱动把 ID 和数据写进发送邮箱，控制器赢得仲裁后发出去

![配图：信号在通信栈中的流动](../assets/comstack-signal-flow.svg)

接收是反方向：Can 中断收到帧，CanIf 按硬件对象找到对应的 Rx PDU，调 PduR，PduR 路由到 Com，Com 拆信号、更新缓冲区、检查超时，SWC 下次读的时候拿到新值。

四层看起来冗余，每层各管一件事：Com 管信号和打包，PduR 管路由，CanIf 管总线抽象，Can 管寄存器。换 LIN 总线，Com 和 PduR 不变，CanIf 换成 LinIf，Can 换成 Lin。

## 网关

网关是 PduR 路由能力的一个应用：从一个通道收到的 PDU 直接路由到另一个通道发出，不经过 Com 的信号层（或者经过信号层做信号级路由）。一个 PDU 从 CAN1 到 CAN2，PduR 收到 CanIf 的 `RxIndication` 后直接调用 CanIf 的 `Transmit`，中间不拷贝到应用。

信号级网关更复杂：PDU 进 Com，Com 拆出信号，RTE 把信号从一个虚拟的「网关 SWC」的输入口连到输出口，再从 Com 打包发出去。这种方式可以做信号级的转换和条件过滤。

## 把这一篇和前面的对起来

AUTOSAR 的启动主线是前面所有章节的「编排版」：启动代码、OS、驱动、通信栈、诊断、NvM 都在，只是初始化的顺序和调用的责任被规范固定下来。读一个 AUTOSAR 工程时，先找 `EcuM_Init` 和 `StartOS` 在 main 里的位置，再找 BswM 的规则表，整个 ECU 的行为骨架就在这两处。

下一章讲规范里另外两类要求：功能安全和信息安全。它们不是新模块，而是对已经有的模块提出的新约束。