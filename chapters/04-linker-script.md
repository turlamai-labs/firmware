# 第 4 章 链接脚本与 Flash 分区：软件在内存里的形状是谁决定的

> 读完本章，你能读懂一份 GNU ld 链接脚本，说清 VMA 与 LMA 的区别、向量表为什么必须用 KEEP 保护、MAP 文件该看哪几行，以及 FBL 和 APP 两个独立映像是怎样靠两份链接脚本各自钉在 Flash 里的。

上一篇的启动代码里有四个不知道从哪来的符号：`_sdata`、`_edata`、`_sidata`、`_sbss`、`_ebss`，还有栈顶和堆的边界。它们不是 C 代码定义的，是链接脚本定义的。这一篇讲链接脚本：一个决定「程序在 Flash 和 RAM 里长什么形状」的文件。

## 链接器在做什么

编译器把每个 `.c` 文件编译成 `.o`，每个 `.o` 里有代码段 `.text`、已初始化数据段 `.data`、未初始化数据段 `.bss`，以及一张符号表：这个文件定义了哪些函数和变量，引用了哪些没定义的符号。

链接器把所有 `.o` 和库文件合起来，做三件事：

1. **空间分配**：决定每个段放在输出映像的哪个位置，这是链接脚本控制的
2. **符号解析**：把每个未定义的引用对应到某个 `.o` 里的定义，找不到就报 undefined reference
3. **重定位**：现在所有符号都有了最终地址，把代码里所有「引用某个地址」的地方改成真实地址

链接脚本只管第一步，但第一步决定了后面两步的结果。地址分配错了，程序能链接成功，但烧进芯片跑不起来。

![配图：编译、链接、装载的流水线](../assets/linker-loader-compile-pipeline.svg)

## 一份最小的链接脚本

下面是能跑在 STM32F4 上的一份精简链接脚本，去掉所有装饰后只剩骨架：

```ld
/* Minimal linker script: 1MB flash, 128KB RAM */
MEMORY
{
    FLASH (rx)  : ORIGIN = 0x08000000, LENGTH = 1024K
    RAM   (rwx) : ORIGIN = 0x20000000, LENGTH = 128K
}

ENTRY(Reset_Handler)

_estack = ORIGIN(RAM) + LENGTH(RAM);   /* stack grows down from top */

SECTIONS
{
    .isr_vector : {
        KEEP(*(.isr_vector))
    } > FLASH

    .text : {
        *(.text*)
        *(.rodata*)
        . = ALIGN(4);
    } > FLASH

    .data : {
        _sdata = .;
        *(.data*)
        . = ALIGN(4);
        _edata = .;
    } > RAM AT> FLASH
    _sidata = LOADADDR(.data);

    .bss : {
        _sbss = .;
        *(.bss*)
        *(COMMON)
        . = ALIGN(4);
        _ebss = .;
    } > RAM
}
```

三个部分各管一件事。

**MEMORY** 告诉链接器有哪些存储区域、起点和大小，这和第 1 章的地址表一一对应。`rx`、`rwx` 是属性，链接器用它防止把可写的数据放进只读区域。

**ENTRY 和符号赋值** 定义入口点，以及启动代码要用的几个地址。`_estack` 放在 RAM 顶端，因为 Cortex-M 的栈向低地址增长。

**SECTIONS** 是主体：输入段怎么合并成输出段，输出段放到哪个区域。

## VMA 与 LMA

`.data` 那一行的 `> RAM AT> FLASH` 是整份脚本里最需要理解的一处。它给了 `.data` 两个地址：

- **VMA**（Virtual Memory Address），运行地址：`.data` 在 RAM 里，因为变量要能改
- **LMA**（Load Memory Address），加载地址：`.data` 的初始值副本在 Flash 里，因为 RAM 掉电就没了

`_sdata` 到 `_edata` 是 VMA 范围，`_sidata = LOADADDR(.data)` 取的是 LMA。上一篇的搬运代码就是把 Flash 里 `_sidata` 开始、长度为 `_edata - _sdata` 的那段，复制到 RAM 的 `_sdata` 处。

只有 `.data` 需要 VMA 和 LMA 不同。`.text` 和 `.rodata` 两者都在 Flash，`.bss` 不占 Flash。如果有程序需要在 RAM 里运行（比如擦写 Flash 期间不能从 Flash 取指，擦写函数必须先搬到 RAM），就会再遇到一次 `AT>`，第 9 章会讲。

![配图：VMA 与 LMA](../assets/linker-loader-vma-lma.svg)

