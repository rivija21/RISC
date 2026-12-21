# create_project.tcl - creates the Quartus project for rv32_edu
#
# Run from THIS folder (quartus/):
#   quartus_sh -t create_project.tcl            CPU, CORE = 2 (pipeline)
#   quartus_sh -t create_project.tcl 0          CPU, multi-cycle microprogrammed
#   quartus_sh -t create_project.tcl 1          CPU, single-cycle (ROM control)
#   quartus_sh -t create_project.tcl 1 0        CPU, single-cycle (hardwired control)
#   quartus_sh -t create_project.tcl fp         stand-alone FP adder (fp_add_top)
# then compile:
#   quartus_sh --flow compile rv32_edu          (or open rv32_edu.qpf in the GUI)
#
# Device: Cyclone V 5CSEMA5F31C6 (the DE1-SoC FPGA).  Any Cyclone V works;
# change DEVICE below.

package require ::quartus::project

set core     2
set ctrl_rom 1
if {[llength $argv] >= 1} { set core     [lindex $argv 0] }
if {[llength $argv] >= 2} { set ctrl_rom [lindex $argv 1] }

project_new rv32_edu -overwrite

set_global_assignment -name FAMILY "Cyclone V"
set_global_assignment -name DEVICE 5CSEMA5F31C6
set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files
set_global_assignment -name NUM_PARALLEL_PROCESSORS ALL
set_global_assignment -name VERILOG_INPUT_VERSION SYSTEMVERILOG_2005
set_global_assignment -name SDC_FILE fpga_top.sdc

if {$core eq "fp"} {
  # ---------------- stand-alone IEEE 754 adder -------------------------------
  set_global_assignment -name TOP_LEVEL_ENTITY fp_add_top
  set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/fpu/fp_add.sv
  set_instance_assignment -name VIRTUAL_PIN ON -to a[*]
  set_instance_assignment -name VIRTUAL_PIN ON -to b[*]
  set_instance_assignment -name VIRTUAL_PIN ON -to sub
  set_instance_assignment -name VIRTUAL_PIN ON -to y[*]
  set_instance_assignment -name VIRTUAL_PIN ON -to flags[*]
} else {
  # ---------------- CPU -------------------------------------------------------
  set_global_assignment -name TOP_LEVEL_ENTITY fpga_top
  # order matters: packages first
  foreach f {
    rtl/common/rv_pkg.sv
    rtl/core_mc/mc_control_store.sv
    rtl/common/cla_adder.sv
    rtl/common/alu.sv
    rtl/common/rv_decoder.sv
    rtl/common/control_rom.sv
    rtl/common/control_hardwired.sv
    rtl/common/muldiv.sv
    rtl/common/csr_unit.sv
    rtl/mem/memories.sv
    rtl/mem/cache.sv
    rtl/soc/mmio.sv
    rtl/core_sc/sc_core.sv
    rtl/core_mc/mc_core.sv
    rtl/core_pipe/pipe_core.sv
    rtl/soc/soc_sc.sv
    rtl/soc/soc_mc.sv
    rtl/soc/soc_pipe.sv
    rtl/top/fpga_top.sv
  } {
    set_global_assignment -name SYSTEMVERILOG_FILE ../$f
  }
  # top-level parameters (INIT_FILE keeps its RTL default "../sw/build/fpga_demo.hex")
  set_parameter -name CORE     $core
  set_parameter -name CTRL_ROM $ctrl_rom
  # No board: the 32 GPIO outputs become virtual pins (kept as logic, not
  # assigned to package pins), so the fitter and timing results reflect the
  # CPU itself.  clk and rst_n stay real pins.
  set_instance_assignment -name VIRTUAL_PIN ON -to gpio_out[*]
}

project_close
puts "Created rv32_edu.qpf (CORE = $core)."
