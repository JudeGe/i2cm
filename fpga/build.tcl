# Usage from repo root: quartus_sh -t fpga/build.tcl <family> <device> <board.qsf>
# board.qsf supplies reviewed pin, IO_STANDARD, input/output delay constraints.
package require ::quartus::project
package require ::quartus::flow
if {$argc != 3} { error "Expected family device board.qsf" }
set root [file normalize [file join [file dirname [info script]] ..]]
set board [file normalize [lindex $argv 2]]
if {![file exists $board]} { error "Board QSF does not exist" }
cd [file join $root fpga]
project_new i2cm -overwrite
set_global_assignment -name FAMILY [lindex $argv 0]
set_global_assignment -name DEVICE [lindex $argv 1]
set_global_assignment -name TOP_LEVEL_ENTITY i2cm
set_global_assignment -name VERILOG_FILE [file join $root rtl i2cm.v]
set_global_assignment -name VERILOG_FILE [file join $root rtl i2cm_phy.v]
set_global_assignment -name SDC_FILE [file join $root fpga i2cm.sdc]
set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files
source $board
export_assignments
execute_flow -compile
project_close
