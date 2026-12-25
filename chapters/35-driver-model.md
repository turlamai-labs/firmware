# 第 35 章 驱动模型——设备树、总线与子系统

> MCU 的驱动是一个函数库，Linux 的驱动是一个「对象」。本章说明 Linux 怎样用设备、驱动、总线三个概念把硬件和代码分开、设备树节点怎样变成一个设备、驱动怎样匹配并探测到它、字符设备怎样把硬件暴露给用户程序，以及 pinctrl、GPIO、I2C、SPI 这些子系统怎样把一类设备的公共逻辑收拢。

第 12 章和第 15 章写的 MCU 驱动是「直接操作寄存器的函数集合」：`uart_init()`、`uart_send()`，由应用直接调用。Linux 驱动不这样组织，因为 Linux 要在一颗内核上支持几百种板子，驱动必须和板子细节解耦。

## 一、设备、驱动、总线

Linux 驱动模型把世界分成三类对象：

- 设备（device）：硬件，有一个名字、一些资源（地址、中断号、时钟）
- 驱动（driver）：代码，知道怎样操作某一类设备
- 总线（bus）：把设备和驱动配对的地方

核心动作是「匹配」：每条总线有一个匹配函数，拿设备和驱动的名字或 `compatible` 字符串比较，一致就调用驱动的探测（probe）函数，把设备交给驱动。设备与驱动分开注册，谁先到都不要紧，后到的那个会触发匹配。

## 二、平台总线与设备树

SoC 内部的外设（串口、I2C 控制器、GPIO 控制器、定时器）没有像 USB 那样可以「枚举」的总线，硬件不会报告自己存在。Linux 为这类设备定义了一条虚拟的总线，叫平台总线（platform bus）。第 31 章的设备树节点在内核启动时被解析，每个有 `compatible` 属性的节点变成一个平台设备，它的 `reg` 变成地址资源，`interrupts` 变成中断资源。

驱动那边是一个 `platform_driver` 结构：

```c
/* Linux driver: a platform driver bound to devices by the compatible string */
static int my_uart_probe(struct platform_device *pdev)
{
    struct my_uart *u = devm_kzalloc(&pdev->dev, sizeof(*u), GFP_KERNEL);
    u->base = devm_platform_ioremap_resource(pdev, 0);          /* map registers */
    u->irq = platform_get_irq(pdev, 0);                          /* fetch the interrupt */
    devm_request_irq(&pdev->dev, u->irq, my_uart_irq, 0, "my-uart", u);
    return 0;
}

static const struct of_device_id my_uart_of_match[] = {
    { .compatible = "fsl,imx6ul-uart" },
    { }
};

static struct platform_driver my_uart_driver = {
    .probe = my_uart_probe,
    .driver = { .name = "my-uart", .of_match_table = my_uart_of_match },
};
module_platform_driver(my_uart_driver);
```

探测函数收到一个已经带着资源的设备，它只做三件事：分配驱动自己的状态结构、把寄存器映射进来、注册中断。板子的地址、中断号来自设备树，驱动代码里一个数字也没有。换一块板子只改设备树，驱动不动。

![配图：设备树节点、平台设备与平台驱动的匹配](../assets/driver-model.svg)

## 三、内核模块

Linux 的驱动通常编译成内核模块（kernel module），一个 `.ko` 文件，可以在运行时装载和卸载。模块的入口是 `module_init` 和 `module_exit` 登记的函数。上面的 `module_platform_driver` 是一个宏，展开后把「注册平台驱动」和「注销平台驱动」放进这两个函数。

模块化的意义：内核本体保持精简，板子用到的驱动才装载；驱动可以单独更新；调试时改一个驱动不用重启整个内核。MCU 世界没有这个概念，所有代码在链接时固定下来。

## 四、pinctrl 与 GPIO 子系统

SoC 的一个引脚往往有多种功能：同一个焊盘可以是 GPIO、I2C 的 SCL、UART 的 TX，由引脚复用寄存器选择。Linux 把这件事拆成两个子系统：

- pinctrl（引脚控制）子系统：管理引脚的复用功能和电气属性（上拉、下拉、驱动强度、开漏）。设备树里每个外设节点用 `pinctrl-0`、`pinctrl-names` 引用它需要的引脚配置，驱动探测时这些配置自动生效
- GPIO 子系统：把「一个引脚当通用输入输出」的操作标准化，驱动用 `gpiod_get`、`gpiod_set_value`、`gpiod_get_value` 访问，不直接写 GPIO 控制器的寄存器

第 15 章 MCU 上配置一个引脚是写几个寄存器；Linux 上是在设备树里声明「我要这个引脚、这个功能」，由子系统代劳。多出来的这层换来的是驱动与芯片无关：同一份 GPIO 子系统接口，在 NXP 和 TI 的芯片上都能用。

