// =============================================================================
// tb_soc.sv  -  runs a program on one of the three SoCs and reports the result
// -----------------------------------------------------------------------------
// Parameters (set with vsim -g<NAME>=<value> or verilator -G<NAME>=<value>):
//   CORE        0 = multi-cycle microprogrammed, 1 = single-cycle, 2 = pipeline
//   CTRL_ROM    single-cycle only: 1 = ROM control, 0 = hardwired control
//   MEM_LATENCY main-memory latency in clocks (multi-cycle and pipeline)
//   MAX_CYCLES  timeout
// Program:  +hex=<file>  (needs +define+RV_SIM at compile time)
//
// The program ends by writing to the EXIT register:
//   value 1               -> PASS   (riscv-tests convention, C exit(0))
//   value (n << 1) | 1    -> FAIL with code n
// =============================================================================
`timescale 1ns/1ps
module tb_soc;
  parameter int CORE        = 2;
  parameter int CTRL_ROM    = 1;
  parameter int MEM_LATENCY = 4;
  parameter int MAX_CYCLES  = 50_000_000;
  parameter int RAM_BYTES   = 16384;
  parameter int TIMER_DIV   = 1;
  parameter int IC_WAYS = 2, IC_SETS = 32;   // pipeline caches
  parameter int DC_WAYS = 2, DC_SETS = 32;

  logic clk = 1'b0;
  logic rst = 1'b1;
  always #10 clk = ~clk;                  // 50 MHz

  logic        sim_putc, sim_exit, retire;
  logic [7:0]  sim_char;
  logic [31:0] sim_exit_code, gpio_out;
  logic [31:0] ic_hit, ic_miss, dc_hit, dc_miss, dc_wb;
  longint      cycles = 0, instret = 0;
  bit          trace_on;                  // +trace prints every retired PC
  initial trace_on = $test$plusargs("trace");

  generate
    if (CORE == 0) begin : g_mc
      soc_mc #(.RAM_BYTES(RAM_BYTES), .MEM_LATENCY(MEM_LATENCY), .TIMER_DIV(TIMER_DIV)) dut (
        .clk, .rst, .meip(1'b0), .gpio_out,
        .sim_putc, .sim_char, .sim_exit, .sim_exit_code, .retire);
      assign {ic_hit, ic_miss, dc_hit, dc_miss, dc_wb} = '0;
      always @(posedge clk)
        if (trace_on && retire) $display("[%0d] pc=%08h ir=%08h", cycles, dut.u_core.PC, dut.u_core.IR);
    end else if (CORE == 1) begin : g_sc
      soc_sc #(.CTRL_ROM(CTRL_ROM), .RAM_BYTES(RAM_BYTES), .TIMER_DIV(TIMER_DIV)) dut (
        .clk, .rst, .meip(1'b0), .gpio_out,
        .sim_putc, .sim_char, .sim_exit, .sim_exit_code, .retire);
      assign {ic_hit, ic_miss, dc_hit, dc_miss, dc_wb} = '0;
      always @(posedge clk)
        if (trace_on && retire) $display("[%0d] pc=%08h ir=%08h", cycles, dut.u_core.pc, dut.u_core.instr);
    end else begin : g_pipe
      soc_pipe #(.RAM_BYTES(RAM_BYTES), .MEM_LATENCY(MEM_LATENCY), .TIMER_DIV(TIMER_DIV),
                 .IC_WAYS(IC_WAYS), .IC_SETS(IC_SETS), .DC_WAYS(DC_WAYS), .DC_SETS(DC_SETS)) dut (
        .clk, .rst, .meip(1'b0), .gpio_out,
        .sim_putc, .sim_char, .sim_exit, .sim_exit_code, .retire,
        .ic_hit, .ic_miss, .dc_hit, .dc_miss, .dc_wb);
      always @(posedge clk)
        if (trace_on && retire) $display("[%0d] pc=%08h ir=%08h", cycles, dut.u_core.retire_pc, dut.u_core.retire_instr);
    end
  endgenerate

  // ---------------- counters for CPI -----------------------------------------
  always @(posedge clk) if (!rst) begin
    cycles++;
    if (retire) instret++;
  end

  // ---------------- optional instruction trace (+trace) ------------------------
  // Prints the PC of every instruction as it retires (multi-cycle and
  // single-cycle cores; the pipeline prints the PC leaving the MEM stage).
  // ---------------- console ---------------------------------------------------
  always @(posedge clk)
    if (sim_putc) $write("%c", sim_char);

  // ---------------- end of test -------------------------------------------------
  function automatic string core_name();
    case (CORE)
      0: return "multi-cycle (microprogrammed)";
      1: return CTRL_ROM ? "single-cycle (ROM control)" : "single-cycle (hardwired control)";
      default: return "5-stage pipeline";
    endcase
  endfunction

  task automatic report();
    real cpi;
    cpi = (instret > 0) ? real'(cycles) / real'(instret) : 0.0;
    $display("");
    $display("---------------------------------------------------------");
    $display(" core        : %s", core_name());
    $display(" cycles      : %0d", cycles);
    $display(" instructions: %0d", instret);
    $display(" CPI         : %0.3f", cpi);
    if (CORE == 2) begin
      $display(" I$ hits/miss: %0d / %0d", ic_hit, ic_miss);
      $display(" D$ hits/miss: %0d / %0d  (writebacks %0d)", dc_hit, dc_miss, dc_wb);
    end
    $display("---------------------------------------------------------");
  endtask

  initial begin
    repeat (5) @(posedge clk);
    rst = 1'b0;
  end

  always @(posedge clk) begin
    if (sim_exit) begin
      report();
      if (sim_exit_code == 32'd1) $display("RESULT: PASS");
      else $display("RESULT: FAIL (code %0d)", sim_exit_code >> 1);
      $finish;
    end
    if (cycles >= MAX_CYCLES) begin
      report();
      $display("RESULT: TIMEOUT after %0d cycles", cycles);
      $finish;
    end
  end

endmodule
