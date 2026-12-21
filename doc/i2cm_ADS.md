# I2CM Architecture Design Specification（ADS）

版本：v0.1；日期：2026-12-18；实现语言：Verilog-2005；顶层：`i2cm`。

## 1. 依据与交付边界

依据本目录 `IMG_0289.HEIC`～`IMG_0303.HEIC`：目录、概述、框图、端口、寄存器、功能、时钟和编程步骤。交付任务截图为 `{9F886F1B-09A6-42F1-A8AA-A06A7B906C6B}.png`。照片作为需求资料；其中工具名称和流程要求属于交付目标，不构成已执行的检查记录。

本版优先交付可仿真的 RTL、设计说明、验证环境，并准备商业工具及 FPGA 集成入口。没有 ELPIS SoC 源码、板卡型号、引脚表及目标从设备，不能声称完成集成或板级通信。

### 1.1 原图歧义与本版确定的规则

| 原图问题 | 本版实现规则 | 影响 |
|---|---|---|
| BYTE_NUM 仅 5 位，但最多 32 字节 | 1..31 表示实际数量；0 编码 32 | 复位后不能直接 START，必须先配置时钟和描述符 |
| 框图漏列 ERROR_INFO/CMD | 以寄存器表为准 | 完整保留地址 0x00..0xAC |
| 时钟公式写 20us，50MHz 实际周期应为 20ns | `fSCL=50MHz/(LOW+HIGH)`，连续数据位无拉伸时 | 字节间及 START/STOP 另有控制开销 |
| 错误描述同时说停留 ERROR、进入 STOP、要求硬件复位 | NACK 后强制 STOP；拉伸超时立即释放引脚；结束后故障锁定直至 reset_n | W1C 清中断不能解除故障锁定 |
| 未规定 TIMEOUT_VAL=0 | 0 禁用拉伸超时 | 外部永久拉低 SCL 时可能永久 BUSY |
| 未规定最后描述符不带 STOP | 尊重描述符，保持 SCL 拉低，可由下一次 CMD 继续 | 软件应通常在最后一字节设置 STOP |
| 读结束只描述按 BYTE_NUM 自动 NACK | 最后描述符、STOP 前、后续为 START 或写描述符时均 NACK | 支持读段边界，防止从设备继续驱动 SDA |
| 没有说明非法 APB 访问 | 无等待 PSLVERR，读 0，写无副作用 | 软件可识别忙时 FDATA 访问及无效地址 |
| 计数 0 及过小计数未定义 | CMD 启动时 LOW/HIGH 都必须 >=5，否则 PSLVERR | 保证输入同步与数据采样窗口 |
| ERR_INDEX 未定义为发送序号还是内存编号 | 记录出错 FDATA 的物理编号 0..31 | 倒序传输也直接定位对应寄存器 |

上述为工程假设，后续如需严格匹配已有软件，应优先确认这些编码规则。

## 2. 功能及架构

面向单主机 I2C 总线，APB 软件提交最多 32 个字节描述符。每个描述符包含 8 位数据、START、STOP、ISREAD。地址字节也是普通发送描述符，硬件不自动插入设备地址。7 位和 10 位地址序列均由软件编码；所有字节内部固定 MSB first。ENDIAN_MODE 仅改变描述符遍历顺序。

```mermaid
flowchart LR
  APB[APB3 master] --> REG[APB寄存器及32个FDATA]
  REG --> SHADOW[启动时锁存配置]
  REG --> SEQ[描述符序列控制器]
  SHADOW --> PHY[时序与位传输FSM]
  SEQ --> PHY
  PHY -->|RX字节| REG
  PHY --> OD[开漏三态引脚]
  OD <--> BUS[SCL/SDA与外部上拉]
  PHY --> EVENT[完成及错误事件]
  SEQ --> EVENT
  EVENT --> IRQ[IRQ_ST与IRQ_EN]
```

原框图 6 个逻辑块在本版映射如下：`apb_reg`、`shadow_ctrl`、`irq_gen`、描述符控制和顶层 `trig_buf` 位于 `rtl/i2cm.v`；`scl_clock_gen` 及位级 `line_ctrl` 位于 `rtl/i2cm_phy.v`。采用一个 `clk` 时钟域，无门控时钟和派生逻辑时钟。原框图的模块划分是逻辑职责，本版没有逐一拆成六个独立文件。

