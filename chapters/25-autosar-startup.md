# 第 25 章 AUTOSAR 启动主线——OS、EcuM、BswM、ComM 接力

> 上一章把 AUTOSAR 的模块按层排了。本章把它们按时间排一次：从复位到 ECU 进入运行状态的七个阶段、每个阶段由哪个模块主导、ECU 状态管理器的状态机、BswM 的「规则到动作」怎样把 EcuM 的状态与 ComM 的网络模式接起来，以及通信栈怎样从上往下打开。

AUTOSAR 的启动可以分成七个阶段。每一段有一个主导者，它调用一批模块的初始化函数，然后把控制权交给下一个。

## 一、七个阶段

| 阶段 | 主导者 | 发生什么 |
| --- | --- | --- |
| 1 复位与启动代码 | 硬件、启动文件 | 第 2、3 章的内容，搭好 C 环境 |
| 2 `EcuM_Init` | EcuM | 初始化 MCAL 的一部分（时钟、看门狗、端口），读取复位源，设置唤醒源 |
| 3 各模块初始化 | 集成代码 | 按依赖顺序调用 `BswM_Init`、`ComM_Init`、`Com_Init`、`PduR_Init`、`CanIf_Init`、`Can_Init` 等 |
| 4 `StartOS` | OS | 启动调度器，开始运行任务和中断 |
| 5 `EcuM_StartupTwo` | EcuM | 进入 `STARTUP_TWO`，继续初始化依赖 OS 的模块，运行安全相关的自检 |
| 6 BswM 规则 | BswM | EcuM 报告运行状态，BswM 触发「打开通信」的动作 |
| 7 通信栈起来 | ComM、CanSM、Can | 网络模式从 `NO_COMMUNICATION` 到 `FULL_COMMUNICATION`，总线打开 |

![配图：AUTOSAR 的启动主线](../assets/autosar-boot-spine.svg)

把这张表和前面的章节对一遍，会发现第 1 阶段就是前五章，第 4 阶段就是第 10 章的「启动调度器」，第 7 阶段就是第 17 章的 CAN 驱动被打开。AUTOSAR 没有改变这些事情，它规定了每件事由谁在什么时候调用。

## 二、EcuM 的状态机

ECU 状态管理器（ECU State Manager，EcuM）管理的是整个 ECU 的「睡眠还是唤醒」。它有一个状态机：

- 启动（STARTUP）：上电后的初始化，分一（ONE）和二（TWO）两个子阶段
- 运行（RUN）：正常工作
- 后运行（`POST_RUN`）：运行与关机之间的过渡，有些 ECU 在这里等待总线关闭
- 关机（SHUTDOWN）：下电，分睡眠（SLEEP，低功耗等待唤醒）和关闭（OFF，彻底断电）

![配图：EcuM 的状态机](../assets/ecum-states.svg)

EcuM 不直接决定「现在该不该睡眠」，它只负责状态机本身和唤醒源的验证：上电时读取复位寄存器，判断这次唤醒是正常的点火、CAN 唤醒还是看门狗复位，把结果记下来供别的模块查询。决定「要不要睡眠」的是 BswM。

## 三、BswM：规则到动作

基础软件模式管理器（Basic Software Mode Manager，BswM）是一个规则引擎。它的配置是一组规则，每条规则是「条件加动作」：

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

条件和动作里的对象来自各个模块：EcuM 报告状态，ComM 报告网络模式，Dcm 报告会话，NvM 报告作业是否完成，WdgM 接受监控模式切换。BswM 自己不做任何具体的事，它只是把「A 模块的状态变化」翻译成「B 模块的调用」。它和 EcuM 一起，把几十个模块的初始化和模式切换串成一条线，而不是让每个模块各自决定。

BswM 的规则可以是即时的（条件满足立刻执行），也可以是延迟的（条件满足后等待一段时间再执行，防止抖动）。

## 四、通信栈怎样打开

通信栈的打开是从上往下发起的。BswM 调用 `ComM_RequestComMode(FULL_COMMUNICATION)`，之后：

1. ComM 把这个 ECU 上所有 CAN 通道的模式改成 `FULL_COMMUNICATION`，通知 CanSM
2. CAN 状态管理器（Can State Manager，CanSM）按配置的状态机驱动 CanIf：先 `CanIf_SetControllerMode(STARTED)`，再 `CanIf_SetTrcvMode(NORMAL)`
3. CanIf 调用 Can 驱动和 CanTrcv 驱动，控制器离开睡眠模式，收发器打开
4. CanNm 开始发送网络管理报文，维持总线唤醒状态

