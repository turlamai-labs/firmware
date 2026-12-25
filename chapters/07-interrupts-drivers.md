# 第 7 章 中断与驱动：外设是怎么被软件接管的

> 读完本章，你能说清一个驱动要替应用挡住哪三件事、中断处理函数里哪些事该做哪些事不该做、环形缓冲区怎么解决「中断生产得比任务消费得快」，以及从应用到寄存器之间为什么要分成四五层而不是一层。

第 1 章写过直接操作寄存器的两行代码。一个真正的工程里不会让应用代码到处写这种东西，中间要有一层驱动。这一篇讲驱动是什么、它和中断怎么配合、它上下两边的边界在哪里。

## 驱动是硬件的代理人

驱动的定义可以很简单： **唯一允许碰某个外设寄存器的那段代码**。应用要发一个字节，调 `uart_send_byte(1, 0x55)`，不关心它写的是哪个寄存器；应用要读引脚电平，调 `gpio_read(PIN_A3)`，不知道 MODER 寄存器的存在。

驱动替应用挡住的是三件事：

- **寄存器的细节**：哪一位是什么意思、先写哪个后写哪个、哪些位写 1 才清零
- **时序约束**：外设正在忙的时候不能写、某两个寄存器之间必须隔多少周期、擦除期间不能取指
- **中断和回调**：外设什么时候有事、有事时通知谁

一个判断驱动写得好不好的标准：换一颗芯片，应用代码要不要改。如果应用里出现了 `0x40020000` 或者 `GPIOA->ODR`，驱动就失败了。

## 中断里该做什么

第 5 章说过「中断处理函数应该短到不让别的中断等太久，长到能把这次事件的数据完整取走」。现在把这个原则具体化，以 UART 接收为例，中断里只做三件事：

```c
void USART1_IRQHandler(void)
{
    if (USART1->SR & USART_SR_RXNE) {
        uint8_t ch = (uint8_t)USART1->DR;      /* read clears RXNE */
        ring_push(&g_rx_ring, ch);             /* O(1), never blocks */
        osSemaphoreRelease(g_rx_sem);          /* wake the consumer task */
    }
}
```

读走数据、放进缓冲区、通知消费者。不解析协议，不调用应用回调，不做任何会阻塞或者耗时随数据变化的事。

耗时的处理放到任务里做，叫「下半部」或者「延迟处理」：

```c
void uart_task(void *arg)
{
    for (;;) {
        osSemaphoreAcquire(g_rx_sem, osWaitForever);
        uint8_t ch;
        while (ring_pop(&g_rx_ring, &ch)) {
            protocol_feed(ch);                 /* parsing happens here */
        }
    }
}
```

![配图：FreeRTOS 的中断流程](../assets/freertos-isr-flow.svg)

这个划分的理由是响应时间。中断处理函数执行期间，同优先级和更低优先级的中断都不能响应。CAN 接收中断里如果花 200 微秒解析报文，这期间来的另一个 CAN 中断就延迟 200 微秒。把解析挪到任务里，任务可以被高优先级中断打断，中断延迟就只剩读寄存器那几微秒。

## 环形缓冲区

中断和任务之间交接数据，最常用的结构是环形缓冲区：一段固定大小的数组，一个写指针，一个读指针，写指针追着读指针走，到了末尾绕回开头。

```c
struct ring {
    uint8_t *buf;
    uint32_t size, mask;
    volatile uint32_t head;   /* written by producer only */
    volatile uint32_t tail;   /* written by consumer only */
};

bool ring_push(struct ring *r, uint8_t v)
{
    uint32_t next = (r->head + 1) & r->mask;
    if (next == r->tail) return false;        /* full */
    r->buf[r->head] = v;
    r->head = next;
    return true;
}

bool ring_pop(struct ring *r, uint8_t *v)
{
    if (r->tail == r->head) return false;     /* empty */
    *v = r->buf[r->tail];
    r->tail = (r->tail + 1) & r->mask;
    return true;
}
```

它有两个性质值得注意。一是单生产者单消费者时不需要加锁：生产者只改 `head`，消费者只改 `tail`，两个 32 位的读写本身是原子的。二是 `size` 取 2 的幂，用位与代替取模，在没有除法器的 MCU 上快很多。

环形缓冲区解决的是「中断生产得比任务消费得快」的问题，解法是用空间换时间：缓冲区够大，任务偶尔慢一点也不会丢。它不能解决「生产持续快于消费」，那时缓冲区满，只能丢数据并计数，这个计数是后面诊断故障码的来源。

## DMA：让搬运不经过 CPU

UART 一字节一字节中断，1 Mbit/s 下每 10 微秒一次中断，CPU 的中断负担已经不小。以太网、ADC 高速采样、SPI Flash 读写的数据量更大，靠中断逐字节搬运不现实。

DMA（Direct Memory Access）控制器是总线上的另一个主设备。软件告诉它「从 USART1 的数据寄存器读到这块内存，读满 64 字节后中断我」，它就自己盯着，CPU 可以去做别的事。它在中断里只出现一次：传完了。

DMA 带来的新问题是缓存一致性。Cortex-M7 有数据缓存，DMA 直接写内存，CPU 可能读到缓存里的旧数据。解法是 DMA 使用的缓冲区要么放在非缓存区域，要么在读写前后手动清理或失效缓存。AUTOSAR 的 MCAL 对应用隐藏了这件事，自己写驱动时必须处理。

## 回调：驱动怎么通知多个使用者

一个 CAN 报文到了，可能通信栈要它、诊断栈要它、网关要它。驱动不应该知道这些使用者是谁，于是有了回调注册：

```c
typedef void (*can_rx_cb)(uint8_t hw_obj, const uint32_t id, const uint8_t *data, uint8_t len);

void CanIf_RegisterRxCallback(uint8_t hw_obj, can_rx_cb cb);
```

驱动在初始化时收集一张「哪个硬件对象来了报文调哪个函数」的表，收到报文时查表调用。这样驱动只依赖一个函数指针类型，不依赖任何上层模块；上层换了，驱动不动。

回调在驱动里的位置有讲究：是在中断里直接调，还是在中断里置标志、在任务里调。前者快，但回调里做的事算进了中断时间；后者慢一点，但回调可以阻塞。CAN 驱动通常在前者（回调只是把报文放进上层队列），诊断和协议处理在后者。

## 从寄存器到应用有几层

把这一篇的内容叠起来，从一个应用的 `Adc_ReadGroup()` 到 ADC 的寄存器，中间大致是：

| 层 | 职责 | 裸机工程里 | AUTOSAR 里 |
| --- | --- | --- | --- |
| 应用 | 要一个采样值 | 应用代码 | SWC |
| 硬件抽象 | 用逻辑通道号，不知道引脚 | 自己写的 `bsp_adc.c` | IoHwAb |
| 外设抽象 | 通道、组、队列，不知道寄存器 | 自己写的 `adc_drv.c` | Adc（MCAL） |
| 寄存器 | 操作具体地址 | CMSIS 头文件 | Adc（MCAL） |
| 硬件 | | | |

![配图：从引脚到应用的 IO 抽象阶梯](../assets/arch-io-stack.svg)

裸机工程通常把中间三层合成一两个文件，AUTOSAR 把它们拆开。拆开的理由是分工：寄存器层由芯片厂商写，外设抽象层也由芯片厂商写但接口是标准化的，硬件抽象层由 Tier1 按板子写，应用由 OEM 或算法供应商写。每层只依赖下一层的接口，于是换芯片只换最下面两层。

下一章讲三条板级总线。它们是这一章的驱动最常打交道的对象，也是新手最容易「会用不会选」的地方。