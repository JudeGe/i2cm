# I2CM VHDL RTL

VHDL-2008 实现，顶层 `i2cm`，使用 `ieee.std_logic_1164` 和 `ieee.numeric_std`。

编译顺序：

1. `i2cm_phy.vhd`
2. `i2cm.vhd`

本版与 Verilog 版本使用相同实体/模块名称；在独立工程或独立库中选择其中一种实现，不要把两种语言版本的同名顶层同时编入同一个设计。

顶层端口、寄存器地址和行为沿用 `doc/i2cm_ADS.md`。时钟典型 50MHz，低有效异步复位，系统需同步释放复位。SCL/SDA 为开漏三态，输出使能为 1 时拉低；需要外部上拉。输入同步器用 `to_x01` 解析 VHDL 弱上拉 `H`，硬件不包含上拉元件。

BYTE_NUM=0 表示32字节，其他值为实际数量；SCL高低计数分别至少5；接收按原编号回写FDATA低8位；错误后需硬件复位。没有多主仲裁、自动bus-clear、毛刺滤波和完整Hs-mode前导/模式切换。

Quartus 工程中选用这两个 `.vhd` 文件，并设置：

```tcl
set_global_assignment -name TOP_LEVEL_ENTITY i2cm
set_global_assignment -name VHDL_INPUT_VERSION VHDL_2008
set_global_assignment -name VHDL_FILE rtl/vhdl/i2cm_phy.vhd
set_global_assignment -name VHDL_FILE rtl/vhdl/i2cm.vhd
```

相对路径以项目目录为基准，按实际工程位置调整。器件、引脚及板级约束需使用真实平台信息。

本地验证入口：`scripts/run_vhdl.ps1`。该脚本用GHDL执行原生VHDL自检，并将VHDL综合输出为Verilog后复用已有完整回归。第二项属于综合模型行为回归，不是形式等价证明。结果见 `reports/vhdl/verification.md`。
