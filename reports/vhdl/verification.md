# VHDL RTL 验证记录

日期：2026-12-19。语言：VHDL-2008。交付源文件为 `rtl/vhdl/i2cm_phy.vhd` 和 `rtl/vhdl/i2cm.vhd`。

## 实际运行结果

| 检查 | 工具及输入 | 结果 |
|---|---|---|
| VHDL 分析/展开 | GHDL 6.1.0，`--std=08`，原生VHDL RTL与TB | PASS |
| 原生 VHDL 仿真 | `tb/vhdl/tb_i2cm.vhd`，外部弱上拉/开漏从设备 | PASS，11201次检查，343.380us |
| VHDL 综合前端 | GHDL `--synth --out=verilog i2cm` | PASS，生成结构模型 |
| 完整行为回归 | 上述VHDL综合输出 + 现有Verilog自检TB，Icarus Verilog 12.0 | PASS，12223次检查，376us |

原生仿真覆盖 APB 译码/访问错误、写入、活动期间修改配置、IRQ/W1C、重复START、两字节读取和回写、32字节倒序、NACK定位与故障锁、拉伸超时、五种时钟配置下的传输、超时禁用和传输中复位。完整回归额外检查精确位周期、短拉伸恢复、W1C与硬件事件同周期竞争、IRQ屏蔽、帧内多个STOP及跨CMD继续传输。

检查次数包括APB握手与轮询断言，不代表独立功能用例数或覆盖率。综合模型回归通过说明同一测试环境下行为满足现有断言，**没有执行形式等价证明**。

## 重现

在工程根目录运行：

```powershell
powershell -ExecutionPolicy Bypass -File scripts/run_vhdl.ps1
```

脚本优先使用本地 `.tools` 中的GHDL和Icarus，也支持通过 `-Ghdl`、`-Iverilog`、`-Vvp` 指定可执行文件。工具日志保存在本目录。`native.vcd` 为原生仿真波形，`regression.vcd` 为综合模型回归波形。

仅做原生VHDL验证也可以按以下顺序手动运行：

```text
ghdl -a --std=08 rtl/vhdl/i2cm_phy.vhd rtl/vhdl/i2cm.vhd tb/vhdl/tb_i2cm.vhd
ghdl -e --std=08 tb_i2cm
ghdl -r --std=08 tb_i2cm --assert-level=error
```

## 提示及边界

原生仿真在0ns初始delta周期出现 numeric_std metavalue 警告，来源于复位赋值传播前未初始化的组合索引/计数比较；没有加入FPGA专用上电初值掩盖问题，复位稳定后未出现该警告。所有功能断言通过。生产集成仍必须提供有效复位。

GHDL综合前端通过不等于Quartus目标器件综合、布局布线及STA通过。未新增SpyGlass、OneSpin或板级验证结论。该版本保留Verilog版的功能边界：单主机、外部上拉、不含完整Hs-mode前导/模式切换、自动bus-clear及数字毛刺滤波。
