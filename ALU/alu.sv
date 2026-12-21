// 32-bit RV32I ALU. Shares a single adder for ADD, SUB, SLT, and SLTU.
// Status flags (zero, negative, overflow) are exposed for visibility/testing
// even though RISC-V doesn't architecturally keep a flags register.
module alu
  import rv_pkg::*;
#(
  parameter bit USE_CLA = 1'b1        // 1: explicit CLA, 0: let synthesis infer carry chain
)(
  input  logic [31:0] a,
  input  logic [31:0] b,
  input  alu_op_e     op,
  output logic [31:0] y,
  output logic        zero,
  output logic        negative,
  output logic        overflow
);

  // Subtraction computes a + ~b + 1; SLT/SLTU reuse the same subtraction result.
  logic        is_sub;
  logic [31:0] b_in, sum;
  logic        cout;

  assign is_sub = (op == ALU_SUB) || (op == ALU_SLT) || (op == ALU_SLTU);
  assign b_in   = is_sub ? ~b : b;

  generate
    if (USE_CLA) begin : g_cla
      cla_adder u_add (.a(a), .b(b_in), .cin(is_sub), .sum(sum), .cout(cout));
    end else begin : g_plus
      assign {cout, sum} = {1'b0, a} + {1'b0, b_in} + {32'b0, is_sub};
    end
  endgenerate

  // Overflow occurs when both adder inputs share a sign bit that differs from the sum's sign.
  assign overflow = (a[31] == b_in[31]) && (sum[31] != a[31]);

  // For a - b: signed a < b iff sign(sum) ^ overflow; unsigned a < b iff borrow (~cout).
  logic lt_signed, lt_unsigned;
  assign lt_signed   = sum[31] ^ overflow;
  assign lt_unsigned = ~cout;

  always_comb begin
    case (op)
      ALU_ADD, ALU_SUB: y = sum;
      ALU_SLT:          y = {31'b0, lt_signed};
      ALU_SLTU:         y = {31'b0, lt_unsigned};
      ALU_XOR:          y = a ^ b;
      ALU_OR:           y = a | b;
      ALU_AND:          y = a & b;
      ALU_SLL:          y = a << b[4:0];                    // RV32 shifts only use low 5 bits
      ALU_SRL:          y = a >> b[4:0];
      ALU_SRA:          y = $unsigned($signed(a) >>> b[4:0]);
      default:          y = sum;
    endcase
  end

  assign zero     = (y == 32'b0);
  assign negative = y[31];

endmodule


// 32x32 register file with 2 combinational read ports and 1 synchronous write port.
// x0 is hardwired to 0. Set BYPASS=1 in the pipelined core so a same-cycle WB write
// forwards directly to an ID read without an extra stall.
module regfile #(
  parameter bit BYPASS = 1'b0
)(
  input  logic        clk,
  input  logic [4:0]  ra1, ra2,
  output logic [31:0] rd1, rd2,
  input  logic        we,
  input  logic [4:0]  wa,
  input  logic [31:0] wd
);
  logic [31:0] regs [1:31];           // x0 is omitted since it always reads 0

  always_ff @(posedge clk)
    if (we && wa != 5'd0) regs[wa] <= wd;

  always_comb begin
    rd1 = (ra1 == 5'd0) ? 32'b0 : regs[ra1];
    rd2 = (ra2 == 5'd0) ? 32'b0 : regs[ra2];
    if (BYPASS) begin
      if (we && wa != 5'd0 && wa == ra1) rd1 = wd;
      if (we && wa != 5'd0 && wa == ra2) rd2 = wd;
    end
  end
endmodule


// Sign-extending immediate extractor for all five RV32 immediate formats.
// instr[31] is always the sign bit; B and J immediates have an implicit 0 in bit 0.
module imm_gen
  import rv_pkg::*;
(
  input  logic [31:0] instr,
  input  imm_e        sel,
  output logic [31:0] imm
);
  always_comb begin
    case (sel)
      IMM_I: imm = {{21{instr[31]}}, instr[30:20]};
      IMM_S: imm = {{21{instr[31]}}, instr[30:25], instr[11:7]};
      IMM_B: imm = {{20{instr[31]}}, instr[7], instr[30:25], instr[11:8], 1'b0};
      IMM_U: imm = {instr[31:12], 12'b0};
      IMM_J: imm = {{12{instr[31]}}, instr[19:12], instr[20], instr[30:21], 1'b0};
      default: imm = 32'b0;
    endcase
  end
endmodule


// Evaluates conditional branch comparisons directly from funct3.
module branch_unit (
  input  logic [2:0]  funct3,
  input  logic [31:0] a,              // rs1
  input  logic [31:0] b,              // rs2
  output logic        taken
);
  always_comb begin
    case (funct3)
      3'b000:  taken = (a == b);                       // BEQ
      3'b001:  taken = (a != b);                       // BNE
      3'b100:  taken = ($signed(a) <  $signed(b));     // BLT
      3'b101:  taken = ($signed(a) >= $signed(b));     // BGE
      3'b110:  taken = (a <  b);                       // BLTU
      3'b111:  taken = (a >= b);                       // BGEU
      default: taken = 1'b0;
    endcase
  end
endmodule
