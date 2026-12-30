module exu_int
  import ooo_pkg::*;
#(
  parameter bit HAS_BRU = 1
)(
  input uop_t u,
  input word_t a,
  input word_t b,
  output word_t result,
  output logic taken,
  output word_t target,
  output logic mispred,
  output logic exc
);
  word_t opa, opb, alu;

  assign opa = u.src1_pc ? u.pc : a;
  assign opb = u.src2_imm ? u.imm : b;

  always_comb begin
    case (u.alu_op)
      ALU_ADD: alu = opa + opb;
      ALU_SUB: alu = opa - opb;
      ALU_SLL: alu = opa << opb[4:0];
      ALU_SLT: alu = {31'b0, $signed(opa) < $signed(opb)};
      ALU_SLTU: alu = {31'b0, opa < opb};
      ALU_XOR: alu = opa ^ opb;
      ALU_SRL: alu = opa >> opb[4:0];
      ALU_SRA: alu = word_t'($signed(opa) >>> opb[4:0]);
      ALU_OR: alu = opa | opb;
      default: alu = opa & opb;
    endcase
  end

  // compare real next PC against pred_npc to catch direction and target misses
  always_comb begin
    logic cond;
    word_t tgt;
    result = alu; taken = 1'b0; target = u.pc + 32'd4; mispred = 1'b0; exc = 1'b0;
    cond = 1'b0; tgt = u.pc + u.imm;
    if (HAS_BRU && u.is_br) begin
      case (u.funct3)
        3'd0: cond = a == b;
        3'd1: cond = a != b;
        3'd4: cond = $signed(a) < $signed(b);
        3'd5: cond = $signed(a) >= $signed(b);
        3'd6: cond = a < b;
        default: cond = a >= b;
      endcase
      if (u.is_jalr) tgt = (a + u.imm) & ~32'd1;
      taken = u.br_cond ? cond : 1'b1;
      target = taken ? tgt : u.pc + 32'd4;
      result = u.pc + 32'd4;
      exc = taken && (tgt[1:0] != 2'b00);
      mispred = !exc && (target != u.pred_npc);
    end
  end
endmodule
