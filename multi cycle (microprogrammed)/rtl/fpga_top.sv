// Top-level FPGA wrapper for Quartus synthesis (Cyclone V).
// Select core variant via CORE: 0 = soc_mc, 1 = soc_sc (CTRL_ROM=1/0), 2 = soc_pipe.
// Exposing gpio_out keeps the synthesis tool from pruning the CPU during area/timing runs.
module fpga_top #(
  parameter int CORE        = 2,
  parameter int CTRL_ROM    = 1,
  parameter int RAM_BYTES   = 4096,
  parameter int MEM_LATENCY = 4,
  parameter     INIT_FILE   = "../sw/build/fpga_demo.hex",
  parameter int TIMER_DIV   = 50        // 50 MHz / 50 -> 1 MHz mtime tick
)(
  input  logic        clk,
  input  logic        rst_n,            // active-low async reset button
  output logic [31:0] gpio_out
);

  // 2-FF reset synchronizer: async assert, synchronous deassert
  logic [1:0] rst_sync;
  logic       rst;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) rst_sync <= 2'b11;
    else        rst_sync <= {rst_sync[0], 1'b0};
  assign rst = rst_sync[1];

  // Unused sim-only signals (left unconnected to top pins)
  logic        sim_putc, sim_exit, retire;
  logic [7:0]  sim_char;
  logic [31:0] sim_exit_code;

  generate
    if (CORE == 0) begin : g_mc
      soc_mc #(.RAM_BYTES(RAM_BYTES), .MEM_LATENCY(MEM_LATENCY),
               .INIT_FILE(INIT_FILE), .TIMER_DIV(TIMER_DIV)) u_soc (
        .clk, .rst, .meip(1'b0), .gpio_out,
        .sim_putc, .sim_char, .sim_exit, .sim_exit_code, .retire);
    end else if (CORE == 1) begin : g_sc
      soc_sc #(.CTRL_ROM(CTRL_ROM != 0), .RAM_BYTES(RAM_BYTES),
               .INIT_FILE(INIT_FILE), .TIMER_DIV(TIMER_DIV)) u_soc (
        .clk, .rst, .meip(1'b0), .gpio_out,
        .sim_putc, .sim_char, .sim_exit, .sim_exit_code, .retire);
    end else begin : g_pipe
      logic [31:0] ic_hit, ic_miss, dc_hit, dc_miss, dc_wb;
      soc_pipe #(.RAM_BYTES(RAM_BYTES), .MEM_LATENCY(MEM_LATENCY),
                 .INIT_FILE(INIT_FILE), .TIMER_DIV(TIMER_DIV)) u_soc (
        .clk, .rst, .meip(1'b0), .gpio_out,
        .sim_putc, .sim_char, .sim_exit, .sim_exit_code, .retire,
        .ic_hit, .ic_miss, .dc_hit, .dc_miss, .dc_wb);
    end
  endgenerate

endmodule
