module rename
  import ooo_pkg::*;
(
  input logic clk,
  input logic rst,
  input dec_uop_t grp [W],
  input logic fire,
  output preg_t prs1 [W],
  output preg_t prs2 [W],
  output preg_t pdst [W],
  output preg_t old_pdst [W],
  output brtag_t br_tag [W],
  output brmask_t br_mask [W],
  output logic [PREG_W:0] free_count,
  output logic tag_avail,
  input lq_ptr_t ckpt_lq,
  input sq_ptr_t ckpt_sq,
  input br_res_t br_res,
  output ghr_t rec_ghr,
  output ras_ptr_t rec_ras_ptr,
  output word_t rec_ras_top,
  output lq_ptr_t rec_lq,
  output sq_ptr_t rec_sq,
  input logic cm_valid [W],
  input logic cm_rd_en [W],
  input logic [4:0] cm_rd [W],
  input preg_t cm_pdst [W],
  input preg_t cm_old [W],
  input logic flush
);
  localparam int FW = PREG_W;

  typedef preg_t rat_t [32];

  rat_t rat, rrat;
  preg_t fl [PRF_N];
  logic [FW:0] fl_head, fl_tail, fl_chead;
  brmask_t cur_mask;

  rat_t ck_rat [NBR];
  logic [FW:0] ck_head [NBR];
  brmask_t ck_mask [NBR];
  ghr_t ck_ghr [NBR];
  ras_ptr_t ck_rasp [NBR];
  word_t ck_rast [NBR];
  lq_ptr_t ck_lq [NBR];
  sq_ptr_t ck_sq [NBR];

  logic n0, n1;
  brtag_t free_tag;
  brmask_t mask_eff;
  rat_t rat_a0, rat_a1;

  assign n0 = grp[0].valid && grp[0].rd_en;
  assign n1 = grp[1].valid && grp[1].rd_en;
  assign free_count = fl_tail - fl_head;
  assign tag_avail = cur_mask != '1;

  always_comb begin
    free_tag = '0;
    for (int t = NBR - 1; t >= 0; t--) if (!cur_mask[t]) free_tag = brtag_t'(t);
  end

  assign mask_eff = br_clear(cur_mask, br_res);

  always_comb begin
    pdst[0] = fl[FW'(fl_head)];
    pdst[1] = fl[FW'(fl_head + (FW+1)'(n0))];

    prs1[0] = grp[0].rs1_en ? rat[grp[0].rs1] : '0;
    prs2[0] = grp[0].rs2_en ? rat[grp[0].rs2] : '0;
    old_pdst[0] = rat[grp[0].rd];

    // slot 1 sees slot 0's new dest mapping
    prs1[1] = !grp[1].rs1_en ? '0 : (n0 && grp[0].rd == grp[1].rs1) ? pdst[0] : rat[grp[1].rs1];
    prs2[1] = !grp[1].rs2_en ? '0 : (n0 && grp[0].rd == grp[1].rs2) ? pdst[0] : rat[grp[1].rs2];
    old_pdst[1] = (n0 && grp[0].rd == grp[1].rd) ? pdst[0] : rat[grp[1].rd];

    br_tag[0] = free_tag;
    br_tag[1] = free_tag;
    br_mask[0] = mask_eff;
    br_mask[1] = mask_eff | (grp[0].valid && grp[0].is_br ? tag_oh(free_tag) : '0);

    rat_a0 = rat;
    if (n0) rat_a0[grp[0].rd] = pdst[0];
    rat_a1 = rat_a0;
    if (n1) rat_a1[grp[1].rd] = pdst[1];
  end

  assign rec_ghr = ck_ghr[br_res.tag];
  assign rec_ras_ptr = ck_rasp[br_res.tag];
  assign rec_ras_top = ck_rast[br_res.tag];
  assign rec_lq = ck_lq[br_res.tag];
  assign rec_sq = ck_sq[br_res.tag];

  rat_t rrat_next;
  logic [FW:0] chead_next;
  always_comb begin
    rrat_next = rrat;
    chead_next = fl_chead;
    for (int s = 0; s < W; s++)
      if (cm_valid[s] && cm_rd_en[s]) begin
        rrat_next[cm_rd[s]] = cm_pdst[s];
        chead_next = chead_next + 1'b1;
      end
  end

  logic br_slot;
  logic has_br;
  assign has_br = (grp[0].valid && grp[0].is_br) || (grp[1].valid && grp[1].is_br);
  assign br_slot = !(grp[0].valid && grp[0].is_br);

  always_ff @(posedge clk) begin
    logic [FW:0] tp;
    if (rst) begin
      for (int r = 0; r < 32; r++) begin rat[r] <= preg_t'(r); rrat[r] <= preg_t'(r); end
      for (int i = 0; i < PRF_N; i++) fl[i] <= preg_t'(32 + (i % 32));
      fl_head <= '0; fl_chead <= '0; fl_tail <= (FW+1)'(32);
      cur_mask <= '0;
    end else begin
      rrat <= rrat_next;
      fl_chead <= chead_next;
      tp = fl_tail;
      for (int s = 0; s < W; s++)
        if (cm_valid[s] && cm_rd_en[s]) begin
          fl[FW'(tp)] <= cm_old[s];
          tp = tp + 1'b1;
        end
      fl_tail <= tp;

      for (int t = 0; t < NBR; t++) ck_mask[t] <= br_clear(ck_mask[t], br_res);

      if (flush) begin
        rat <= rrat_next;
        fl_head <= chead_next;
        cur_mask <= '0;
      end else if (br_res.valid && br_res.mispredict) begin
        brmask_t m;
        rat <= ck_rat[br_res.tag];
        fl_head <= ck_head[br_res.tag];
        m = cur_mask & ~tag_oh(br_res.tag);
        // kill younger unresolved branch tags too
        for (int t = 0; t < NBR; t++) if (ck_mask[t][br_res.tag]) m[t] = 1'b0;
        cur_mask <= m;
      end else begin
        cur_mask <= br_clear(cur_mask, br_res) | ((fire && has_br) ? tag_oh(free_tag) : '0);
        if (fire) begin
          rat <= rat_a1;
          fl_head <= fl_head + (FW+1)'(n0) + (FW+1)'(n1);
          if (has_br) begin
            ck_rat[free_tag] <= br_slot ? rat_a1 : rat_a0;
            ck_head[free_tag] <= fl_head + (FW+1)'(n0) + (br_slot ? (FW+1)'(n1) : '0);
            ck_mask[free_tag] <= br_mask[br_slot];
            ck_ghr[free_tag] <= grp[br_slot].ghr;
            ck_rasp[free_tag] <= grp[br_slot].ras_ptr;
            ck_rast[free_tag] <= grp[br_slot].ras_top;
            ck_lq[free_tag] <= ckpt_lq;
            ck_sq[free_tag] <= ckpt_sq;
          end
        end
      end
    end
  end
endmodule