## 3. 顶层接口

| 端口 | 方向/宽度 | 定义 |
|---|---|---|
| clk | 输入 1 | 典型 50MHz，上升沿采样 |
| reset_n | 输入 1 | 低有效异步复位；系统应保证同步释放 |
| psel / penable / pwrite | 输入各 1 | APB3 选择、access 阶段、写方向 |
| paddr | 输入 8 | 模块内字节偏移；32 位对齐 |
| pwdata / prdata | 输入/输出各 32 | APB 整字写、读；不提供字节写 strobe |
| pready | 输出 1 | reset_n 且 psel 且 penable 时为 1，无等待周期 |
| pslverr | 输出 1 | 仅 access 阶段有效，非法地址/权限访问或启动计数不合法时报错 |
| i2c_irq | 输出 1 | 高有效电平中断，`|(IRQ_ST & IRQ_EN)` |
| scl / sda | 双向各 1 | 只拉低或高阻释放，必须外接上拉 |

读数据组合返回，写在 `psel && penable && pwrite && !pslverr` 的上升沿生效。APB master 必须遵守 setup/access 协议。无地址镜像：非对齐偏移返回错误。RO 地址写入报错，CMD 读回 0；保留位读 0，写入忽略。

## 4. 寄存器表

全部复位值为 0，DEV_ID 除外。FDATA 读写均仅允许 BUSY=0。

| 偏移 | 名称 | 位 | 权限 | 含义 |
|---|---|---|---|---|
| 0x00 | DEV_ID | 31:0 | RO | 0x20261010 |
| 0x04 | STATUS | 0 | RO | BUSY，启动接受后置 1，结束清 0 |
| 0x08 | ERROR_INFO | 9 | RO | 拉伸超时错误 |
| 0x08 | ERROR_INFO | 8 | RO | 写字节收到 NACK 错误 |
| 0x08 | ERROR_INFO | 4:0 | RO | 首次出错的 FDATA 编号 |
| 0x0C | IRQ_EN | 2:0 | RW | bit2 超时、bit1 ACK 错误、bit0 DONE 使能 |
| 0x10 | IRQ_ST | 2:0 | W1C | 同上三类事件的粘滞状态，与使能无关 |
| 0x14 | SCL_CFG | 31:16 | RW | SCL_HIGH_CNT，系统周期数 |
| 0x14 | SCL_CFG | 15:0 | RW | SCL_LOW_CNT，系统周期数 |
| 0x18 | FRAME_CFG | 8 | RW | 0：FDATA0 先传；1：FDATA[N-1] 先传 |
| 0x18 | FRAME_CFG | 4:0 | RW | BYTE_NUM，0 表示 32，其他值为实际数量 |
| 0x1C | EXTRA_CFG | 31:0 | RW | TIMEOUT_VAL，单位系统周期；0 禁用 |
| 0x20 | CMD | 0 | WO | 写 1 申请启动，写 0 无效 |
| 0x30+4*n | FDATA[n] | 10 | RW | ISREAD：0 发送，1 接收 |
| 0x30+4*n | FDATA[n] | 9 | RW | 当前字节 ACK 后生成 STOP |
| 0x30+4*n | FDATA[n] | 8 | RW | 当前字节前生成 START/repeated START |
| 0x30+4*n | FDATA[n] | 7:0 | RW/硬件更新 | FBYTE，接收完成后回写；n=0..31，末地址 0xAC |

0x24..0x2C、0xB0..0xFF 不实现。BUSY 时 CMD 写 1 被忽略；故障锁定时 CMD 写 1 被忽略，两者不产生新事务。BUSY 时可更新 SCL_CFG/FRAME_CFG/EXTRA_CFG，但当前事务只使用启动时锁存值。IRQ_EN 立即生效，IRQ_ST 可随时 W1C。

硬件置位与 W1C 同周期：**置位优先**。ERROR_INFO 在第一次错误时保存，直到硬件复位；正常启动不清除旧 IRQ_ST，软件应在新事务前清除已处理状态。错误退出也置 DONE，软件必须结合 ERROR_INFO/IRQ_ST 判断成功。

## 5. 控制流程

### 5.1 描述符层

