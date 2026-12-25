# 第 3 章 C 程序在启动过程中到底做了什么：进入 main 之前的那几十行

> 读完本章，你能按顺序写出 `Reset_Handler` 里必做的四件事，解释一个全局变量为什么上电后是 0、一个初始化成非零值的全局变量为什么要同时占 Flash 和 RAM，以及 main 返回之后会发生什么。

上一篇结束时，PC 已经跳到了 `Reset_Handler`。这是你的程序里第一段真正执行的代码，通常是一段几十行的汇编文件，名字叫 `startup_stm32xxxx.s` 或者 `crt0.s`。很多人从没打开过它，因为芯片厂商已经写好了。但它是理解「C 程序在启动过程中到底干了什么」的唯一入口，而且顺序一旦写错，程序会在很远的地方出现莫名其妙的错误。

## C 语言假设了一个它自己不会搭建的环境

先想一个问题：C 标准规定，一个没有显式初始化的全局变量，值是 0。

```c
int counter;          /* value must be 0 when main starts */
int limit = 100;      /* value must be 100 when main starts */
```

这两条是 C 语言的承诺，但 CPU 不认识 C 标准。上电时 RAM 里的内容是随机的，Flash 里只有编译出来的镜像。所以「counter 等于 0」和「limit 等于 100」这两件事，必须有某段代码在 main 之前把它们做出来。这段代码就是启动代码。

C 语言还假设了另外两件事：栈指针有效，堆可用。栈指针上一篇已经由硬件设置了；堆则要看启动代码或运行库有没有初始化它。

所以 `Reset_Handler` 的任务只有一个： **把 C 语言假设的环境在硬件上真正搭出来**。它分四步。

## 第一步：把 .data 从 Flash 搬到 RAM

`int limit = 100;` 这个变量在运行时要能被修改，所以必须住在 RAM。但 RAM 掉电就没，这个 100 只能存在 Flash 里。于是编译器和链接器做了这样的安排：变量在 RAM 里有它的运行地址（VMA），同时在 Flash 里有一份它的初始值的副本（LMA）。启动代码的任务就是把这份副本从 Flash 复制到 RAM。

链接脚本会给这段副本的起止位置定义几个符号，启动代码按符号搬：

```asm
/* Copy .data section from Flash (LMA) to RAM (VMA) */
    ldr   r0, =_sdata      /* RAM start of .data   */
    ldr   r1, =_edata      /* RAM end of .data     */
    ldr   r2, =_sidata     /* Flash start of .data copy */
copy_data:
    cmp   r0, r1
    bcs   done_data
    ldr   r3, [r2], #4
    str   r3, [r0], #4
    b     copy_data
done_data:
```

三个符号的含义：

- `_sdata`、`_edata`：`.data` 段在 RAM 里的起止地址，由链接脚本的 `MEMORY` 决定
- `_sidata`：`.data` 段初始值在 Flash 里的起始地址，链接脚本里紧跟在 `.text` 后面

这段代码执行完，`limit` 才真正等于 100。这也解释了一个常被问到的现象：为什么初始化为非零值的全局变量「占了两份空间」。Flash 里一份是初始值，RAM 里一份是运行时的值。把大的常量表写成 `const` 就只占 Flash，因为 `const` 变量不需要在运行时被修改，VMA 和 LMA 可以都在 Flash。

![配图：VMA 与 LMA](../assets/linker-loader-vma-lma.svg)

## 第二步：把 .bss 清零

没有初始化的全局变量、初始化为 0 的全局变量、静态变量，编译器把它们放进 `.bss` 段。链接器不给 `.bss` 在 Flash 里留任何副本，只记录它的大小。启动代码把这一段 RAM 全部写 0：

```asm
/* Zero the .bss section */
    ldr   r0, =_sbss
    ldr   r1, =_ebss
    movs  r2, #0
zero_bss:
    cmp   r0, r1
    bcs   done_bss
    str   r2, [r0], #4
    b     zero_bss
done_bss:
```

