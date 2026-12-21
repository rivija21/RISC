// Smoke test for fpga_top: initializes RAM from fpga_demo.hex via INIT_FILE,
// releases reset, and verifies that gpio_out increments. Run from project root.
`timescale 1ns/1ps
module tb_fpga_top;
  parameter int CORE     = 2;
  parameter int CTRL_ROM = 1;

  logic clk = 0, rst_n = 0;
  logic [31:0] gpio_out;
  always #10 clk = ~clk;

  // TIMER_DIV=1 speeds up simulation compared to the 50 MHz FPGA default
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
