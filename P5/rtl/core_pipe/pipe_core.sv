// 5-stage in-order pipelined RV32IM core (IF -> ID -> EX -> MEM -> WB).
// - Forwarding from EX/MEM and MEM/WB into EX, plus same-cycle WB->ID regfile bypass.
// - 1-cycle load-use (and CSR-use) interlock in ID; multi-cycle stall in EX for RV32M.
// - Static predict-not-taken branches resolved in EX (2-cycle taken penalty).
// - Precise traps and interrupts commit at MEM so older instructions finish cleanly
//   and younger instructions are flushed before modifying state.
//
// Stall/flush priority (highest first):
//   1. trap/MRET in MEM  -> redirect PC, flush IF/ID, ID/EX, EX/MEM
//   2. D-cache miss      -> freeze entire pipe
//   3. MUL/DIV busy      -> hold IF/ID/EX, bubble into MEM
//   4. taken branch/jump -> redirect PC, flush IF/ID and ID/EX
//   5. load-use in ID    -> hold IF/ID, bubble into EX
//   6. I-cache miss      -> hold PC, bubble into ID
module pipe_core
  import rv_pkg::*;
#(
  parameter logic [31:0] RESET_PC = 32'h0000_0000
)(
  input  logic        clk,
  input  logic        rst,
  // Instruction bus (I-cache)
  output logic [31:0] i_addr,
  input  logic [31:0] i_rdata,
  input  logic        i_ready,          // combinational hit
  output logic        i_count,          // fetched word actually advanced into ID
  // Data bus (D-cache / MMIO)
  output logic        d_req,
  output logic        d_we,
  output logic [3:0]  d_be,
  output logic [31:0] d_addr,
  output logic [31:0] d_wdata,
  input  logic [31:0] d_rdata,
  input  logic        d_ready,
  // Interrupts and timer
  input  logic        mtip,
  input  logic        meip,
  input  logic [63:0] mtime,
  // Retire trace (commits in MEM)
  output logic        retire_o,
  output logic [31:0] retire_pc,
  output logic [31:0] retire_instr
);

  // Pipeline registers: IF/ID (d_*), ID/EX (e_*), EX/MEM (m_*), MEM/WB (w_*)
  logic        d_valid;
  logic [31:0] d_pc, d_instr;

  logic        e_valid;
  logic [31:0] e_pc, e_instr, e_rs1v, e_rs2v, e_imm, e_tval;
  logic [4:0]  e_rs1, e_rs2, e_rd;
  ctrl_t       e_ctrl;
  logic        e_exc;
  logic [31:0] e_cause;

  logic        m_valid;
  logic [31:0] m_pc, m_instr, m_result, m_addr, m_sdata, m_csr_src, m_tval;
  logic [4:0]  m_rd;
  ctrl_t       m_ctrl;
  logic        m_exc;
  logic [31:0] m_cause;

  logic        w_valid;                 // regfile write enable in WB
  logic [4:0]  w_rd;
  logic [31:0] w_data;

  // Cross-stage hazard/redirect signals
  logic trap_take, mret_take;           // MEM
  logic freeze;                         // D-cache miss
  logic stall_ex;                       // mul/div busy
  logic redirect_e;                     // taken branch/jump in EX
  logic load_use;                       // load/CSR-use stall in ID
  logic [31:0] mtvec, mepc, target_e;

  // IF stage: PC update and IF/ID register
  logic [31:0] pc_f;
  logic        fetch_ok;

  assign i_addr = pc_f;

  always_ff @(posedge clk) begin
    if (rst)                   pc_f <= RESET_PC;
    else if (trap_take)        pc_f <= mtvec;
    else if (mret_take)        pc_f <= mepc;
    else if (freeze || stall_ex) ;                     // hold
    else if (redirect_e)       pc_f <= target_e;
    else if (load_use)         ;                       // hold
    else if (i_ready)          pc_f <= pc_f + 32'd4;   // predict not taken
  end

  assign fetch_ok = !trap_take && !mret_take && !freeze && !stall_ex &&
                    !redirect_e && !load_use && i_ready;
  assign i_count  = fetch_ok;

  always_ff @(posedge clk) begin
    if (rst || trap_take || mret_take) d_valid <= 1'b0;
    else if (freeze || stall_ex)       ;               // hold
    else if (redirect_e)               d_valid <= 1'b0; // flush wrong-path fetch
    else if (load_use)                 ;               // hold
    else begin
      d_valid <= i_ready;                              // insert bubble on I-cache miss
      d_pc    <= pc_f;
      d_instr <= i_rdata;
    end
  end

  // ID stage: decode, regfile read (with WB bypass), and load-use hazard check
  ctrl_t       ctrl_d;
  logic [4:0]  rs1_d, rs2_d, rd_d;
  logic [31:0] rs1v_d, rs2v_d, imm_d;
  logic [6:0]  opc_d;
  logic [2:0]  f3_d;

  assign opc_d = d_instr[6:0];
  assign f3_d  = d_instr[14:12];
  assign rs1_d = d_instr[19:15];
  assign rs2_d = d_instr[24:20];
  assign rd_d  = d_instr[11:7];

  control_hardwired #(.HAS_M(1'b1)) u_ctrl (.instr(d_instr), .ctrl(ctrl_d));
  imm_gen u_imm (.instr(d_instr), .sel(ctrl_d.imm_type), .imm(imm_d));

  regfile #(.BYPASS(1'b1)) u_rf (
    .clk, .ra1(rs1_d), .ra2(rs2_d), .rd1(rs1v_d), .rd2(rs2v_d),
    .we(w_valid), .wa(w_rd), .wd(w_data)
  );

  // Track which source registers are actually read to avoid false load-use stalls
  logic rs1_used, rs2_used;
  assign rs1_used = !(opc_d == OPC_LUI || opc_d == OPC_AUIPC || opc_d == OPC_JAL) &&
                    !(opc_d == OPC_SYSTEM && (f3_d == 3'b000 || f3_d[2]));
  assign rs2_used = (opc_d == OPC_OP) || (opc_d == OPC_BRANCH) || (opc_d == OPC_STORE);

  // Loads and CSR reads don't produce their value until MEM, so stall ID by 1 cycle
  assign load_use = d_valid && e_valid && (e_ctrl.mem_read || e_ctrl.csr) &&
                    (e_rd != 5'd0) &&
                    ((rs1_used && e_rd == rs1_d) || (rs2_used && e_rd == rs2_d));

  // Decode-stage exceptions (carried forward to MEM for precise trap handling)
  logic        exc_d;
  logic [31:0] cause_d, tval_d;
  always_comb begin
    exc_d = 1'b1; tval_d = 32'b0;
    if (ctrl_d.illegal)     begin cause_d = CAUSE_ILLEGAL_INSTR; tval_d = d_instr; end
    else if (ctrl_d.ecall)        cause_d = CAUSE_ECALL_M;
    else if (ctrl_d.ebreak)       cause_d = CAUSE_BREAKPOINT;
    else begin exc_d = 1'b0;      cause_d = 32'b0; end
  end

  // EX stage: forwarding, ALU, branch resolution, and RV32M
  // EX/MEM forwarding is skipped for loads/CSRs because their data isn't ready until MEM/WB.
  logic        fwd_m_ok;
  logic [31:0] fwd_a, fwd_b;
  assign fwd_m_ok = m_valid && m_ctrl.reg_write && (m_rd != 5'd0) &&
                    !m_ctrl.mem_read && !m_ctrl.csr;

  always_comb begin
    if      (fwd_m_ok && m_rd == e_rs1)                 fwd_a = m_result;   // from EX/MEM
    else if (w_valid && w_rd != 5'd0 && w_rd == e_rs1)  fwd_a = w_data;     // from MEM/WB
    else                                                fwd_a = e_rs1v;
    if      (fwd_m_ok && m_rd == e_rs2)                 fwd_b = m_result;
    else if (w_valid && w_rd != 5'd0 && w_rd == e_rs2)  fwd_b = w_data;
    else                                                fwd_b = e_rs2v;
  end

  logic [31:0] alu_a, alu_b, alu_y;
  logic        z_unused, n_unused, v_unused;
  always_comb begin
    case (e_ctrl.a_sel)
      A_PC:    alu_a = e_pc;
      A_ZERO:  alu_a = 32'b0;
      default: alu_a = fwd_a;
    endcase
    alu_b = (e_ctrl.b_sel == B_IMM) ? e_imm : fwd_b;
  end
  alu u_alu (.a(alu_a), .b(alu_b), .op(e_ctrl.alu_op), .y(alu_y),
             .zero(z_unused), .negative(n_unused), .overflow(v_unused));

  // Branch/jump evaluation
  logic [2:0] f3_e;
  logic       br_cond, take_e;
  assign f3_e = e_instr[14:12];
  branch_unit u_br (.funct3(f3_e), .a(fwd_a), .b(fwd_b), .taken(br_cond));
  assign take_e   = e_ctrl.jal || e_ctrl.jalr || (e_ctrl.branch && br_cond);
  assign target_e = {alu_y[31:1], 1'b0};

  // EX-stage alignment exceptions (prioritizing any earlier ID exception)
  logic        exc_e;
  logic [31:0] cause_e, tval_e;
  always_comb begin
    exc_e = 1'b1; cause_e = e_cause; tval_e = e_tval;
    if (e_exc) ;
    else if (take_e && target_e[1])
      begin cause_e = CAUSE_INSTR_MISALIGNED; tval_e = target_e; end
    else if (e_ctrl.mem_read && lsu_misaligned(alu_y[1:0], f3_e))
      begin cause_e = CAUSE_LOAD_MISALIGNED;  tval_e = alu_y;    end
    else if (e_ctrl.mem_write && lsu_misaligned(alu_y[1:0], f3_e))
      begin cause_e = CAUSE_STORE_MISALIGNED; tval_e = alu_y;    end
    else exc_e = 1'b0;
  end

  assign redirect_e = e_valid && take_e && !exc_e;

  // Iterative mul/div control: start once on entry to EX, stall EX until md_valid asserts.
  // Aborted immediately if an older instruction in MEM takes a trap or MRET.
  logic        need_md, md_pending, md_busy, md_valid, md_start;
  logic [31:0] md_result;
  logic        flush_all;
  assign flush_all = trap_take || mret_take;
  assign need_md   = e_valid && e_ctrl.muldiv && !e_exc;
  assign md_start  = need_md && !md_pending && !flush_all;
  assign stall_ex  = need_md && !(md_pending && md_valid);

  muldiv u_md (
    .clk, .rst, .start(md_start), .abort(flush_all),
    .funct3(f3_e), .a(fwd_a), .b(fwd_b),
    .busy(md_busy), .valid(md_valid), .result(md_result)
  );

  logic ex_advance;
  assign ex_advance = !freeze && !stall_ex;

  always_ff @(posedge clk) begin
    if (rst || flush_all)          md_pending <= 1'b0;
    else if (md_start)             md_pending <= 1'b1;
    else if (ex_advance)           md_pending <= 1'b0;
  end

  logic [31:0] result_e;
  always_comb begin
    case (e_ctrl.wb_sel)
      WB_PC4:  result_e = e_pc + 32'd4;
      WB_MD:   result_e = md_result;
      default: result_e = alu_y;
    endcase
  end

  // ID/EX register
  always_ff @(posedge clk) begin
    if (rst || flush_all) e_valid <= 1'b0;
    else if (freeze) ;
    else if (stall_ex) begin
      // Snapshot forwarded operands while stalled so values aren't lost as MEM/WB drain
      e_rs1v <= fwd_a;
      e_rs2v <= fwd_b;
    end
    else if (redirect_e || load_use) e_valid <= 1'b0;   // flush or load-use bubble
    else begin
      e_valid <= d_valid;
      e_pc    <= d_pc;
      e_instr <= d_instr;
      e_ctrl  <= ctrl_d;
      e_rs1   <= rs1_d;
      e_rs2   <= rs2_d;
      e_rd    <= rd_d;
      e_rs1v  <= rs1v_d;
      e_rs2v  <= rs2v_d;
      e_imm   <= imm_d;
      e_exc   <= exc_d;
      e_cause <= cause_d;
      e_tval  <= tval_d;
    end
  end

  // EX/MEM register
  always_ff @(posedge clk) begin
    if (rst || flush_all) m_valid <= 1'b0;
    else if (freeze) ;
    else if (stall_ex) m_valid <= 1'b0;                 // bubble while mul/div runs
    else begin
      m_valid   <= e_valid;
      m_pc      <= e_pc;
      m_instr   <= e_instr;
      m_ctrl    <= e_ctrl;
      m_rd      <= e_rd;
      m_result  <= result_e;
      m_addr    <= alu_y;
      m_sdata   <= fwd_b;
      m_csr_src <= f3_e[2] ? {27'b0, e_instr[19:15]} : fwd_a;   // uimm or rs1
      m_exc     <= exc_e;
      m_cause   <= cause_e;
      m_tval    <= tval_e;
    end
  end

  // MEM stage: data memory/MMIO, CSR access, and commit/trap point
  logic [2:0]  f3_m;
  logic [31:0] csr_rdata, irq_cause;
  logic        csr_illegal, irq_pending, csr_wr_intent;
  assign f3_m          = m_instr[14:12];
  assign csr_wr_intent = (f3_m[1:0] == 2'b01) || (m_instr[19:15] != 5'd0);

  // Fold CSR legality check into the instruction's exception status
  logic        exc_m;
  logic [31:0] cause_m, tval_m;
  always_comb begin
    exc_m = m_exc; cause_m = m_cause; tval_m = m_tval;
    if (!m_exc && m_ctrl.csr && csr_illegal) begin
      exc_m = 1'b1; cause_m = CAUSE_ILLEGAL_INSTR; tval_m = m_instr;
    end
  end

  assign trap_take = m_valid && (irq_pending || exc_m);
  assign mret_take = m_valid && m_ctrl.mret && !trap_take;

  logic [35:0] st_m;
  assign st_m    = lsu_store(m_sdata, m_addr[1:0], f3_m);
  assign d_req   = m_valid && (m_ctrl.mem_read || m_ctrl.mem_write) && !trap_take;
  assign d_we    = m_ctrl.mem_write;
  assign d_addr  = m_addr;
  assign d_wdata = st_m[31:0];
  assign d_be    = st_m[35:32];

  assign freeze  = d_req && !d_ready;                   // stall entire pipe on D-cache miss

  logic commit_m;
  assign commit_m = m_valid && !trap_take && !freeze;

  csr_unit #(.HAS_M(1'b1)) u_csr (
    .clk, .rst,
    .csr_addr(m_instr[31:20]), .csr_cmd(f3_m[1:0]), .csr_src(m_csr_src),
    .csr_wr_intent(csr_wr_intent), .csr_commit(commit_m && m_ctrl.csr),
    .csr_rdata(csr_rdata), .csr_illegal(csr_illegal),
    .trap_take(trap_take),
    .trap_cause(irq_pending ? irq_cause : cause_m),
    .trap_epc(m_pc),
    .trap_tval(irq_pending ? 32'b0 : tval_m),
    .mret_take(mret_take),
    .mtvec_o(mtvec), .mepc_o(mepc),
    .retire(commit_m), .mtime(mtime), .mtip(mtip), .meip(meip),
    .irq_pending(irq_pending), .irq_cause(irq_cause)
  );

  logic [31:0] wb_val_m;
  always_comb begin
    case (m_ctrl.wb_sel)
      WB_MEM:  wb_val_m = lsu_load(d_rdata, m_addr[1:0], f3_m);
      WB_CSR:  wb_val_m = csr_rdata;
      default: wb_val_m = m_result;
    endcase
  end

  // MEM/WB register (drives the register file write port in ID/WB)
  always_ff @(posedge clk) begin
    if (rst)          w_valid <= 1'b0;
    else if (freeze)  ;                                 // hold during D-cache miss
    else begin
      w_valid <= commit_m && m_ctrl.reg_write;
      w_rd    <= m_rd;
      w_data  <= wb_val_m;
    end
  end

  assign retire_o     = commit_m;
  assign retire_pc    = m_pc;
  assign retire_instr = m_instr;

endmodule
