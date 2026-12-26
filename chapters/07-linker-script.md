# 第 7 章 链接脚本与 Flash 分区——程序的形状是谁定的

> 启动代码里搬运数据用的 `_sdata`、`_sidata`、`_sbss`，栈顶和堆的边界，都不来自 C 代码，而来自链接脚本。本章读懂一份最小链接脚本，说明运行地址与加载地址的区别，以及 FBL 和 APP 两个映像怎样各自固定在 Flash 里。

第 3 章的启动代码里有几个不知从何而来的符号：`_sdata`、`_edata`、`_sidata`、`_sbss`、`_ebss`，还有栈顶和堆的边界。它们不是 C 代码定义的，而是链接脚本定义的。链接脚本是决定程序在 Flash 和 RAM 里呈现什么形状的文件，也是读别人的工程时最值得先找的文件。

## 一、一份最小的链接脚本

下面是能运行在 STM32F4 上的一份精简链接脚本，去掉所有装饰后只剩骨架：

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

三个部分各管一件事。`MEMORY` 告诉链接器有哪些存储区域、起点和大小，这与第 1 章的地址表一一对应；`rx`、`rwx` 是属性，链接器用它防止把可写的数据放进只读区域。`ENTRY` 和符号赋值定义入口点以及启动代码要用的几个地址，`_estack` 放在 RAM 顶端，因为 Cortex-M 的栈向低地址增长。`SECTIONS` 是主体，描述输入段怎样合并成输出段、输出段放到哪个区域。

## 二、运行地址与加载地址

`.data` 那一行的 `> RAM AT> FLASH` 是整份脚本里最需要理解的一处。它给了 `.data` 两个地址：

- 运行地址（Virtual Memory Address，VMA）：`.data` 在 RAM 里，因为变量要能被修改
- 加载地址（Load Memory Address，LMA）：`.data` 的初始值副本在 Flash 里，因为 RAM 掉电即失

`_sdata` 到 `_edata` 是运行地址范围，`_sidata = LOADADDR(.data)` 取的是加载地址。第 3 章的搬运代码就是把 Flash 里从 `_sidata` 开始、长度为 `_edata - _sdata` 的那段内容，复制到 RAM 的 `_sdata` 处。

只有 `.data` 需要运行地址和加载地址不同。代码段和只读数据两者都在 Flash，`.bss` 不占 Flash。如果程序需要在 RAM 里运行（例如擦写 Flash 期间不能从 Flash 取指，擦写函数必须先搬到 RAM），就会再遇到一次 `AT>`。

![配图：VMA 与 LMA](../assets/linker-loader-vma-lma.svg)

## 三、用 KEEP 保护向量表

`.isr_vector` 用 `KEEP` 包着，原因在于链接器的垃圾回收机制。加上 `--gc-sections` 选项后，链接器会删掉所有没有被任何代码引用的段，以此缩小映像。向量表没有被任何代码引用，它是由硬件在复位时直接读取的。没有 `KEEP`，链接器会认为它没有用并删掉，映像里 Flash 开头变成一片空白，上电后 CPU 读到的栈指针和入口地址都是 0。

中断处理函数有同样的问题。如果某个中断的处理函数只在向量表里出现，代码里没有人调用它，`-ffunction-sections` 配合 `--gc-sections` 也可能把它删掉，向量表里那一项指向的地址就变成了 0 或一个默认的死循环函数。

## 四、栈和堆

链接脚本只定义栈顶和堆的边界，栈本身不占 Flash，也不在 `.bss` 里，它只是 RAM 顶端向下增长的一块区域。堆在 `.bss` 之后向上增长。两者之间留出的空间就是它们可以共同使用的 RAM。`-u _sassert_stack`、`--defsym` 或链接脚本里的 `ASSERT(...)` 可以在链接时检查「栈顶减去堆末尾」是否大于某个下限，把栈溢出从运行时问题变成链接时问题。

```ld
._user_heap_stack :
{
    . = ALIGN(8);
    PROVIDE(end = .);
    . = . + _Min_Heap_Size;     /* 0x200 by default */
    . = . + _Min_Stack_Size;    /* 0x400 by default */
    . = ALIGN(8);
} > RAM
```

这是 ST 例程里的写法：在 RAM 末尾预留最小堆和最小栈，如果 `.bss` 之前的段把它们挤掉，链接器会报错。量产工程里通常会把 `_Min_Stack_Size` 按实测的最深调用路径再乘以裕量设置。

