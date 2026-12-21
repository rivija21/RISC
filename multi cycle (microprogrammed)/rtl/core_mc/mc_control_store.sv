// Microinstruction definitions, control store ROM, and dispatch table for mc_core.
// Conditional micro-branches (JAM) OR the condition into bit 6 of NEXT_ADDRESS, so
// every false target lives in 0..63 and its matching true target lives at (addr | 64).
package mc_pkg;

  // Conditional micro-branch (JAM) selectors
  typedef enum logic [2:0] {
    J_NONE     = 3'd0,
    J_IRQ      = 3'd1,                 // enabled interrupt pending
    J_MEM      = 3'd2,                 // memory request finished
    J_BR       = 3'd3,                 // branch condition met
    J_MD       = 3'd4,                 // mul/div finished
    J_TGT_MIS  = 3'd5,                 // jump/branch target in T not 4-byte aligned
    J_ADDR_MIS = 3'd6,                 // load/store address in T misaligned
    J_CSR_ILL  = 3'd7                  // illegal or read-only CSR write
  } jam_e;

  typedef enum logic [1:0] {UA_PC = 2'd0, UA_A = 2'd1, UA_ZERO = 2'd2} ua_e;
  typedef enum logic [1:0] {UB_B = 2'd0, UB_IMM = 2'd1, UB_FOUR = 2'd2} ub_e;
  typedef enum logic [0:0] {UF_ADD = 1'b0, UF_IR = 1'b1} uf_e;  // force ADD, or decode from IR

  typedef enum logic [1:0] {
    PCS_ALU   = 2'd0,                  // PC + 4 from ALU
    PCS_T     = 2'd1,                  // branch/jump target in T
    PCS_MTVEC = 2'd2,                  // trap vector
    PCS_MEPC  = 2'd3                   // MRET target
  } pcs_e;

  typedef enum logic [1:0] {
    MOP_NONE  = 2'd0,
    MOP_FETCH = 2'd1,                  // read instruction at PC
    MOP_LOAD  = 2'd2,                  // read data at T
    MOP_STORE = 2'd3                   // write B to T
  } mop_e;

  typedef enum logic [2:0] {
    WBS_T   = 3'd0,
    WBS_ALU = 3'd1,
    WBS_MEM = 3'd2,                    // sign/zero-extended load word
    WBS_CSR = 3'd3,
    WBS_MD  = 3'd4
  } wbs_e;

  typedef enum logic [2:0] {
    C_NONE = 3'd0, C_IMIS = 3'd1, C_ILL = 3'd2, C_BRK = 3'd3,
    C_LMIS = 3'd4, C_SMIS = 3'd5, C_ECALL = 3'd6, C_IRQ = 3'd7
  } cause_e;

  // Packed microinstruction word stored in the 128-entry control store
  typedef struct packed {
    logic [6:0] next;      // base next micro-PC
    jam_e       jam;       // conditional branch select (ORs bit 6 of next)
    logic       jmpc;      // 1: override next with mc_dispatch(IR)
    ua_e        alu_a;
    ub_e        alu_b;
    uf_e        alu_fn;
    logic       t_we;      // T <- ALU
    logic       ab_we;     // A, B <- R[rs1], R[rs2]
    logic       ir_we;     // IR <- mem_rdata
    logic       pc_we;     // PC <- pc_src
    pcs_e       pc_src;
    mop_e       mem_op;    // launch memory request
    logic       rf_we;     // R[rd] <- wb_src
    wbs_e       wb_src;
    logic       md_start;  // kick off muldiv
    logic       csr_exec;  // commit CSR read-modify-write
    logic       mret;      // execute MRET
    logic       retire;    // count instruction retirement
    logic       trap;      // enter trap handler
    cause_e     cause;
  } uinstr_t;

  // Lower half (0..63): sequential states and false-branch JAM targets
  localparam logic [6:0]
    FETCH0 = 7'd0,   FETCH1 = 7'd1,  FETCH2 = 7'd2,  DECODE = 7'd3,
    OP_R   = 7'd4,   WB_T   = 7'd5,  OP_I   = 7'd6,  LUI0   = 7'd7,
    JAL0   = 7'd8,   JAL1   = 7'd9,  JALR0  = 7'd10,
    BR0    = 7'd11,  BR_NT  = 7'd12, BR_T2  = 7'd13,
    LD0    = 7'd14,  LD1    = 7'd15, LD2    = 7'd16, LD3    = 7'd17,
    ST0    = 7'd18,  ST1    = 7'd19, ST2    = 7'd20, ST3    = 7'd21,
    MD0    = 7'd22,  MD1    = 7'd23,
    CSR0   = 7'd24,  CSR1   = 7'd25,
    ECALL0 = 7'd26,  EBRK0  = 7'd27, MRET0  = 7'd28, NOP0   = 7'd29,
    ILL0   = 7'd30;

  // Upper half (64..127): true-branch JAM targets (always false_target | 64)
  localparam logic [6:0]
    IRQ0     = FETCH1 | 7'd64,   // 65: interrupt pending at FETCH0
    FETCH3   = FETCH2 | 7'd64,   // 66: fetch memory done
    JAL_MIS  = JAL1   | 7'd64,   // 73: jump target misaligned
    BR_T     = BR_NT  | 7'd64,   // 76: branch taken
    BR_MIS   = BR_T2  | 7'd64,   // 77: branch target misaligned
    LD_MIS   = LD2    | 7'd64,   // 80: load address misaligned
    LD4      = LD3    | 7'd64,   // 81: load memory done
    ST_MIS   = ST2    | 7'd64,   // 84: store address misaligned
    ST4      = ST3    | 7'd64,   // 85: store memory done
    MD2      = MD1    | 7'd64,   // 87: mul/div finished
    CSR_ILL  = CSR1   | 7'd64;   // 89: illegal CSR access

endpackage


import rv_pkg::*;
import mc_pkg::*;

// Registered control store ROM: next MPC goes in on addr, decoded word latches into mir.
module mc_control_store
(
  input  logic       clk,
  input  logic [6:0] addr,
  output uinstr_t    mir
);
  uinstr_t w;

  always_comb begin
    w = '0;
    case (addr)
      // Fetch & decode
      // Check interrupts before fetching so mepc points cleanly to the next unstarted instruction.
      FETCH0: begin w.jam = J_IRQ;  w.next = FETCH1; end
      FETCH1: begin w.mem_op = MOP_FETCH; w.next = FETCH2; end
      FETCH2: begin w.jam = J_MEM;  w.next = FETCH2; end       // spin until mem_done
      FETCH3: begin w.ir_we = 1'b1; w.next = DECODE; end
      // Speculatively compute T = PC + imm while reading rs1/rs2 and dispatching.
      // Saves a cycle for AUIPC, JAL, and branches.
      DECODE: begin
        w.ab_we = 1'b1;
        w.alu_a = UA_PC; w.alu_b = UB_IMM; w.alu_fn = UF_ADD; w.t_we = 1'b1;
        w.jmpc  = 1'b1;
      end

      // ALU ops (OP_R, OP_I, LUI, and shared writeback WB_T; AUIPC jumps straight to WB_T)
      OP_R: begin
        w.alu_a = UA_A; w.alu_b = UB_B; w.alu_fn = UF_IR; w.t_we = 1'b1;
        w.next  = WB_T;
      end
      OP_I: begin
        w.alu_a = UA_A; w.alu_b = UB_IMM; w.alu_fn = UF_IR; w.t_we = 1'b1;
        w.next  = WB_T;
      end
      LUI0: begin
        w.alu_a = UA_ZERO; w.alu_b = UB_IMM; w.t_we = 1'b1;
        w.next  = WB_T;
      end
      WB_T: begin
        w.rf_we = 1'b1; w.wb_src = WBS_T;
        w.alu_a = UA_PC; w.alu_b = UB_FOUR; w.pc_we = 1'b1; w.pc_src = PCS_ALU;
        w.retire = 1'b1; w.next = FETCH0;
      end

      // Jumps: JALR overwrites T with A+imm, then joins JAL's alignment check and link
      JALR0: begin
        w.alu_a = UA_A; w.alu_b = UB_IMM; w.t_we = 1'b1;
        w.next  = JAL0;
      end
      JAL0: begin w.jam = J_TGT_MIS; w.next = JAL1; end
      JAL1: begin
        w.alu_a = UA_PC; w.alu_b = UB_FOUR; w.rf_we = 1'b1; w.wb_src = WBS_ALU;
        w.pc_we = 1'b1;  w.pc_src = PCS_T;
        w.retire = 1'b1; w.next = FETCH0;
      end
      JAL_MIS: begin w.trap = 1'b1; w.cause = C_IMIS; w.pc_we = 1'b1; w.pc_src = PCS_MTVEC; w.next = FETCH0; end

      // Conditional branches (target PC+imm is already sitting in T from DECODE)
      BR0:   begin w.jam = J_BR; w.next = BR_NT; end
      BR_NT: begin
        w.alu_a = UA_PC; w.alu_b = UB_FOUR; w.pc_we = 1'b1; w.pc_src = PCS_ALU;
        w.retire = 1'b1; w.next = FETCH0;
      end
      BR_T:  begin w.jam = J_TGT_MIS; w.next = BR_T2; end
      BR_T2: begin w.pc_we = 1'b1; w.pc_src = PCS_T; w.retire = 1'b1; w.next = FETCH0; end
      BR_MIS: begin w.trap = 1'b1; w.cause = C_IMIS; w.pc_we = 1'b1; w.pc_src = PCS_MTVEC; w.next = FETCH0; end

      // Loads: compute addr -> check alignment -> issue read -> wait -> writeback
      LD0: begin w.alu_a = UA_A; w.alu_b = UB_IMM; w.t_we = 1'b1; w.next = LD1; end
      LD1: begin w.jam = J_ADDR_MIS; w.next = LD2; end
      LD2: begin w.mem_op = MOP_LOAD; w.next = LD3; end
      LD3: begin w.jam = J_MEM; w.next = LD3; end
      LD4: begin
        w.rf_we = 1'b1; w.wb_src = WBS_MEM;
        w.alu_a = UA_PC; w.alu_b = UB_FOUR; w.pc_we = 1'b1; w.pc_src = PCS_ALU;
        w.retire = 1'b1; w.next = FETCH0;
      end
      LD_MIS: begin w.trap = 1'b1; w.cause = C_LMIS; w.pc_we = 1'b1; w.pc_src = PCS_MTVEC; w.next = FETCH0; end

      // Stores: compute addr -> check alignment -> issue write -> wait -> advance PC
      ST0: begin w.alu_a = UA_A; w.alu_b = UB_IMM; w.t_we = 1'b1; w.next = ST1; end
      ST1: begin w.jam = J_ADDR_MIS; w.next = ST2; end
      ST2: begin w.mem_op = MOP_STORE; w.next = ST3; end
      ST3: begin w.jam = J_MEM; w.next = ST3; end
      ST4: begin
        w.alu_a = UA_PC; w.alu_b = UB_FOUR; w.pc_we = 1'b1; w.pc_src = PCS_ALU;
        w.retire = 1'b1; w.next = FETCH0;
      end
      ST_MIS: begin w.trap = 1'b1; w.cause = C_SMIS; w.pc_we = 1'b1; w.pc_src = PCS_MTVEC; w.next = FETCH0; end

      // RV32M multiply/divide: start unit, poll md_valid, then writeback
      MD0: begin w.md_start = 1'b1; w.next = MD1; end
      MD1: begin w.jam = J_MD; w.next = MD1; end
      MD2: begin
        w.rf_we = 1'b1; w.wb_src = WBS_MD;
        w.alu_a = UA_PC; w.alu_b = UB_FOUR; w.pc_we = 1'b1; w.pc_src = PCS_ALU;
        w.retire = 1'b1; w.next = FETCH0;
      end

      // CSR and system instructions
      CSR0: begin w.jam = J_CSR_ILL; w.next = CSR1; end
      CSR1: begin
        w.csr_exec = 1'b1; w.rf_we = 1'b1; w.wb_src = WBS_CSR;
        w.alu_a = UA_PC; w.alu_b = UB_FOUR; w.pc_we = 1'b1; w.pc_src = PCS_ALU;
        w.retire = 1'b1; w.next = FETCH0;
      end
      CSR_ILL: begin w.trap = 1'b1; w.cause = C_ILL; w.pc_we = 1'b1; w.pc_src = PCS_MTVEC; w.next = FETCH0; end

      ECALL0: begin w.trap = 1'b1; w.cause = C_ECALL; w.pc_we = 1'b1; w.pc_src = PCS_MTVEC; w.next = FETCH0; end
      EBRK0:  begin w.trap = 1'b1; w.cause = C_BRK;   w.pc_we = 1'b1; w.pc_src = PCS_MTVEC; w.next = FETCH0; end
      ILL0:   begin w.trap = 1'b1; w.cause = C_ILL;   w.pc_we = 1'b1; w.pc_src = PCS_MTVEC; w.next = FETCH0; end
      MRET0:  begin w.mret = 1'b1; w.pc_we = 1'b1; w.pc_src = PCS_MEPC; w.retire = 1'b1; w.next = FETCH0; end
      NOP0: begin
        w.alu_a = UA_PC; w.alu_b = UB_FOUR; w.pc_we = 1'b1; w.pc_src = PCS_ALU;
        w.retire = 1'b1; w.next = FETCH0;
      end

      // External/timer interrupt entry
      IRQ0: begin w.trap = 1'b1; w.cause = C_IRQ; w.pc_we = 1'b1; w.pc_src = PCS_MTVEC; w.next = FETCH0; end

      default: begin w.next = FETCH0; end
    endcase
  end

  always_ff @(posedge clk) mir <= w;

endmodule


import rv_pkg::*;
import mc_pkg::*;

// Maps decoded instruction ID to the entry address of its microcode routine.
module mc_dispatch
(
  input  instr_id_e  id,
  output logic [6:0] addr
);
  always_comb begin
    case (id)
      I_LUI:                                      addr = LUI0;
      I_AUIPC:                                    addr = WB_T;  // DECODE already put PC+imm in T
      I_JAL:                                      addr = JAL0;
      I_JALR:                                     addr = JALR0;
      I_BEQ, I_BNE, I_BLT, I_BGE, I_BLTU, I_BGEU: addr = BR0;
      I_LB, I_LH, I_LW, I_LBU, I_LHU:             addr = LD0;
      I_SB, I_SH, I_SW:                           addr = ST0;
      I_ADDI, I_SLTI, I_SLTIU, I_XORI, I_ORI, I_ANDI,
      I_SLLI, I_SRLI, I_SRAI:                     addr = OP_I;
      I_ADD, I_SUB, I_SLL, I_SLT, I_SLTU, I_XOR,
      I_SRL, I_SRA, I_OR, I_AND:                  addr = OP_R;
      I_MUL, I_MULH, I_MULHSU, I_MULHU,
      I_DIV, I_DIVU, I_REM, I_REMU:               addr = MD0;
      I_CSRRW, I_CSRRS, I_CSRRC,
      I_CSRRWI, I_CSRRSI, I_CSRRCI:               addr = CSR0;
      I_ECALL:                                    addr = ECALL0;
      I_EBREAK:                                   addr = EBRK0;
      I_MRET:                                     addr = MRET0;
      I_FENCE, I_FENCE_I, I_WFI:                  addr = NOP0;
      default:                                    addr = ILL0;
    endcase
  end
endmodule