关闭网络的方向相反：ComM 收到请求，先让 Com 停止发送，CanNm 等待一段时间确认没有节点还需要网络，CanSM 把控制器和收发器切回睡眠，EcuM 进入睡眠。

这一套分层的意义在于：应用（或者 BswM）只需要说「我要网络」，不用知道网络怎样打开；网络什么时候真正可用，由 ComM 通过回调通知。

## 五、关机：存储与睡眠的顺序

关机比启动多一个问题：NvM 的写操作必须完成。EcuM 在进入睡眠前调用 `NvM_WriteAll`，把所有待写的块写进 Flash。写 Flash 要擦除扇区，耗时几十到几百毫秒，这期间看门狗要继续喂。NvM 写完后回调 EcuM，EcuM 才关闭通信、关闭收发器、进入低功耗模式。

如果掉电发生在写 Flash 的过程中，这个块的数据就损坏了。第 16 章讲的冗余块和 CRC 就是为这种情况准备的：下次上电时发现一个块无效，用另一个块恢复。

## 六、多核启动

一颗双核或三核的 MCU，启动顺序多出一个维度：哪个核先起，其他核怎样被叫醒。AUTOSAR 的做法是主核（Master）先运行启动代码和 `EcuM_Init`，在初始化到一定阶段后，由主核把从核（Slave）的入口地址写进一个特定的寄存器，再释放从核的复位。从核从自己的启动代码开始，完成自己的 `EcuM_Init`（部分模块在从核上只做轻量初始化）和 `StartOS`。

多核启动有三个常见问题。一是从核的向量表要单独放在一段 RAM 或 Flash 里，主核在释放从核之前要把从核的 VTOR 指向它；二是主核释放从核的时机，如果从核开始运行时主核还没初始化好跨核通信用的内存，从核就会读到随机值；三是每个核都有自己的看门狗和操作模式管理，主核要分别配置。第 22 章讲的安全启动在多核上也要对每个核的映像分别验证。

## 七、启动时间与常见问题

上电到 CAN 可用的时间由整车规范规定，典型值是 100 到 200 毫秒。这个时间里，耗时最长的是 Flash 驱动的初始化（等待 Flash 就绪）、时钟从内部 RC 切换到晶振并等待 PLL 锁定（几毫秒到十几毫秒）、以及各模块的初始化函数。缩短启动时间的手段：把安全启动的验签与硬件初始化并行；用内部 RC 先跑到一个足够高的频率，不等待晶振；把非通信必需的模块（NvM 的读、Dcm 的初始化）延后到总线打开之后。

启动类问题的现象几乎都在很后面：CAN 不发报文、看门狗复位、某个任务永远不运行。查的方法是回到本章开头的七阶段表，用调试器或 GPIO 翻转标出每个阶段的结束时间，看停在哪一格。
## 八、与前面章节的对照

AUTOSAR 的启动主线是前面所有章节的「编排版」：启动代码、OS、驱动、通信栈、诊断、NvM 都在，只是初始化的顺序和调用的责任被规范固定下来。读一个 AUTOSAR 工程时，先找 `EcuM_Init` 和 `StartOS` 在 main 里的位置，再找 BswM 的规则表，整个 ECU 的行为骨架就在这两处。

## 九、实践：跟踪一次启动

在一块运行 AUTOSAR 演示工程的开发板上，用调试器在 `EcuM_Init`、`StartOS`、`EcuM_StartupTwo`、`ComM_RequestComMode` 和 Can 驱动的初始化函数处各设一个断点，记录每个断点的时间戳，画出启动时间线。再找到 BswM 的规则表，看哪条规则触发了通信。

## 十、知识检验

- AUTOSAR 启动的七个阶段各由谁主导？
- EcuM 的状态机有哪几个状态？它为什么不直接决定睡眠？
- BswM 的「规则到动作」是什么意思？
- 通信栈打开的顺序是什么？为什么要从上往下发起？
- 关机时为什么必须等 NvM 写完？
- 多核启动里主核要在什么时候释放从核？要注意哪三个问题？
- 缩短启动时间有哪些手段？

进阶方向：多核启动与从核的启动顺序、启动时间优化、EcuM 的灵活变体（Flex）、BswM 规则的调试方法。
