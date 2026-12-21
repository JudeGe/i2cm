create_clock -name clk -period 20.000 [get_ports clk]
derive_clock_uncertainty
# Only the pad-to-first-stage synchronizer paths are asynchronous.
set_false_path -from [get_ports {scl sda}] -to [get_registers {*u_phy*scl_meta *u_phy*sda_meta}]
# Board-specific APB input/output delays and reset constraints belong in board.qsf.
# Review TimeQuest unconstrained paths; this file alone is NOT sign-off constraints.