`IDLE -> LOAD -> [START_REQ/START_WAIT] -> BYTE_REQ/BYTE_WAIT -> [STOP_REQ/STOP_WAIT] -> ADVANCE`。未到结尾时递增传输序号回 LOAD；最后进入 FINISH，再回 IDLE。REQ 维持一个系统周期，PHY 用 done 脉冲返回。

LOAD 锁存当前描述符和物理索引。BYTE_WAIT 收到成功完成事件时，仅 ISREAD=1 才更新 FDATA[index][7:0]，不更改控制位。发送字节在第 9 时钟采样从设备 ACK；接收字节第 9 时钟由主机输出 ACK/NACK。

### 5.2 位级状态与时序

PHY 状态包括 IDLE、START_LOW/WAIT/HOLD、BIT_LOW/HIGH、ACK_LOW/HIGH、STOP_LOW/WAIT/HOLD。输出使能寄存，`oe=1` 拉低，引脚永不主动输出 1。START 前先释放 SDA 并建立低电平准备阶段，再释放 SCL，SCL 高时拉低 SDA。STOP 先在 SCL 低时拉低 SDA，释放 SCL 并等待高，再释放 SDA。

SCL/SDA 输入各经两级同步寄存器。连续数据位的低电平持续 LOW 周期；高电平检测补偿两级同步延迟，无拉伸的理想数字仿真中高电平持续 HIGH 周期。字节间的 LOAD/REQ/WAIT 状态增加低电平开销，因此整个帧吞吐率低于连续位时钟频率。计数器为 16 位，LOW/HIGH 范围为 5..65535。

| 目标数据位频率 | LOW | HIGH | 50MHz 理想仿真频率 |
|---|---:|---:|---:|
| 100kHz | 250 | 250 | 100kHz |
| 400kHz | 65 | 60 | 400kHz |
| 1MHz | 25 | 25 | 1MHz |
| 3.4MHz 近似配置 | 10 | 5 | 3.333MHz |
| 原图端口上限 | 5 | 5 | 5MHz |

以上仅为数字位周期配置。实际引脚上升时间、同步相位和板级负载会影响时序；本版没有完整 Hs-mode master-code 自动前导及模式切换，也没有模拟电气驱动模式切换，不能把 3.333/5MHz 波形等同于完整高速 I2C 标准符合性。没有资料中的独立 Timing Parameters 页面，未推定缺失的电气参数。

### 5.3 拉伸和超时

释放 SCL 后等待同步采样为高；未高时不推进位计数。先留出三周期同步观察窗口，再以 TIMEOUT_VAL 计数连续的等待低电平；每次等待高的阶段重新计数，不是整个事务的总超时。TIMEOUT_VAL=0 允许无限等待。实际 SCL 上升后，高电平计数继续。

NACK 记录类型和物理索引，终止其余描述符并尝试 STOP。若错误 STOP 也被拉伸到超时，超时 IRQ 仍置位，但 ERROR_INFO 保留首错。超时直接释放双线并结束，外部仍拉低 SCL 时无法物理生成合法 STOP。两类错误均置内部 fault，复位后才能再次启动。没有自动九脉冲 bus-clear 功能。

## 6. 软件使用例

以下十六进制值均为 32 位 APB 写值。先复位，写 SCL_CFG=0x00FA00FA、EXTRA_CFG=50000（约 1ms 额外拉伸等待）、IRQ_EN=7，并清 IRQ_ST=7。

| 操作 | FRAME_CFG | 描述符值 |
|---|---|---|
| 7 位地址 0x50，写一个字节 0x5A | 2 | FDATA0=0x1A0（START+地址写）；FDATA1=0x25A（数据+STOP） |
| 7 位地址 0x50，直接读一个字节 | 2 | FDATA0=0x1A1（START+地址读，仍是发送）；FDATA1=0x600（读+STOP） |
| 寄存器 0x12 起读两字节 | 5 | 0x1A0、0x012、0x1A1、0x400、0x600 |
| 10 位地址 0x2AA，写 0x55 | 3 | 0x1F4、0x0AA、0x255 |
| 10 位地址 0x2AA，读一个字节 | 4 | 0x1F4、0x0AA、0x1F5、0x600 |