这就是 `int counter;` 上电后为 0 的真正原因：不是 C 语言「让它」为 0，是启动代码把那段 RAM 擦干净了。一个直接后果是：如果你在启动代码里忘了清 `.bss`，或者在清零之前就调用了某个用到全局变量的函数，那些变量的值就是上电时 RAM 里的随机数，而且每次可能不同。这类 bug 的表现是「有时能跑有时不能」，极难定位。

## 第三步：调用 C++ 全局构造函数和运行库初始化

如果是纯 C 工程，这一步几乎为空。如果是 C++ 工程，所有全局对象的构造函数都要在 main 之前执行，编译器把这些构造函数的地址收集到一个数组里，启动代码调用 `__libc_init_array` 逐个执行。newlib 还会在这里初始化 stdio 的一些状态，比如 stdin、stdout、stderr 的缓冲区。

嵌入式工程里要慎用全局对象的构造函数：它在你没有任何调试手段的时候执行，构造顺序跨编译单元不确定，而且它会悄悄把 `.data` 和构造函数表撑大。很多 AUTOSAR 和功能安全项目的编码规范直接禁止非平凡构造函数的全局对象。

## 第四步：设置堆，跳进 main

前三步做完，C 语言需要的环境就齐了。启动代码最后调用 `main`：

```c
void Reset_Handler(void)
{
    SystemInit();          /* clocks, before anything that depends on them */
    copy_data();
    zero_bss();
    __libc_init_array();
    main();
    for (;;) { }           /* main must never return */
}
```

如果工程用 `malloc`，还要在这里初始化堆。GCC 用 newlib 时，`malloc` 底层调用一个叫 `_sbrk` 的函数向系统要内存，嵌入式上没人替你实现它，要自己写：从一个由链接脚本定义的堆起点开始，每次把一个静态指针往前挪，挪到堆末尾就返回失败。堆的大小在链接脚本里写死，通常几 KB 到几十 KB。功能安全项目一般禁止 `malloc`，原因在第 17 章讲。

`main` 返回之后没有地方可去。硬件上电只做了一次「跳到 `Reset_Handler`」，没有「调用者」等着 main 返回。所以 `main` 返回后启动代码通常进入一个死循环，或者触发复位。更稳妥的做法是直接把 `main` 写成永远不返回的循环。

## 顺序为什么不能换

把这四步的依赖关系列出来，顺序就是唯一的：

1. `SystemInit` 必须最先，因为后面的代码可能依赖时钟（比如访问需要特定时钟的外设，或者 Flash 等待周期还没配置时高频取指会出错）
2. 搬 `.data` 和清 `.bss` 必须在任何 C 代码使用全局变量之前
3. 构造函数必须在 main 之前，因为 main 可能用到全局对象
4. 堆必须在第一次 `malloc` 之前初始化

实际工程里见过的问题：在 `SystemInit` 里用了全局变量当临时存储（此时 `.bss` 还没清，变量里是随机数）；先调了 `__libc_init_array` 再搬 `.data`（构造函数读到的初始值是旧的）；堆起点和栈顶留重了（栈向下长，堆向上长，碰到一起就互相破坏）。

## 不同工具链，同一套步骤

GCC 的启动文件叫 `startup_xxx.s`，IAR 的叫 `cstartup_m.icf` 配合 `__low_level_init` 和 `__iar_program_start`，TASKING 的叫 `cstart.c` 配合 LSL 里的 `__START`。名字都不一样，打开后看到的都是这四步。芯片厂商的例程里都有，移植 RTOS 或者自己做 FBL 时，要确认自己用的是哪一份，以及它有没有被某处的 `#pragma` 改掉。

这一章结束时，程序已经进入 main，C 语言的环境成立了。下一章往回看一步：这些 `.data`、`.bss`、`_sidata`、堆和栈的地址，是谁决定的。答案是链接脚本，一个嵌入式工程师迟早要自己写一遍的文件。