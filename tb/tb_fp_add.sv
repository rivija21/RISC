// =============================================================================
// tb_fp_add.sv  -  checks fp_add against vectors computed by numpy float32
//                  (tools/gen_fp_vectors.py -> tb/fp_vectors.txt)
// Result bits must match exactly (any NaN is accepted where a NaN is
// expected, although fp_add always returns the canonical 0x7FC00000), and
// all four flags must match.
// Run from the project root, or set -gVEC_FILE=<path>.
// =============================================================================
`timescale 1ns/1ps
module tb_fp_add;
  parameter VEC_FILE = "tb/fp_vectors.txt";

  logic [31:0] a, b, y, y_exp;
  logic        sub;
  logic [3:0]  f_exp, f;

  fp_add dut (.a, .b, .sub, .y,
              .f_invalid(f[3]), .f_overflow(f[2]), .f_underflow(f[1]), .f_inexact(f[0]));

  function automatic bit is_nan(input logic [31:0] x);
    return (x[30:23] == 8'hFF) && (x[22:0] != 0);
  endfunction

  initial begin
    int fd, n, checks, errors;
    logic [31:0] ta, tb_, ty, ts, tf;   // scan into temporaries, then assign
                                         // (some simulators do not propagate
                                         //  $fscanf writes to module inputs)
    fd = $fopen(VEC_FILE, "r");
    if (fd == 0) begin $display("cannot open %s", VEC_FILE); $finish; end
    checks = 0; errors = 0;
    n = 5;
    while (!$feof(fd) && n == 5) begin
      n = $fscanf(fd, "%h %h %h %h %h\n", ta, tb_, ts, ty, tf);
      a = ta; b = tb_; sub = ts[0]; y_exp = ty; f_exp = tf[3:0];
      #1;
      if (n == 5) begin
      checks++;
      if (!((y === y_exp) || (is_nan(y) && is_nan(y_exp))) || f !== f_exp) begin
        errors++;
        if (errors <= 10)
          $display("MISMATCH a=%08h b=%08h sub=%0d : y=%08h exp=%08h  flags=%b exp=%b",
                   a, b, sub, y, y_exp, f, f_exp);
      end
      end
    end
    $fclose(fd);
    $display("tb_fp_add: %0d vectors, %0d errors -> %s", checks, errors,
             (errors == 0 && checks > 0) ? "PASS" : "FAIL");
    $finish;
  end
endmodule