配置完成后写 CMD=1，等待 BUSY=0 或中断，检查 ERROR_INFO；读取接收的 FDATA 低 8 位，再向 IRQ_ST 写 1 清除相应位。10 位地址例子体现硬件按软件描述符逐字节执行，不自动解释或生成地址格式；该例尚未使用专用十位地址从设备模型做验证。

倒序发送时必须将 START/STOP 标志也放在实际最先/最后的描述符中。例如两字节倒序时 FRAME_CFG=0x102，FDATA1 带 START、FDATA0 带 STOP。

## 7. 验证与可综合性

RTL 无 initial、delay、事件驱动总线时钟或 SystemVerilog 语法；全部状态与数据寄存器用非阻塞赋值。FDATA 实现为 32x11 位寄存器阵列，支持 APB 访问和接收写回；多路组合读取及异步复位不适合直接推断块 RAM。时序、面积和资源报告必须以目标 FPGA 的真实综合结果为准。

`tb/tb_i2cm.v` 用外部开漏从设备在引脚层接收/发送数据，不通过直接写 DUT 存储器伪造传输结果。自检包括 APB 错误、写数据、影子隔离、重复 START、连续读、自动 ACK/NACK、回写、32 字节倒序、NACK 首错定位与故障锁、短拉伸恢复、超时释放、精确数据位周期、超时禁用、BUSY 中复位、IRQ 掩码和 W1C/事件竞争。

验证结果和缺口见 `reports/verification.md`。尚无随机回归、覆盖率闭合、CDC 工具检查、形式证明或板级签核。

## 8. ELPIS / Quartus 集成

上游 APB bridge 用系统地址解码生成 psel；paddr 接模块局部低 8 位。必须保持 word-aligned 整字访问，连接 i2c_irq 到平台中断控制器。若系统不是 50MHz，按实际频率重算计数。异步 reset_n 由系统复位控制器同步释放。

SCL/SDA 的三态赋值保留在 FPGA 顶层 I/O 边界。如果 i2cm 位于 SoC 内部，应将 oe/输入信号引至 SoC pad wrapper，避免内部三态。外接上拉、共地、I/O bank 电压与从设备电压一致。板级 pin/IO_STANDARD、APB 输入输出延迟、复位与 CDC 例外需要现场约束审查。

`fpga/build.tcl` 是 Quartus 编译入口，要求显式传入器件 family、device 和经审查的 board.qsf；现有 `fpga/i2cm.sdc` 仅提供基础时钟与输入同步路径例外，不能独立用于签核。

板级验收顺序：复位后读 DEV_ID；100kHz 写已知从设备寄存器；读回比对；连续读写与重复 START；断开从设备验证 NACK 中断；若设备可拉伸则验证拉伸；SignalTap/示波器保存 SCL/SDA/IRQ 和读回数据，再按从设备能力提高频率。硬件通过前不标记板级通信完成。

## 9. 需求追踪

| 资料/需求 | 实现/证据 |
|---|---|
| IMG_0290..0292，APB/I2C/IRQ 接口 | i2cm 顶层；APB/引脚自检 |
| IMG_0293..0295，寄存器与32数据项 | i2cm 寄存器和译码；32项倒序自检 |
| IMG_0296..0298，burst/地址/帧 | 描述符 FSM；组合读写、连续读、软件地址例子 |
| IMG_0299，shadow | 启动复制三项配置；活动事务中改配置的自检 |
| IMG_0300，计数及拉伸 | i2cm_phy；5组时钟周期及拉伸/超时自检 |
| IMG_0301..0302，FSM/错误/开漏/IRQ | 两层 FSM、fault、三态、IRQ；异常及掩码竞争自检 |
| IMG_0303，编程与调试 | 本文第6/8节 |
| 任务截图：ADS、RTL | 本文及 rtl/*.v 已交付 |
| 任务截图：SpyGlass、OneSpin | scripts/spyglass.prj 和 formal/README.md；未运行商业工具 |
| 任务截图：verification flow | scripts/run_sim.ps1、自检TB、日志和VCD |
| 任务截图：ELPIS/Quartus/板级通信 | 集成说明和构建入口；缺目标平台，待验收 |

## 10. 版本记录

v0.1：基于当前照片形成初版 ADS 和 Verilog 实现；歧义按第1.1节处理；完成本地数字仿真，其他工具与硬件状态如实单独记录。
