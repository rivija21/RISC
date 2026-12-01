// =============================================================================
// tb_fpga_top.sv  -  smoke test of the exact top level that Quartus builds:
// loads the RAM through the INIT_FILE parameter (no +hex), releases the reset
// button and checks that fpga_demo counts up on the GPIO port.
// Run from the project root.  TIMER_DIV = 1 here so the test is short.
// =============================================================================
`timescale 1ns/1ps
module tb_fpga_top;
  parameter int CORE     = 2;
  parameter int CTRL_ROM = 1;

  logic clk = 0, rst_n = 0;
  logic [31:0] gpio_out;
  always #10 clk = ~clk;

  fpga_top #(.CORE(CORE), .CTRL_ROM(CTRL_ROM), .TIMER_DIV(1),
             .INIT_FILE("sw/build/fpga_demo.hex")) dut (.clk, .rst_n, .gpio_out);

  initial begin
    #95 rst_n = 1;
    repeat (400_000) @(posedge clk);
    $display("tb_fpga_top CORE=%0d CTRL_ROM=%0d: gpio_out = %0d -> %s",
             CORE, CTRL_ROM, gpio_out, (gpio_out >= 5) ? "PASS" : "FAIL");
    $finish;
  end
endmodule
