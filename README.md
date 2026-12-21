# I2CM Verilog 第一版

另提供独立的 [VHDL-2008 RTL版本](rtl/vhdl/README.md)，源文件位于 `rtl/vhdl/`，验证入口为 `scripts/run_vhdl.ps1`，结果见 `reports/vhdl/verification.md`。两种语言实现使用相同顶层名称，应在独立工程/库中选择其中一种。

优先交付 RTL，基于 `doc/` 中需求照片实现 APB3 到 I2C master。

- `rtl/i2cm.v`：顶层、APB寄存器、描述符序列、配置影子和中断。
- `rtl/i2cm_phy.v`：开漏输出控制、位时序、START/STOP、ACK/NACK 和拉伸。
- `doc/i2cm_ADS.md`：中文设计文档、寄存器、需求歧义、编程示例与集成约束。
- `tb/tb_i2cm.v`：自检 Verilog testbench。
- `reports/verification.md`：验证结果与尚未完成的验收项。

Windows 运行：

```powershell
powershell -ExecutionPolicy Bypass -File scripts/run_sim.ps1
```

脚本优先使用工作目录 `.tools/iverilog/bin`，否则使用 PATH 的 Icarus Verilog；也可用 `-Iverilog <完整路径> -Vvp <完整路径>` 指定。Linux/其他仿真环境可使用：

```sh
iverilog -g2005 -Wall -s tb_i2cm -o reports/i2cm.vvp rtl/i2cm.v rtl/i2cm_phy.v tb/tb_i2cm.v
vvp reports/i2cm.vvp
```

波形：`reports/i2cm.vcd`。注意 BYTE_NUM=0 表示 32；LOW/HIGH 各至少 5；发生错误后需要硬件复位。3.33/5MHz 仅完成数字周期测试，未证明完整高速协议及板级电气符合性。

SpyGlass、OneSpin、Quartus 和 ELPIS 板级验收尚未执行。入口分别见 `scripts/spyglass.prj`、`formal/README.md`、`fpga/build.tcl`，不可将这些文件视为工具通过报告。