## 五、字符设备：把硬件交给用户程序

驱动操作硬件是一半，另一半是让用户程序能用它。最直接的方式是注册一个字符设备（character device）：驱动实现一张 `file_operations` 表，向内核登记一个主设备号和次设备号，然后在 `/dev` 下创建一个设备节点。用户程序 `open` 这个节点，得到一个文件描述符，就可以 `read`、`write`、`ioctl`：

```c
/* Linux user program: talk to a device through its node in /dev */
int fd = open("/dev/my_uart", O_RDWR);
ioctl(fd, MY_UART_SET_BAUD, 115200);
write(fd, "hello", 5);
```

杂项设备（misc device）是字符设备的简化版，主设备号固定为 10，次设备号由内核自动分配，适合只注册一两个节点的简单驱动。更复杂的设备用 `class_create` 和 `device_create` 创建设备类和节点，这样 udev 会在 `/dev` 下自动建出节点，并且按类放到 sysfs 里。

第 34 章讲过，`read` 到达驱动时，驱动可以选择阻塞等待数据。于是用户程序只需要 `read`，数据的到来由中断和等待队列在内核里完成。

## 六、I2C 与 SPI 驱动怎样分层

第 15 章 MCU 上写 I2C 设备驱动，要自己处理起始位、地址、应答、重试。Linux 把 I2C 拆成两层：

- 控制器驱动（adapter driver）：操作 SoC 的 I2C 控制器寄存器，实现「把一组字节发给某个从地址」这个原语。它由芯片厂商提供，一个 SoC 一个
- 设备驱动（client driver）：只关心「这个芯片有哪些寄存器、怎么读写」。它通过内核的 I2C 核心层调用控制器驱动的传输函数，不知道控制器是什么型号

设备树里，I2C 控制器是一个节点，挂在它下面的子节点是从设备，每个子节点带 `reg = <从地址>`：

```c
/* Device tree: an I2C controller with a sensor on address 0x48 */
i2c1: i2c@021a0000 {
    compatible = "fsl,imx6ul-i2c";
    reg = <0x021a0000 0x4000>;
    status = "okay";

    sensor@48 {
        compatible = "vendor,temp-sensor";
        reg = <0x48>;
    };
};
```

内核看到 `sensor@48` 节点，为它创建一个 I2C 客户端设备，匹配到 `vendor,temp-sensor` 的驱动，驱动的探测函数收到这个设备，用 `i2c_smbus_read_byte_data(client, reg)` 读寄存器。SPI 的分层方式一样：控制器驱动（master driver）和设备驱动（spi driver），中间是 SPI 核心层。

## 七、sysfs：内核对象的可视化

`/sys` 目录是 sysfs 文件系统，内核把每个设备、驱动、总线都映射成一个目录和若干属性文件。`/sys/class/gpio` 下是 GPIO，`/sys/bus/platform/devices` 下是所有平台设备，`/sys/kernel/debug` 下是调试信息。用户程序和脚本可以直接读写这些文件来查看或配置内核，很多启动脚本就是这样做的。

## 八、对嵌入式工程师的意义

MCU 驱动的核心是「操作寄存器的函数」；Linux 驱动的核心是「一个被总线匹配到的对象，探测时拿到资源，通过操作表或子系统对外提供服务」。最大的思维转变是：驱动不关心板子，板子由设备树描述；驱动不关心总线细节，总线由控制器驱动处理。写 Linux 驱动的大部分工作是「找到正确的子系统，按它的接口填表」。

## 九、实践：写一个最小的平台驱动

在开发板的内核源码树里，为一个 GPIO 节点写一个平台驱动，探测时点亮 LED。分三步：在设备树里加一个节点，带 `compatible` 和一个 GPIO 引用；写驱动的探测函数，用 `gpiod_get` 取引脚、`gpiod_set_value` 点亮；用 `module_platform_driver` 注册，装载模块后观察 LED。然后故意把 `compatible` 写错，观察内核日志里「设备没有驱动匹配」的提示。

## 十、知识检验

- Linux 驱动模型的三个对象是什么？匹配发生在什么时候？
- 平台设备的资源从哪里来？驱动代码里为什么不该出现硬件地址？
- 内核模块的入口和出口是什么？模块化带来什么好处？
- pinctrl 子系统和 GPIO 子系统各管什么？
- 字符设备怎样把硬件交给用户程序？`file_operations` 表里有哪些函数？
- I2C 驱动分成哪两层？设备树里怎样描述一个 I2C 从设备？
- sysfs 是什么？它有什么用？

进阶方向：Linux 驱动模型的 kobject 与 ktype、设备树的绑定文档、regmap 子系统、设备树覆盖层（overlay）、LDD3（Linux Device Drivers）第三版、内核文档 `Documentation/driver-api`。
