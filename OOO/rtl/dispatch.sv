module dispatch
  import ooo_pkg::*;
(
  input logic clk,
  input logic rst,
  input dec_uop_t grp [W],
  input preg_t prs1 [W],
  input preg_t prs2 [W],
  input preg_t pdst [W],
  input preg_t old_pdst [W],
  input brtag_t br_tag [W],
  input brmask_t br_mask [W],
  input logic [PREG_W:0] free_count,
  input logic tag_avail,
  input logic [ROB_W:0] rob_free,
  input rob_ptr_t rob_tail,
  input logic [4:0] iq_int_free,
  input logic [4:0] iq_mem_free,
  input logic [4:0] iq_md_free,
  input lq_ptr_t lq_tail,
  input sq_ptr_t sq_tail,
  input logic [LQ_W:0] lq_free,
  input logic [SQ_W:0] sq_free,
  input wake_t [NWAKE-1:0] wake,
  input br_res_t br_res,
  input logic flush,
  output logic fire,
  output logic enq_int [W],
  output logic enq_mem [W],
  output logic enq_md [W],
  output uop_t uop [W],
  output logic rdy1 [W],
  output logic rdy2 [W],
  output logic rob_alloc [W],
  output rob_alloc_t rob_ent [W],
  output logic lq_alloc [W],
  output logic sq_alloc [W],
  output lq_ptr_t ckpt_lq,
  output sq_ptr_t ckpt_sq,
  output logic [1:0] pf_disp, pf_fe, pf_be, pf_rec,
  output logic pf_rob_full
);
  logic [PRF_N-1:0] ready;
  logic recovering;
  logic kill_now;

  assign kill_now = flush || (br_res.valid && br_res.mispredict);

  logic [1:0] n_v, n_rd, n_int, n_mem, n_md, n_ld, n_st;
  logic has_br, ok;
  always_comb begin
    n_v = 0; n_rd = 0; n_int = 0; n_mem = 0; n_md = 0; n_ld = 0; n_st = 0; has_br = 0;
    for (int s = 0; s < W; s++) if (grp[s].valid) begin
      n_v++;
      if (grp[s].rd_en) n_rd++;
      if (grp[s].iq == IQ_INT) n_int++;
      if (grp[s].iq == IQ_MEM) n_mem++;
      if (grp[s].iq == IQ_MD) n_md++;
      if (grp[s].is_ld) n_ld++;
      if (grp[s].is_st) n_st++;
      if (grp[s].is_br) has_br = 1;
    end
    ok = grp[0].valid
      && rob_free >= (ROB_W+1)'(n_v)
      && free_count >= (PREG_W+1)'(n_rd)
      && (!has_br || tag_avail)
      && iq_int_free >= 5'(n_int) && iq_mem_free >= 5'(n_mem) && iq_md_free >= 5'(n_md)
      && lq_free >= (LQ_W+1)'(n_ld) && sq_free >= (SQ_W+1)'(n_st);
  end
  assign fire = ok && !kill_now;

  logic ld0, st0;
  assign ld0 = grp[0].valid && grp[0].is_ld;
  assign st0 = grp[0].valid && grp[0].is_st;

  function automatic logic src_ready(preg_t p);
    return p == '0 || ready[p] || woken(p, wake);
  endfunction

  always_comb begin
    for (int s = 0; s < W; s++) begin
      uop[s] = '0;
      uop[s].pc = grp[s].pc;
      uop[s].imm = grp[s].imm;
      uop[s].alu_op = grp[s].alu_op;
      uop[s].funct3 = grp[s].funct3;
      uop[s].src1_pc = grp[s].src1_pc;
      uop[s].src2_imm = grp[s].src2_imm;
      uop[s].is_br = grp[s].is_br;
      uop[s].br_cond = grp[s].br_cond;
      uop[s].is_jal = grp[s].is_jal;
      uop[s].is_jalr = grp[s].is_jalr;
      uop[s].is_call = grp[s].is_call;
      uop[s].is_ret = grp[s].is_ret;
      uop[s].is_ld = grp[s].is_ld;
      uop[s].is_st = grp[s].is_st;
      uop[s].rs1_en = grp[s].rs1_en;
      uop[s].rs2_en = grp[s].rs2_en;
      uop[s].rd_en = grp[s].rd_en;
      uop[s].prs1 = prs1[s];
      uop[s].prs2 = prs2[s];
      uop[s].pdst = pdst[s];
      uop[s].rob = rob_tail + rob_ptr_t'(s);
      uop[s].lq = lq_tail + ((s == 1 && ld0) ? lq_ptr_t'(1) : '0);
      uop[s].sq = sq_tail + ((s == 1 && st0) ? sq_ptr_t'(1) : '0);
      uop[s].br_mask = br_mask[s];
      uop[s].br_tag = br_tag[s];
      uop[s].pred_npc = grp[s].pred_npc;
      uop[s].id = grp[s].id;

      rdy1[s] = !grp[s].rs1_en || src_ready(prs1[s]);
      rdy2[s] = !grp[s].rs2_en || src_ready(prs2[s]);
      // slot 1 reading slot 0's dest isn't ready yet
      if (s == 1 && grp[0].valid && grp[0].rd_en) begin
        if (grp[1].rs1_en && prs1[1] == pdst[0]) rdy1[1] = 1'b0;
        if (grp[1].rs2_en && prs2[1] == pdst[0]) rdy2[1] = 1'b0;
      end

      enq_int[s] = fire && grp[s].valid && grp[s].iq == IQ_INT;
      enq_mem[s] = fire && grp[s].valid && grp[s].iq == IQ_MEM;
      enq_md[s] = fire && grp[s].valid && grp[s].iq == IQ_MD;
      lq_alloc[s] = fire && grp[s].valid && grp[s].is_ld;
      sq_alloc[s] = fire && grp[s].valid && grp[s].is_st;
      rob_alloc[s] = fire && grp[s].valid;

      rob_ent[s].pc = grp[s].pc;
      rob_ent[s].inst = grp[s].inst;
      rob_ent[s].rd_en = grp[s].rd_en;
      rob_ent[s].rd = grp[s].rd;
      rob_ent[s].pdst = pdst[s];
      rob_ent[s].old_pdst = old_pdst[s];
      rob_ent[s].prs1 = prs1[s];
      rob_ent[s].rs1_en = grp[s].rs1_en;
      rob_ent[s].is_ld = grp[s].is_ld;
      rob_ent[s].is_st = grp[s].is_st;
      rob_ent[s].is_br = grp[s].is_br;
      rob_ent[s].br_cond = grp[s].br_cond;
      rob_ent[s].is_call = grp[s].is_call;
      rob_ent[s].is_ret = grp[s].is_ret;
      rob_ent[s].is_jalr = grp[s].is_jalr;
      rob_ent[s].sys = grp[s].sys;
      rob_ent[s].funct3 = grp[s].funct3;
      rob_ent[s].done = grp[s].iq == IQ_NONE;
      rob_ent[s].exc = grp[s].exc;
      rob_ent[s].cause = grp[s].exc_cause;
      rob_ent[s].tval = grp[s].exc_tval;
      rob_ent[s].ghr = grp[s].ghr;
      rob_ent[s].id = grp[s].id;
    end
    // include slot 0's LSQ entry if slot 1 is the branch
    ckpt_lq = lq_tail + ((grp[1].valid && grp[1].is_br && ld0) ? lq_ptr_t'(1) : '0);
    ckpt_sq = sq_tail + ((grp[1].valid && grp[1].is_br && st0) ? sq_ptr_t'(1) : '0);
  end

  always_ff @(posedge clk) begin
    if (rst || flush) ready <= '1;
    else begin
      for (int i = 0; i < NWAKE; i++) if (wake[i].valid) ready[wake[i].tag] <= 1'b1;
      for (int s = 0; s < W; s++) if (fire && grp[s].valid && grp[s].rd_en) ready[pdst[s]] <= 1'b0;
    end
  end

  // top-down slot breakdown
  always_comb begin
    pf_disp = 0; pf_fe = 0; pf_be = 0; pf_rec = 0;
    pf_rob_full = grp[0].valid && !fire && !kill_now && rob_free < (ROB_W+1)'(n_v);
    if (kill_now) pf_rec = 2'd2;
    else if (fire) begin
      pf_disp = n_v;
      if (recovering) pf_rec = 2'd2 - n_v; else pf_fe = 2'd2 - n_v;
    end
    else if (grp[0].valid) pf_be = 2'd2;
    else if (recovering) pf_rec = 2'd2;
    else pf_fe = 2'd2;
  end

  always_ff @(posedge clk) begin
    if (rst) recovering <= 1'b0;
    else if (kill_now) recovering <= 1'b1;
    else if (fire) recovering <= 1'b0;
  end
endmodule
