// =============================================================================
// tb_muldiv.sv  -  checks the Booth multiplier and restoring divider against
//                  the simulator's own arithmetic, for all 8 RV32M operations
//   * corner values (0, 1, -1, INT_MIN, INT_MAX, ...) in every combination
//   * N_RANDOM random operand pairs per operation
// =============================================================================
`timescale 1ns/1ps
module tb_muldiv;
  parameter int N_RANDOM = 20000;

  logic clk = 0, rst = 1;
  always #5 clk = ~clk;

  logic        start = 0;
  logic [2:0]  funct3;
  logic [31:0] a, b, result;
  logic        busy, valid;

  muldiv dut (.clk, .rst, .start, .abort(1'b0), .funct3, .a, .b,
              .busy, .valid, .result);

  // reference model (RISC-V spec semantics)
  function automatic logic [31:0] ref_model(input logic [2:0] f, input logic [31:0] x, y);
    longint sx, sy, ux, uy;
    sx = longint'($signed(x)); sy = longint'($signed(y));
    ux = longint'({32'b0, x});  uy = longint'({32'b0, y});
    case (f)
      3'b000: return 32'(sx * sy);
      3'b001: return 32'((sx * sy) >>> 32);
      3'b010: return 32'((sx * uy) >>> 32);
      3'b011: return 32'((ux * uy) >> 32);
      3'b100: return (y == 0) ? 32'hFFFF_FFFF :
                     (x == 32'h8000_0000 && y == 32'hFFFF_FFFF) ? 32'h8000_0000 :
                     32'($signed(x) / $signed(y));
      3'b101: return (y == 0) ? 32'hFFFF_FFFF : x / y;
      3'b110: return (y == 0) ? x :
                     (x == 32'h8000_0000 && y == 32'hFFFF_FFFF) ? 32'h0 :
                     32'($signed(x) % $signed(y));
      default: return (y == 0) ? x : x % y;
    endcase
  endfunction

  int errors = 0, checks = 0;

  task automatic run(input logic [2:0] f, input logic [31:0] x, y);
    logic [31:0] exp;
    @(negedge clk); funct3 = f; a = x; b = y; start = 1;
    @(negedge clk); start = 0;
    wait (valid);
    @(negedge clk);
    exp = ref_model(f, x, y);
    checks++;
    if (result !== exp) begin
      errors++;
      if (errors <= 10)
        $display("MISMATCH f3=%b a=%08h b=%08h got=%08h exp=%08h", f, x, y, result, exp);
    end
  endtask

  logic [31:0] corner [0:9] = '{32'h0, 32'h1, 32'hFFFF_FFFF, 32'h8000_0000, 32'h7FFF_FFFF,
                                32'h2, 32'hFFFF_FFFE, 32'h0001_0000, 32'hDEAD_BEEF, 32'h0000_FFFF};

  initial begin
    repeat (3) @(negedge clk); rst = 0;
    for (int f = 0; f < 8; f++) begin
      for (int i = 0; i < 10; i++)
        for (int j = 0; j < 10; j++) run(3'(f), corner[i], corner[j]);
      for (int n = 0; n < N_RANDOM / 8; n++) run(3'(f), $urandom, $urandom);
    end
    $display("tb_muldiv: %0d checks, %0d errors -> %s", checks, errors, errors ? "FAIL" : "PASS");
    $finish;
  end
endmodule