## KEEP：别让链接器删掉向量表

`.isr_vector` 用 `KEEP` 包着，原因是链接器的垃圾回收机制。加 `--gc-sections` 选项后，链接器会删掉所有「没有任何代码引用到」的段，以此缩小映像。向量表没有被任何代码引用，它是由硬件在复位时直接读取的。没有 `KEEP`，链接器会认为它没用并删掉，映像里 Flash 开头变成一片空，上电后 CPU 读到的栈指针和入口地址都是 0。

类似的还有中断处理函数。如果某个中断的处理函数只在向量表里出现，代码里没人调用它，`-ffunction-sections` 加 `--gc-sections` 也可能把它删掉。向量表里那一项指向的地址就变成了 0 或者一个默认的死循环函数。

## MAP 文件：链接结果的账本

链接器加 `-Wl,-Map=output.map` 会输出一份 MAP 文件，记录每个输入段被放到了哪里、每个符号的最终地址、每个内存区域用了多少。调试下面三类问题时它是第一手材料：

- 栈溢出或者 RAM 不够：看 MAP 末尾的 `Memory Configuration`，各区域用了百分之多少
- 某个函数为什么在 RAM 里跑：查它的地址落在哪个区域
- 链接报 `region RAM overflowed`：看是哪个段异常大，通常是某个大数组或者栈设置过大

## 从 ELF 到烧进芯片

链接器的输出是一个 ELF 文件，里面有段、有地址、还有调试信息。调试器认得它，可以下载、打断点、看源码。但烧录工具和 Bootloader 要的是更简单的格式：

| 格式 | 内容 | 用在哪 |
| --- | --- | --- |
| BIN | 纯粹的字节序列，不含地址 | FBL 接收升级包，地址由接收方决定 |
| HEX / S19 | 带地址的记录，文本格式 | 量产烧录器、诊断仪 |
| ELF | 段、地址、符号、调试信息 | 调试器 |

FBL 刷写时收到的通常是 HEX 或 S19，因为里面带了地址，FBL 知道该写到 Flash 的哪里。OTA 下发的包通常是 BIN 加一个头部，头部里写了起始地址和 CRC，这样接收方不用解析文本格式。

## 两个映像：FBL 和 APP

现在把这台 ECU 的 Flash 分成两块：低地址一块给 FBL，高地址一块给 APP。它们是两个完全独立的工程，各自编译、各自链接、各自有一份链接脚本、各自的向量表、各自的 `Reset_Handler`。

```ld
/* app.ld: the application image starts after the bootloader */
MEMORY
{
    FLASH (rx)  : ORIGIN = 0x08010000, LENGTH = 896K
    RAM   (rwx) : ORIGIN = 0x20000000, LENGTH = 128K
}
```

FBL 的链接脚本 `ORIGIN = 0x08000000`，APP 的 `ORIGIN = 0x08010000`，两个长度加起来不超过 Flash 总大小。上电时硬件从 0x08000000 取指，跑的是 FBL；FBL 校验完 APP，手工做一次「读栈指针、读入口、跳转」，APP 就从自己的 `Reset_Handler` 开始跑。两份映像在 Flash 里互不重叠，APP 怎么刷坏都不会碰到 FBL。

![配图：Flash 分区](../assets/linker-loader-flash-partition.svg)

这就是第 13 章要展开的 FBL 架构的全部地基。地基之外只剩一个问题：FBL 凭什么相信 APP 是完整的、没被篡改的。这个问题的答案分两半，CRC 校验在刷写里讲，签名验签在安全启动里讲。

## 其他工具链的写法

IAR 不用 ld 脚本，用 `.icf` 文件，语法不同，`place in region` 对应 `> REGION`，`initialize by copy` 对应 `AT>`。Keil 用 scatter 文件，`LR_IROM1` 定义加载域，`ER_IROM1` 定义执行域，加载域和执行域分开就是 LMA 和 VMA。TASKING 用 LSL，它多了一层「派生内存」的概念，用来描述多核和分段 Flash。四家的语法互不兼容，要表达的内容完全一样：有哪些区域、每个段放哪里、哪里需要副本。

读别人的工程时，先找这个文件。它会告诉你 Flash 怎么分区、栈和堆有多大、有没有把代码放进 RAM。这些信息比任何设计文档都可靠，因为它们是真正被链接器执行的。

下一章从链接脚本回到运行中的程序：进入 main 之后，没有任何操作系统的程序是什么样子，以及看门狗怎样反过来决定了主循环的写法。