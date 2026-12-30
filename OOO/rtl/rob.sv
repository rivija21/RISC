module rob
  import ooo_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic alloc [W],
  input rob_alloc_t ent [W],
  output rob_ptr_t tail,
  output logic [ROB_W:0] free,
  input cmpl_t cmpl [NPORT],
  input logic viol_valid,
  input rob_ptr_t viol_rob,
  input br_res_t br_res,
  output logic cm_valid [W],
  output logic cm_rd_en [W],
  output logic [4:0] cm_rd [W],
  output preg_t cm_pdst [W],
  output preg_t cm_old [W],
  output logic [1:0] cm_ld_n,
  output logic [1:0] cm_st_n,
  output logic upd_valid,
  output word_t upd_pc,
  output logic upd_taken,
  output word_t upd_target,
  output btb_type_e upd_type,
  output logic upd_cond,
  output ghr_t upd_ghr,
  output logic csr_valid,
  output logic [11:0] csr_addr,
  output logic [2:0] csr_f3,
  output preg_t csr_prs1,
  input word_t csr_rs1_val,
  output word_t csr_src,
  output logic csr_src_nz,
  input word_t csr_rdata,
  input logic csr_illegal,
  output prf_wr_t csr_wr,
  output logic trap_valid,
  output word_t trap_cause,
  output word_t trap_epc,
  output word_t trap_tval,
  output logic mret,
  input word_t mtvec,
  input word_t mepc,
  input logic irq_pending,
  input logic sq_drained,
  output logic flush,
  output word_t flush_pc,
  output logic pf_br,
  output logic pf_mispred,
  output logic pf_replay,
  output word_t tr_pc [W],
  output word_t tr_inst [W],
  output logic tr_st [W],
  output logic tr_is_csr,
  output logic [31:0] tr_id [W],
  output logic tr_irq
);
  rob_ptr_t head, tail_q;
  rob_alloc_t e [ROB_N];
  logic [ROB_N-1:0] done, exc, mispred, taken, replay;
  logic [3:0] cause [ROB_N];
  word_t tval [ROB_N];
  word_t target [ROB_N];

  logic [ROB_W:0] count;
  assign count = tail_q - head;
  assign free = (ROB_W+1)'(ROB_N) - count;
  assign tail = tail_q;

  logic [ROB_W-1:0] i0, i1;
  logic v0, v1, c0, c1;
  assign i0 = ROB_W'(head);
  assign i1 = ROB_W'(head + 1'b1);
  assign v0 = count >= 1;
  assign v1 = count >= 2;

  // traps, CSR, mret, fence.i, and replays only fire at the ROB head
  always_comb begin
    c0 = 0; c1 = 0;
    flush = 0; flush_pc = '0;
    trap_valid = 0; trap_cause = '0; trap_epc = e[i0].pc; trap_tval = '0;
    mret = 0; csr_valid = 0; pf_replay = 0;
    tr_irq = 0;
    if (v0) begin
      if (irq_pending) begin
        trap_valid = 1; trap_cause = 32'h8000_0007; tr_irq = 1;
      end else if (done[i0]) begin
        if (exc[i0]) begin
          trap_valid = 1; trap_cause = {28'b0, cause[i0]}; trap_tval = tval[i0];
        end else if (replay[i0]) begin
          flush = 1; flush_pc = e[i0].pc; pf_replay = 1;
        end else case (e[i0].sys)
          SYS_CSR: begin
            csr_valid = 1;
            if (csr_illegal) begin
              csr_valid = 0;
              trap_valid = 1; trap_cause = {28'b0, EXC_ILLEGAL}; trap_tval = e[i0].inst;
            end else begin
              c0 = 1; flush = 1; flush_pc = e[i0].pc + 32'd4;
            end
          end
          SYS_MRET: begin c0 = 1; mret = 1; flush = 1; flush_pc = mepc; end
          SYS_FENCEI: if (sq_drained) begin c0 = 1; flush = 1; flush_pc = e[i0].pc + 32'd4; end
          default: begin
            c0 = 1;
            c1 = v1 && done[i1] && !exc[i1] && !replay[i1] && e[i1].sys == SYS_NONE
                 && !(e[i0].is_br && e[i1].is_br);
          end
        endcase
      end
    end
    if (trap_valid) begin flush = 1; flush_pc = mtvec; end
  end

  assign csr_addr = e[i0].inst[31:20];
  assign csr_f3 = e[i0].funct3;
  assign csr_prs1 = e[i0].prs1;
  assign csr_src = e[i0].funct3[2] ? {27'b0, e[i0].inst[19:15]} : (e[i0].rs1_en ? csr_rs1_val : '0);
  assign csr_src_nz = e[i0].inst[19:15] != 5'd0;
  assign csr_wr.valid = csr_valid && c0 && e[i0].rd_en;
  assign csr_wr.tag = e[i0].pdst;
  assign csr_wr.data = csr_rdata;

  always_comb begin
    logic cs [W];
    rob_ptr_t idx;
    cs[0] = c0; cs[1] = c1;
    cm_ld_n = 0; cm_st_n = 0;
    upd_valid = 0; upd_pc = '0; upd_taken = 0; upd_target = '0; upd_type = BT_COND; upd_cond = 0; upd_ghr = '0;
    pf_br = 0; pf_mispred = 0;
    for (int s = 0; s < W; s++) begin
      idx = head + rob_ptr_t'(s);
      cm_valid[s] = cs[s];
      cm_rd_en[s] = e[ROB_W'(idx)].rd_en;
      cm_rd[s] = e[ROB_W'(idx)].rd;
      cm_pdst[s] = e[ROB_W'(idx)].pdst;
      cm_old[s] = e[ROB_W'(idx)].old_pdst;
      tr_pc[s] = e[ROB_W'(idx)].pc;
      tr_inst[s] = e[ROB_W'(idx)].inst;
      tr_st[s] = e[ROB_W'(idx)].is_st;
      tr_id[s] = e[ROB_W'(idx)].id;
      if (cs[s]) begin
        if (e[ROB_W'(idx)].is_ld) cm_ld_n++;
        if (e[ROB_W'(idx)].is_st) cm_st_n++;
        if (e[ROB_W'(idx)].is_br) begin
          upd_valid = 1;
          upd_pc = e[ROB_W'(idx)].pc;
          upd_taken = taken[ROB_W'(idx)];
          upd_target = target[ROB_W'(idx)];
          upd_cond = e[ROB_W'(idx)].br_cond;
          upd_ghr = e[ROB_W'(idx)].ghr;
          upd_type = e[ROB_W'(idx)].is_call ? BT_CALL : e[ROB_W'(idx)].is_ret ? BT_RET :
                       e[ROB_W'(idx)].br_cond ? BT_COND : BT_JUMP;
          pf_br = 1;
          pf_mispred = mispred[ROB_W'(idx)];
        end
      end
    end
  end
  assign tr_is_csr = csr_valid && c0;

  always_ff @(posedge clk) begin
    rob_ptr_t t;
    rob_ptr_t h_next;
    if (rst) begin
      head <= '0; tail_q <= '0;
    end else begin
      h_next = head + rob_ptr_t'(c0) + rob_ptr_t'(c1);
      head <= h_next;

      for (int p = 0; p < NPORT; p++)
        if (cmpl[p].valid) begin
          done[ROB_W'(cmpl[p].rob)] <= 1'b1;
          if (cmpl[p].exc) begin
            exc[ROB_W'(cmpl[p].rob)] <= 1'b1;
            cause[ROB_W'(cmpl[p].rob)] <= cmpl[p].cause;
            tval[ROB_W'(cmpl[p].rob)] <= cmpl[p].tval;
          end
          if (cmpl[p].replay) replay[ROB_W'(cmpl[p].rob)] <= 1'b1;
          if (p == 0) begin
            mispred[ROB_W'(cmpl[p].rob)] <= cmpl[p].mispred;
            taken[ROB_W'(cmpl[p].rob)] <= cmpl[p].taken;
            target[ROB_W'(cmpl[p].rob)] <= cmpl[p].target;
          end
        end
      if (viol_valid) replay[ROB_W'(viol_rob)] <= 1'b1;

      if (flush) tail_q <= h_next;
      else if (br_res.valid && br_res.mispredict) tail_q <= br_res.rob + 1'b1;
      else begin
        t = tail_q;
        for (int s = 0; s < W; s++)
          if (alloc[s]) begin
            e[ROB_W'(t)] <= ent[s];
            done[ROB_W'(t)] <= ent[s].done;
            exc[ROB_W'(t)] <= ent[s].exc;
            cause[ROB_W'(t)] <= ent[s].cause;
            tval[ROB_W'(t)] <= ent[s].tval;
            replay[ROB_W'(t)] <= 1'b0;
            mispred[ROB_W'(t)] <= 1'b0;
            taken[ROB_W'(t)] <= 1'b0;
            t = t + 1'b1;
          end
        tail_q <= t;
      end
    end
  end
endmodule
