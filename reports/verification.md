# I2CM v0.1 验证记录

执行日期：2026-12-18。工作目录：`D:\work\i2cm`。RTL：纯 Verilog-2005。

## 实际执行

- 工具：Icarus Verilog 12.0 devel，`s20150603-1539-g2693dd32b`，Windows x64。
- 命令：`powershell -ExecutionPolicy Bypass -File scripts/run_sim.ps1`。
- 编译：通过。1 条提示：`@* is sensitive to all 32 words in array 'fdata'`，表示组合读多路器的敏感列表覆盖全部阵列项，符合本设计预期；不是 SpyGlass lint 结果。
- 顶层独立展开：`iverilog -g2005 -Wall -s i2cm -t null -f rtl/files.f` 通过；这是语法/层次检查，不是逻辑综合。
- 仿真：`PASS ALL (12223 checks)`，正常 `$finish`，无 watchdog 或 `$fatal`。
- 仿真时间：376us；clk 周期 20ns。
- 证据：`compile.log`、`simulation.log`、`i2cm.vcd`，均由脚本生成。

检查计数包含 APB 握手、轮询和数据断言，不能当作独立功能用例数或覆盖率百分比。

## 功能覆盖与结果

| 功能组 | 观察点 | 结果 |
|---|---|---|
| 复位与寄存器 | ID、未实现地址、非对齐、RO写、计数非法启动 | PASS |
| APB与写事务 | 地址与数据引脚解码、忙时FDATA拒绝、忙时START忽略 | PASS |
| 影子配置 | BUSY期间更新SCL_CFG，活动影子保持原值 | PASS |
| 中断 | DONE、W1C、屏蔽后保留状态、解除屏蔽输出、同周期事件优先 | PASS |
| 组合读 | 写地址/寄存器、重复START、读地址、两字节读取 | PASS |
| 读应答与回写 | 首字节ACK、末字节NACK、控制位保留 | PASS |
| 最长帧与倒序 | 0编码32字节，FDATA31..0传输及数据检查 | PASS |
| NACK | 第二字节NACK，ERROR_INFO=0x101，强制STOP、禁止再次启动 | PASS |
| 拉伸 | 短拉伸后正确恢复，数据正确且无错误 | PASS |
| 超时 | 持续SCL低，ERROR_INFO=0x200，两路输出使能释放 | PASS |
| 超时禁用与复位 | TIMEOUT=0不提前终止，BUSY中复位清状态 | PASS |
| 位级周期 | LOW/HIGH=(250,250)/(65,60)/(25,25)/(10,5)/(5,5) | PASS |
| 帧内多个分段 | 中间STOP及后续START，两个地址字节 | PASS |
| 跨CMD继续 | 最后未STOP时保持SCL低；下一CMD继续数据并STOP | PASS |

位级周期测试在无模拟上升时间的理想上拉模型中执行，检查同一字节内每个数据位的高低持续时间。未把字节间控制开销算作位频率。

## 尚未完成的截图验收项

| 项目 | 当前状态 | 继续执行所需条件 |
|---|---|---|
| ADS spec | 已交付 Markdown 设计文档 | 对第1.1节需求歧义进行规格评审 |
| Verilog RTL | 已交付并编译仿真 | 按目标实现约束做工具审查 |
| SpyGlass | 未执行；提供工程/时钟复位约束入口 | 安装工具和许可证；检查工程选项的版本兼容性 |
| OneSpin | 未执行；提供属性与环境约束计划 | 安装工具和许可证，编写/绑定属性并保存证明报告 |
| Verification flow | 自检定向仿真已执行 | 随机回归、覆盖率及独立协议模型扩展 |
| Quartus 综合/P&R/STA | 未执行；提供构建入口 | 工具、FPGA器件型号、板级QSF及完整时序约束 |
| ELPIS 集成 | 未执行 | 平台RTL、APB地址空间与复位/中断连接 |
| 板级正常通信 | 未执行 | 实际板卡、目标从设备、引脚和电压信息、测量记录 |

## 已知验证缺口

没有专用10位地址从设备模型、高速master-code流程验证、模拟电气/上升时间模型、毛刺滤波验证、多主仲裁、SDA卡死恢复、随机复位相位覆盖或覆盖率收敛。读段边界自动NACK的其他组合、倒序时高编号出错索引、NACK后STOP再次超时的组合也尚未单独测试。现有RTL不实现多主仲裁、自动bus-clear和数字毛刺滤波。

商业工具脚本是交接入口，未经过当前环境实跑；不得据此声称商业lint/形式/FPGA验收通过。