## 五、两个映像：FBL 和 APP

现在把这台 ECU 的 Flash 分成两块：低地址一块给 FBL，高地址一块给 APP。它们是两个完全独立的工程，各自编译、各自链接、各有一份链接脚本、各自的向量表和复位处理函数。

```ld
/* app.ld: the application image starts after the bootloader */
MEMORY
{
    FLASH (rx)  : ORIGIN = 0x08010000, LENGTH = 896K
    RAM   (rwx) : ORIGIN = 0x20000000, LENGTH = 128K
}
```

FBL 的链接脚本 `ORIGIN = 0x08000000`，APP 的 `ORIGIN = 0x08010000`，两者长度之和不超过 Flash 总大小。上电时硬件从 `0x08000000` 取指，运行的是 FBL；FBL 校验完 APP，手工完成一次「读栈指针、读入口、跳转」，APP 就从自己的复位处理函数开始运行。两份映像在 Flash 里互不重叠，APP 怎样刷新都不会碰到 FBL。

![配图：Flash 分区](../assets/linker-loader-flash-partition.svg)

除了 FBL 和 APP，一台车规 ECU 的 Flash 通常还有几块：标定区存放可写的参数，第 48 章讨论；持久化数据区由 Fee 管理，第 16 章讨论；密钥区由 HSM 保护，第 22 章讨论。它们的地址都写在链接脚本或配置文件里，是整份软件在 Flash 里的地图。

![配图：16 MB Flash 的分区图](../assets/flash-16mb-partition-map.svg)

## 六、其他工具链的写法

IAR 不用 ld 脚本，用 `.icf` 文件，语法不同，`place in region` 对应 `> REGION`，`initialize by copy` 对应 `AT>`。Keil 用分散加载文件（scatter file），`LR_IROM1` 定义加载域，`ER_IROM1` 定义执行域，加载域和执行域分开就是加载地址和运行地址。TASKING 用 LSL，它多了一层「派生内存」的概念，用来描述多核和分段 Flash。四家的语法互不兼容，要表达的内容完全一样：有哪些区域、每个段放在哪里、哪里需要副本。

读别人的工程时，先找这个文件。它会告诉你 Flash 怎样分区、栈和堆有多大、有没有把代码放进 RAM。这些信息比任何设计文档都可靠，因为它们是真正被链接器执行的。

## 七、读 MAP 文件：链接结果的长相

链接脚本描述的是「想要什么形状」，MAP 文件记录的是「实际成了什么形状」。链接器加 `-Map=app.map` 就会生成它，内容分三块：

- 内存映像：每个区域的起点、长度、已用和未用。链接报错 `region 'FLASH' overflowed by N bytes` 时，先看这一块，知道差多少
- 段的归属：每个输入段来自哪个目标文件、被放进了哪个输出段、地址是多少。要查「这个大数组为什么进了 RAM」，在这里找它的名字
- 符号表：按地址排列的全局符号和它们的大小。配合编译器的 `-fstack-usage`，还能得到每个函数的栈帧大小，最大的几个相加就是最坏栈深度的估计

读 MAP 的习惯是把三个数字对上：`.text` 加 `.data` 的 Flash 占用、`.data` 加 `.bss` 的 RAM 占用、栈顶到 `.bss` 末尾的剩余空间。三者任何一个在版本之间跳变，就回到段归属里找原因，通常是某个 `const` 没加 `const`、某个大缓冲区从堆改成了静态数组、或者某个库被整个链了进来。

## 八、实践：改一次分区

在一份最小工程的链接脚本里，把 RAM 长度减少到比 `.data` 加 `.bss` 还小，观察链接器的报错信息；再恢复长度，把 `_estack` 改到 RAM 中间，观察程序在什么情况下出错。最后用 `arm-none-eabi-objdump -h` 查看生成的 ELF，核对各段的地址与脚本一致。

## 九、知识检验

- 链接脚本的 `MEMORY` 和 `SECTIONS` 各定义什么？
- `.data` 为什么需要运行地址和加载地址？哪些段不需要？
- 向量表为什么必须用 `KEEP` 保护？
- 栈和堆在链接脚本里怎样定义？怎样在链接时检查栈空间？
- FBL 和 APP 各自的链接脚本有哪些地址必须互相约定？

进阶方向：分散加载文件与 ICF 语法、多核的内存区域划分、ASSERT 在链接脚本中的用法、RAM 执行函数的写法。
