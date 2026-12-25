# 第 13 章 FBL 与刷写：APP 是怎么被换掉的

> 读完本章，你能画出 FBL、APP、标定区的 Flash 分区图，按顺序写出一次 UDS 刷写的服务序列，说清刷写过程中「哪两层 CRC 各自防什么」，以及 A/B 分区怎样做到升级失败不变砖。

一台能刷写的 ECU 的 Flash 里至少有两个程序：FBL（Flash Bootloader）和 APP。APP 是功能代码，FBL 是「负责把 APP 换掉」的那个程序。这一篇讲 FBL。

## FBL 的职责

上电后硬件从 Flash 起始地址取指，那里放的是 FBL。FBL 做三件事，按顺序：

1. 初始化最小一组硬件：时钟、看门狗、一条通信通道（CAN 或者以太网）
2. 判断「该留在 FBL 还是跳到 APP」
3. 要么跳过去，要么留在 FBL 里接收新固件

这个「判断」是 FBL 的核心。判断依据有几个：

- APP 区是否有效：头部里的 CRC 和实际算出来的是否一致，签名是否验过
- 上一次复位的原因：如果是 APP 请求复位进 FBL（它收到了刷写指令），就留在 FBL
- 外部请求：诊断仪正在发 `10 02` 进编程会话，或者在一个短暂的时间窗口内总线上有刷写请求
- 一个「编程标志」：APP 收到 `10 02` 后，往 NvM 或者一个 RAM 标志里写下「下次进 FBL」，然后复位

![配图：启动时的决策流程](../assets/sbl-boot-decision-flowchart.svg)

最后一条有一个时间窗口的问题：FBL 不知道诊断仪什么时候会发请求，又不能一直等。常见的做法是 FBL 启动后等几百毫秒，这期间收到 `10 02` 就留下，收不到就跳 APP。这就是刷写时「诊断仪要先让 ECU 复位、再立刻发请求」的原因。

## 跳转：手工复现一次复位

第 2 章讲过硬件复位时做的两步：读栈指针、读入口地址、跳。APP 不在 Flash 起始地址，FBL 要对它手工做一遍：

```c
#define APP_BASE  0x08010000u

static void jump_to_app(void)
{
    typedef void (*entry_t)(void);
    const uint32_t *vt = (const uint32_t *)APP_BASE;

    /* 1. stop everything FBL started: systick, nvic, pending bits, peripherals */
    disable_fbl_interrupts_and_peripherals();

    /* 2. relocate the vector table (Cortex-M3 and later) */
    SCB->VTOR = APP_BASE;
    __DSB();
    __ISB();

    /* 3. load APP stack pointer, then jump to its reset handler */
    uint32_t   sp = vt[0];
    entry_t entry = (entry_t)vt[1];
    __set_MSP(sp);
    entry();                 /* no C call after MSP change */
    for (;;) { }
}
```

四个顺序都有理由。先关中断，因为向量表还没切换，任何残留中断会跳进 FBL 的处理函数。重定位向量表，让之后的硬件查表去 APP 那里。设 MSP 以后不再调用任何 C 函数，因为新栈里的内容是上一轮的残留，压栈帧会写脏。跳过去以后，APP 的 `Reset_Handler` 搬自己的 `.data`、清自己的 `.bss`、进自己的 main，APP 完全不知道自己是被 FBL 叫醒的。

## 刷写序列

诊断仪刷一台 ECU 的标准流程，用第 11 章的服务号表示：

| 步骤 | 请求 | 含义 |
| --- | --- | --- |
| 1 | `10 02` | 进编程会话，ECU 复位进 FBL 或停留在 FBL |
| 2 | `27 01` / `27 02` | 安全访问解锁 |
| 3 | `2E F1 84 <fingerprint>` | 写指纹（谁、什么时候、刷的什么） |
| 4 | `31 01 FF 00` | 例程：擦除 APP 区 |
| 5 | `34 <addr> <len>` | 请求下载，ECU 回最多一次能收多少字节 |
| 6 | `36 <data>` | 传数据，反复多次直到传完 |
| 7 | `37` | 传输结束 |
| 8 | `31 01 FF 01` | 例程：校验完整性 |
| 9 | `31 01 FF 02`（可选） | 例程：校验签名 |
| 10 | `10 01` | 回默认会话，ECU 复位，跳新 APP |

![配图：UDS 刷写流程](../assets/uds-flash-flow-fig01.svg)

第 4 步擦除花的时间最长：一个 1 MB 的 APP 区按 128 KB 扇区擦，8 次擦除共几百毫秒到几秒。这期间 FBL 要喂看门狗，并且 CanTp 的 P2 计时要用 `0x78` 延长。

第 5 到 7 步传的是 HEX 或者 S19 解析出来的地址加数据。FBL 按地址写 Flash，但 Flash 只能从 1 写成 0，所以写入之前对应扇区必须已经擦过。写入时还要校验：写完一个字回读比对，防止写入失败。

## 两层 CRC

第 8 步的「校验完整性」和传输过程中 CanTp 的 CRC 是两回事：

- **传输层校验**：CAN 帧的 CRC 字段由硬件算，保证每一帧在总线上没出错。它只管 8 个字节
- **映像层校验**：整个 APP 映像的 CRC，存在 APP 头部或者由诊断仪在第 8 步下发。FBL 用收到全部数据算一遍，和期望值比对。它管的是「刷完了，整份是不是对」

刷写中途掉电，传输层校验不会报错，因为每一帧都是好的，但映像不完整，映像层校验会对不上。FBL 据此判定 APP 无效，下次上电留在 FBL 等重刷。

## A/B 分区

单 APP 区的问题是：刷到一半掉电，APP 没了，只能进 FBL 重刷。FBL 还在，所以不会变砖，但车在这个状态下不能用。要做到「升级失败也能继续用」，需要两个 APP 区：

```text
Flash:
  [ FBL ][ APP A ][ APP B ][ 标定区 ][ NvM ]
```

当前跑 A，升级时写 B。B 写完校验通过，FBL 把「活动分区」标志从 A 改成 B，复位后跑 B。B 校验不过，标志不改，继续跑 A。回滚就是把标志改回去。

![配图：16 MB Flash 的分区图](../assets/flash-16mb-partition-map.svg)

代价是 Flash 要放两份 APP，这在几 MB 的 MCU 上很贵。所以 A/B 常见于有外置 Flash 或者 Flash 富余的 ECU，比如域控制器和带以太网的节点；资源紧的 ECU 用单 APP 区加 FBL，接受「升级失败要重刷」。

## PBL 与 SBL

FBL 自身也会改：刷写协议变了、要支持新的签名算法、修一个 bug。如果 FBL 只有一份，升级 FBL 本身就有变砖风险。于是把 FBL 再分两级：

- **PBL**（Primary Bootloader）：极小，只做硬件最小初始化、校验 SBL、跳转。出厂后永不更新
- **SBL**（Secondary Bootloader）：跑完整的 UDS 刷写流程，可以被升级。升级 SBL 时由 PBL 校验新 SBL 的签名，再跳过去

![配图：FBL 的架构](../assets/fbl-architecture-fig01.svg)

这样 FBL 的升级变成「SBL 的升级」，底线由 PBL 守着。第 14 章讲 PBL 凭什么相信 SBL、FBL 凭什么相信 APP，那就要讲签名和信任链。