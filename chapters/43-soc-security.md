# 第 43 章 SoC 的安全架构——TrustZone、TEE 与密钥

> 第 22 章的安全启动在 MCU 上靠 HSM；SoC 上的密钥和敏感运算放在哪里？本章说明 ARM TrustZone 怎样把一颗芯片分成安全世界与普通世界、TEE（可信执行环境）怎样让普通世界的应用请求安全运算、密钥怎样注入与派生、SoC 的安全启动链与 MCU 有什么不同，以及 HSM 与 TEE 在域控制器里怎样分工。

## 一、问题：普通世界里没有藏身之处

Linux 是一个庞大的通用系统，驱动、库、应用几百个进程共享内核。把私钥、证书、车辆密钥放在普通世界的文件里，一个被攻破的 root 进程就能读走；把它们放进内核，内核模块有漏洞也一样。SoC 需要一块普通世界无法访问的区域，以及一段运行在里面、规模很小的代码。

## 二、TrustZone：一个比特分出两个世界

ARM 的 TrustZone 在总线上加一个安全位（NS bit）。CPU 处于安全状态时发出的访问带安全位，只能访问标记为安全的内存与外设；处于非安全状态时，访问安全区域的尝试被总线拒绝。于是同一颗芯片里有两套世界：

- 安全世界（secure world）：运行一段小而专用的固件，有自己的内存、自己的外设（例如安全定时器、密码加速器）
- 普通世界（normal world）：运行 Linux、Hypervisor、所有应用

两个世界之间的切换只能通过一条特殊指令（`smc`）进入安全世界的入口，由安全世界决定是否提供服务。普通世界不能直接读安全内存，也不能伪造一次 `smc` 让安全世界替它执行任意代码——入口只接受预定义的服务号。

![配图：安全世界与普通世界的分工](../assets/trustzone-worlds.svg)

这与第 41 章 Hypervisor 的隔离不同：Hypervisor 用第二级页表隔离虚拟机，Hypervisor 自己运行在最高的 EL2；TrustZone 的安全世界运行在 EL3（安全监控器）和 S-EL1（安全 OS），它比 Hypervisor 更底层，连 Hypervisor 也在普通世界里。

## 三、TEE：安全世界里的操作系统

安全世界需要管理多个安全应用、管理它们与普通世界的会话，于是有了可信执行环境（Trusted Execution Environment，TEE）。ARM 的 TEE 体系把安全世界分成：

- 安全监控器（EL3）：唯一能做世界切换的地方，处理 `smc`，把请求转给安全 OS
- 安全 OS（S-EL1）：一个小的操作系统，运行可信应用（Trusted Application，TA），提供安全存储、密码服务、与普通世界的通信

开源的 OP-TEE 是车载 SoC 上最常见的 TEE 实现。普通世界的应用（客户端应用，Client Application，CA）通过 TEE 的客户端 API 发起请求：打开一个会话、指定要调用的 TA、传入参数；libutee 库经内核的 tee 驱动发出 `smc`；安全世界找到对应 TA 执行，把结果返回。

```c
/* Normal world: ask a trusted application to sign a digest */
TEEC_Context ctx; TEEC_Session sess;
TEEC_InitializeContext(NULL, &ctx);
TEEC_OpenSession(&ctx, &sess, &ta_uuid, TEEC_LOGIN_PUBLIC, NULL, NULL, &ret);
TEEC_InvokeCommand(&sess, CMD_SIGN, &op, &origin, &ret);   /* the key never leaves the secure world */
```

TA 的代码在安全世界里编译、签名，由安全 OS 在加载时校验。普通世界永远拿不到 TA 内部的数据，只能拿到它返回的结果。

## 四、密钥的注入与派生

SoC 出厂时有一个一次性可编程的区域（eFuse），烧入厂商的公钥哈希。这就是 SoC 安全启动的根（第 22 章 MCU 上对应 HSM 里的根密钥）：

- Boot ROM 用 eFuse 里的哈希验证 SPL 的公钥，再用它验 SPL
- SPL 验 U-Boot，U-Boot 验内核与设备树，层层向下

车辆的密钥（证书私钥、SecOC 密钥、诊断安全访问密钥）通常在产线注入，写入安全世界独有的存储区域，或者加密后存入 eMMC、由安全世界里的设备唯一密钥解开。运行时要用时，TA 用主密钥派生出用途特定的密钥，普通世界只看到派生密钥运算的结果，看不到主密钥。

## 五、HSM 与 TEE 的分工

域控制器里通常两者都有：

| 对比项 | MCU 上的 HSM | SoC 上的 TEE |
| --- | --- | --- |
| 形态 | 独立的安全核或硬件模块，有自己的固件 | 安全世界里的一段软件，依赖 TrustZone |
| 覆盖范围 | MCU 自己的密钥、刷写、SecOC | SoC 的密钥、证书、与云端的身份 |
| 认证 | 常按 ASIL 或车规安全认证 | 正在成熟，部分实现已有认证 |
| 与外界的接口 | 通过 SPI 或共享内存与 SoC 通信 | 通过 `smc` 与普通世界通信 |

分工原则：与整车安全闭环相关的密钥留在 HSM，因为它与 Classic 平台、与执行器在同一侧；与 SoC 身份相关的密钥放进 TEE，例如 OTA 签名验证、云端 TLS 的客户端证书、远程诊断的身份。两者之间的信任关系由安全启动链保证：SoC 验证 MCU 固件，MCU 验证 SoC 的启动，互相监督。

## 六、与 Hypervisor 的关系

Hypervisor 在普通世界，它隔离的是虚拟机；TEE 在安全世界，它隔离的是所有普通世界的东西。一个座舱 SoC 上可能同时有：Hypervisor 管理仪表虚拟机和娱乐虚拟机（普通世界），TEE 管理证书和 DRM（安全世界），两者正交。要注意的是 Hypervisor 本身也能发起 `smc`，所以安全世界的入口必须对调用者做检查，不能假定调用者都是 Linux。

## 七、对嵌入式工程师的意义

MCU 工程师习惯把「安全」理解为 HSM、SecOC、安全启动（第 22、28 章）。到了 SoC，安全的硬件基础变成 TrustZone，软件基础变成 TEE；思路一样——根信任在不可改写的硬件里，密钥在隔离的区域里，普通代码只能请求运算、不能接触密钥——只是边界从「HSM 与 MCU 之间」变成「安全世界与普通世界之间」。

## 八、实践：看一颗 SoC 的信任根

找一份 SoC 的安全启动文档，画出从 Boot ROM 到内核的验签链，标出每一环的密钥放在哪里（eFuse、OTP、eMMC 的哪个分区）。再找它的 TEE 实现文档，列出提供了哪些 TA（安全存储、签名、密钥派生），想一想 OTA 包的签名验证应该放在 Linux 里还是放在 TEE 里，为什么。

## 九、知识检验

- TrustZone 的安全位怎样阻止普通世界访问安全内存？两个世界之间怎样切换？
- TEE 的客户端应用与可信应用各运行在哪里？它们怎样通信？
- SoC 的安全启动根在哪里？它与 MCU 上的 HSM 根密钥怎样对应？
- 车辆密钥通常怎样注入和派生？为什么普通世界不能接触主密钥？
- HSM 与 TEE 在域控制器里怎样分工？分工的原则是什么？
- Hypervisor 与 TEE 的隔离有什么不同？

进阶方向：ARM TrustZone 的 EL3 与安全监控器、OP-TEE 的架构与 TA 开发、GlobalPlatform TEE 的客户端 API、SoC 的密钥注入与生命周期、ISO 21434 对 SoC 的要求。
