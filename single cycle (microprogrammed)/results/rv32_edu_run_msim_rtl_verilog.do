transcript on
if {[file exists rtl_work]} {
	vdel -lib rtl_work -all
}
vlib rtl_work
vmap work rtl_work

vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common/rv_pkg.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common/cla_adder.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common/muldiv.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/mem {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/mem/memories.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/mem {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/mem/cache.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/core_mc {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/core_mc/mc_control_store.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common/alu.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common/rv_decoder.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common/control_rom.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/common/csr_unit.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/soc {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/soc/mmio.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/core_sc {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/core_sc/sc_core.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/core_mc {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/core_mc/mc_core.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/core_pipe {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/core_pipe/pipe_core.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/soc {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/soc/soc_sc.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/soc {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/soc/soc_mc.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/soc {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/soc/soc_pipe.sv}
vlog -sv -work work +incdir+C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/top {C:/intelFPGA_lite/22.1std/projects/riscv/rv32/rtl/top/fpga_top.sv}

