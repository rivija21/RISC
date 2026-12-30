module decoder
  import ooo_pkg::*;
(
  input fb_entry_t fe,
  input logic fe_valid,
  output dec_uop_t u
);
  logic [6:0] opc;
  logic [2:0] f3;
  logic [6:0] f7;
  logic [4:0] rd, rs1, rs2;
  word_t imm_i, imm_s, imm_b, imm_u, imm_j;
  logic illegal;

  assign opc = fe.inst[6:0];
  assign rd = fe.inst[11:7];
  assign f3 = fe.inst[14:12];
  assign rs1 = fe.inst[19:15];
  assign rs2 = fe.inst[24:20];
  assign f7 = fe.inst[31:25];
  assign imm_i = {{20{fe.inst[31]}}, fe.inst[31:20]};
  assign imm_s = {{20{fe.inst[31]}}, fe.inst[31:25], fe.inst[11:7]};
  assign imm_b = {{19{fe.inst[31]}}, fe.inst[31], fe.inst[7], fe.inst[30:25], fe.inst[11:8], 1'b0};
  assign imm_u = {fe.inst[31:12], 12'b0};
  assign imm_j = {{11{fe.inst[31]}}, fe.inst[31], fe.inst[19:12], fe.inst[20], fe.inst[30:21], 1'b0};

  function automatic logic is_link(logic [4:0] r);
    return r == 5'd1 || r == 5'd5; // ra or t0
  endfunction

  always_comb begin
    u = '0;
    u.valid = fe_valid;
    u.pc = fe.pc;
    u.inst = fe.inst;
    u.pred_taken = fe.pred_taken;
    u.pred_npc = fe.pred_npc;
    u.ghr = fe.ghr;
    u.ras_ptr = fe.ras_ptr;
    u.ras_top = fe.ras_top;
    u.id = fe.id;
    u.rs1 = rs1; u.rs2 = rs2; u.rd = rd;
    u.funct3 = f3;
    u.iq = IQ_INT;
    u.alu_op = ALU_ADD;
    illegal = 1'b0;

    case (opc)
      7'h37: begin u.src2_imm = 1; u.imm = imm_u; u.rd_en = 1; end // lui
      7'h17: begin u.src1_pc = 1; u.src2_imm = 1; u.imm = imm_u; u.rd_en = 1; end // auipc
      7'h6F: begin
        u.is_br = 1; u.is_jal = 1; u.imm = imm_j; u.rd_en = 1;
        u.is_call = is_link(rd);
      end
      7'h67: begin
        illegal = f3 != 3'd0;
        u.is_br = 1; u.is_jalr = 1; u.imm = imm_i; u.rs1_en = 1; u.rd_en = 1;
        u.is_call = is_link(rd);
        u.is_ret = is_link(rs1) && !is_link(rd);
      end
      7'h63: begin
        illegal = f3 == 3'd2 || f3 == 3'd3;
        u.is_br = 1; u.br_cond = 1; u.imm = imm_b; u.rs1_en = 1; u.rs2_en = 1;
      end
      7'h03: begin
        illegal = f3 == 3'd3 || f3 > 3'd5;
        u.iq = IQ_MEM; u.is_ld = 1; u.imm = imm_i; u.rs1_en = 1; u.rd_en = 1;
      end
      7'h23: begin
        illegal = f3 > 3'd2;
        u.iq = IQ_MEM; u.is_st = 1; u.imm = imm_s; u.rs1_en = 1; u.rs2_en = 1;
      end
      7'h13: begin
        u.src2_imm = 1; u.imm = imm_i; u.rs1_en = 1; u.rd_en = 1;
        case (f3)
          3'd0: u.alu_op = ALU_ADD;
          3'd2: u.alu_op = ALU_SLT;
          3'd3: u.alu_op = ALU_SLTU;
          3'd4: u.alu_op = ALU_XOR;
          3'd6: u.alu_op = ALU_OR;
          3'd7: u.alu_op = ALU_AND;
          3'd1: begin u.alu_op = ALU_SLL; illegal = f7 != 7'h00; end
          default: begin
            u.alu_op = f7[5] ? ALU_SRA : ALU_SRL;
            illegal = f7 != 7'h00 && f7 != 7'h20;
          end
        endcase
      end
      7'h33: begin
        u.rs1_en = 1; u.rs2_en = 1; u.rd_en = 1;
        if (f7 == 7'h01) u.iq = IQ_MD; // m extension
        else begin
          illegal = !(f7 == 7'h00 || (f7 == 7'h20 && (f3 == 3'd0 || f3 == 3'd5)));
          case (f3)
            3'd0: u.alu_op = f7[5] ? ALU_SUB : ALU_ADD;
            3'd1: u.alu_op = ALU_SLL;
            3'd2: u.alu_op = ALU_SLT;
            3'd3: u.alu_op = ALU_SLTU;
            3'd4: u.alu_op = ALU_XOR;
            3'd5: u.alu_op = f7[5] ? ALU_SRA : ALU_SRL;
            3'd6: u.alu_op = ALU_OR;
            default: u.alu_op = ALU_AND;
          endcase
        end
      end
      7'h0F: begin
        illegal = f3 > 3'd1;
        u.iq = IQ_NONE;
        if (f3 == 3'd1) u.sys = SYS_FENCEI;
      end
      7'h73: begin
        u.iq = IQ_NONE;
        if (f3 == 3'd0) begin
          if (fe.inst == 32'h0000_0073) begin u.exc = 1; u.exc_cause = EXC_ECALL_M; end
          else if (fe.inst == 32'h0010_0073) begin u.exc = 1; u.exc_cause = EXC_BREAKPOINT; u.exc_tval = fe.pc; end
          else if (fe.inst == 32'h3020_0073) u.sys = SYS_MRET;
          else if (fe.inst == 32'h1050_0073) ; // wfi
          else illegal = 1;
        end else if (f3 == 3'd4) illegal = 1;
        else begin
          u.sys = SYS_CSR;
          u.rd_en = 1;
          u.rs1_en = !f3[2];
        end
      end
      default: illegal = 1;
    endcase

    if (illegal) begin
      u.exc = 1; u.exc_cause = EXC_ILLEGAL; u.exc_tval = fe.inst;
    end
    // faulting ops wait in ROB and trap at commit
    if (u.exc) begin
      u.iq = IQ_NONE; u.rd_en = 0; u.rs1_en = 0; u.rs2_en = 0;
      u.is_br = 0; u.is_ld = 0; u.is_st = 0; u.sys = SYS_NONE;
    end
    if (rd == 5'd0) u.rd_en = 0;
    if (rs1 == 5'd0) u.rs1_en = 0;
    if (rs2 == 5'd0) u.rs2_en = 0;
  end
endmodule
