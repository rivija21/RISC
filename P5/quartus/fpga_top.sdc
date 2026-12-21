# fpga_top.sdc - timing constraints (also used for fp_add_top)
# 50 MHz clock = 20 ns period (the DE1-SoC oscillator).  The Timing Analyzer
# reports the maximum frequency (Fmax) each core actually reaches.
create_clock -name clk -period 20.000 [get_ports {clk}]
derive_clock_uncertainty

# The reset button is asynchronous and goes through a 2-FF synchronizer.
set_false_path -from [get_ports {rst_n}]
