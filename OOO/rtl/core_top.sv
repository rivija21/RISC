module core_top
  import ooo_pkg::*;
(
  input logic clk,
  input logic rst,
  output logic imem_req,
  output word_t imem_addr,
  input word_t imem_rdata [W],
  output logic dmem_rd_req,
  output word_t dmem_rd_addr,
  input word_t dmem_rd_data,
  output logic dmem_wr_req,
  output word_t dmem_wr_addr,
  output word_t dmem_wr_data,
  output logic [3:0] dmem_wr_strb,
  input logic irq_mtip,
  output logic tr_valid [W],
  output word_t tr_pc [W],
  output word_t tr_inst [W],
  output logic tr_rd_en [W],
  output logic [4:0] tr_rd [W],
  output word_t tr_wdata [W],
  output logic tr_st [W],
  output word_t tr_st_addr [W],
  output word_t tr_st_data [W],
  output logic [3:0] tr_st_strb [W],
  output logic [31:0] tr_id [W],
  output logic tr_trap,
  output logic tr_irq,
  output word_t tr_cause,
  output word_t tr_epc,
  output word_t tr_tval,
  output logic [63:0] perf [NHPM + 2]
);
  br_res_t br_res;
  logic flush;
  word_t flush_pc;
  logic br_mis;
  logic fe_redirect;
  word_t fe_redirect_pc;

  assign br_mis = br_res.valid && br_res.mispredict;
  assign fe_redirect = flush || br_mis;
  assign fe_redirect_pc = flush ? flush_pc : br_res.target;

  // front end
  logic push_valid [W];
  fb_entry_t push [W];
  logic [$clog2(FB_N):0] fb_count;
  logic fb_valid [W];
  fb_entry_t fb_head [W];
  logic [1:0] pop_n;
  dec_uop_t grp [W];

  ghr_t rec_ghr;
  ras_ptr_t rec_ras_ptr;
  word_t rec_ras_top;
  lq_ptr_t rec_lq;
  sq_ptr_t rec_sq;

  logic upd_valid, upd_taken, upd_cond;
  word_t upd_pc, upd_target;
  btb_type_e upd_type;
  ghr_t upd_ghr;

  fetch u_fetch (
    .clk, .rst, .imem_req, .imem_addr, .imem_rdata,
    .redirect(fe_redirect), .redirect_pc(fe_redirect_pc),
    .fb_count, .push_valid, .push,
    .rec_valid(br_mis && !flush), .rec_ghr, .rec_shift(br_res.br_cond), .rec_taken(br_res.taken),
    .rec_ras_ptr, .rec_ras_top, .rec_push(br_res.is_call), .rec_push_addr(br_res.pc + 32'd4),
    .rec_pop(br_res.is_ret), .flush,
    .upd_valid, .upd_pc, .upd_taken, .upd_target, .upd_type, .upd_cond, .upd_ghr
  );

  fetch_buffer u_fb (
    .clk, .rst, .flush(fe_redirect), .push_valid, .push, .pop_n,
    .count(fb_count), .head_valid(fb_valid), .head(fb_head)
  );

  logic disp_fire;
  decode u_dec (
    .clk, .rst, .flush(fe_redirect), .fb_valid, .fb_head, .pop_n,
    .accept(disp_fire), .group(grp)
  );

  // rename and dispatch
  preg_t prs1 [W], prs2 [W], pdst [W], old_pdst [W];
  brtag_t br_tag [W];
  brmask_t br_mask [W];
  logic [PREG_W:0] free_count;
  logic tag_avail;
  lq_ptr_t ckpt_lq;
  sq_ptr_t ckpt_sq;

  logic cm_valid [W], cm_rd_en [W];
  logic [4:0] cm_rd [W];
  preg_t cm_pdst [W], cm_old [W];
  logic [1:0] cm_ld_n, cm_st_n;

  rename u_ren (
    .clk, .rst, .grp, .fire(disp_fire),
    .prs1, .prs2, .pdst, .old_pdst, .br_tag, .br_mask, .free_count, .tag_avail,
    .ckpt_lq, .ckpt_sq, .br_res, .rec_ghr, .rec_ras_ptr, .rec_ras_top, .rec_lq, .rec_sq,
    .cm_valid, .cm_rd_en, .cm_rd, .cm_pdst, .cm_old, .flush
  );

  logic [ROB_W:0] rob_free;
  rob_ptr_t rob_tail;
  logic [4:0] iq_int_free, iq_mem_free, iq_md_free;
  lq_ptr_t lq_tail;
  sq_ptr_t sq_tail;
  logic [LQ_W:0] lq_free;
  logic [SQ_W:0] sq_free;
  wake_t [NWAKE-1:0] wake;

  logic enq_int [W], enq_mem [W], enq_md [W];
  uop_t duop [W];
  logic drdy1 [W], drdy2 [W];
  logic rob_alloc [W];
  rob_alloc_t rob_ent [W];
  logic lq_alloc [W], sq_alloc [W];
  logic [1:0] pf_disp, pf_fe, pf_be, pf_rec;
  logic pf_rob_full;

  dispatch u_disp (
    .clk, .rst, .grp, .prs1, .prs2, .pdst, .old_pdst, .br_tag, .br_mask, .free_count, .tag_avail,
    .rob_free, .rob_tail, .iq_int_free, .iq_mem_free, .iq_md_free, .lq_tail, .sq_tail, .lq_free, .sq_free,
    .wake, .br_res, .flush,
    .fire(disp_fire), .enq_int, .enq_mem, .enq_md, .uop(duop), .rdy1(drdy1), .rdy2(drdy2),
    .rob_alloc, .rob_ent, .lq_alloc, .sq_alloc, .ckpt_lq, .ckpt_sq,
    .pf_disp, .pf_fe, .pf_be, .pf_rec, .pf_rob_full
  );

  // issue queues
  logic iss_v [NPORT];
  uop_t iss_u [NPORT];
  wake_t int_wake [2];
  logic md_port_ok;
  logic div_busy;

  logic int_ok [2];
  logic int_iv [2];
  uop_t int_iu [2];
  assign int_ok[0] = 1'b1;
  assign int_ok[1] = 1'b1;

  issue_queue #(.N(IQ_INT_N), .PORTS(2), .KIND(0)) u_iq_int (
    .clk, .rst, .enq(enq_int), .enq_uop(duop), .enq_rdy1(drdy1), .enq_rdy2(drdy2),
    .wake, .br_res, .flush, .port_ok(int_ok), .free_count(iq_int_free),
    .iss_valid(int_iv), .iss_uop(int_iu), .spec_wake(int_wake)
  );

  logic md_ok [1], md_iv [1], mem_ok [1], mem_iv [1];
  uop_t md_iu [1], mem_iu [1];
  wake_t md_sw [1], mem_sw [1];
  assign md_ok[0] = md_port_ok;
  assign mem_ok[0] = 1'b1;

  issue_queue #(.N(IQ_MD_N), .PORTS(1), .KIND(2)) u_iq_md (
    .clk, .rst, .enq(enq_md), .enq_uop(duop), .enq_rdy1(drdy1), .enq_rdy2(drdy2),
    .wake, .br_res, .flush, .port_ok(md_ok), .free_count(iq_md_free),
    .iss_valid(md_iv), .iss_uop(md_iu), .spec_wake(md_sw)
  );

  issue_queue #(.N(IQ_MEM_N), .PORTS(1), .KIND(1)) u_iq_mem (
    .clk, .rst, .enq(enq_mem), .enq_uop(duop), .enq_rdy1(drdy1), .enq_rdy2(drdy2),
    .wake, .br_res, .flush, .port_ok(mem_ok), .free_count(iq_mem_free),
    .iss_valid(mem_iv), .iss_uop(mem_iu), .spec_wake(mem_sw)
  );

  assign iss_v[0] = int_iv[0]; assign iss_u[0] = int_iu[0];
  assign iss_v[1] = int_iv[1]; assign iss_u[1] = int_iu[1];
  assign iss_v[2] = md_iv[0]; assign iss_u[2] = md_iu[0];
  assign iss_v[3] = mem_iv[0]; assign iss_u[3] = mem_iu[0];

  // reg read and execute pipeline
  logic rr_v [NPORT], ex_v [NPORT];
  uop_t rr_u [NPORT], ex_u [NPORT];
  word_t ex_a [NPORT], ex_b [NPORT];

  localparam int NRD = 2 * NPORT + 3;
  preg_t prf_raddr [NRD];
  word_t prf_rdata [NRD];
  prf_wr_t prf_wr [5];

  always_comb
    for (int p = 0; p < NPORT; p++) begin
      prf_raddr[2*p] = rr_u[p].prs1;
      prf_raddr[2*p+1] = rr_u[p].prs2;
    end

  always_ff @(posedge clk) begin
    for (int p = 0; p < NPORT; p++) begin
      if (rst || flush) begin
        rr_v[p] <= 1'b0; ex_v[p] <= 1'b0;
      end else begin
        rr_v[p] <= iss_v[p] && !br_killed(iss_u[p].br_mask, br_res);
        rr_u[p] <= iss_u[p];
        rr_u[p].br_mask <= br_clear(iss_u[p].br_mask, br_res);
        ex_v[p] <= rr_v[p] && !br_killed(rr_u[p].br_mask, br_res);
        ex_u[p] <= rr_u[p];
        ex_u[p].br_mask <= br_clear(rr_u[p].br_mask, br_res);
        ex_a[p] <= rr_u[p].rs1_en ? prf_rdata[2*p] : '0;
        ex_b[p] <= rr_u[p].rs2_en ? prf_rdata[2*p+1] : '0;
      end
    end
  end

  logic wb_v [2];
  uop_t wb_u [2];
  word_t wb_data [2];
  word_t opa [NPORT], opb [NPORT];

  always_comb
    for (int p = 0; p < NPORT; p++) begin
      opa[p] = ex_a[p];
      opb[p] = ex_b[p];
      for (int q = 0; q < 2; q++) begin
        if (wb_v[q] && wb_u[q].rd_en && ex_u[p].rs1_en && wb_u[q].pdst == ex_u[p].prs1) opa[p] = wb_data[q];
        if (wb_v[q] && wb_u[q].rd_en && ex_u[p].rs2_en && wb_u[q].pdst == ex_u[p].prs2) opb[p] = wb_data[q];
      end
    end

  word_t ex_res [2], ex_tgt [2];
  logic ex_tkn [2], ex_mis [2], ex_exc [2];

  exu_int #(.HAS_BRU(1)) u_exu0 (.u(ex_u[0]), .a(opa[0]), .b(opb[0]), .result(ex_res[0]),
    .taken(ex_tkn[0]), .target(ex_tgt[0]), .mispred(ex_mis[0]), .exc(ex_exc[0]));
  exu_int #(.HAS_BRU(0)) u_exu1 (.u(ex_u[1]), .a(opa[1]), .b(opb[1]), .result(ex_res[1]),
    .taken(ex_tkn[1]), .target(ex_tgt[1]), .mispred(ex_mis[1]), .exc(ex_exc[1]));

  logic wb_tkn, wb_mis, wb_exc;
  word_t wb_tgt;

  always_ff @(posedge clk) begin
    for (int q = 0; q < 2; q++) begin
      if (rst || flush) wb_v[q] <= 1'b0;
      else begin
        wb_v[q] <= ex_v[q] && !br_killed(ex_u[q].br_mask, br_res);
        wb_u[q] <= ex_u[q];
        wb_u[q].br_mask <= br_clear(ex_u[q].br_mask, br_res);
        wb_data[q] <= ex_res[q];
      end
    end
    wb_tkn <= ex_tkn[0];
    wb_tgt <= ex_tgt[0];
    wb_mis <= ex_mis[0];
    wb_exc <= ex_exc[0];
  end

  // resolve branches in wb to keep compare off the recovery critical path
  always_comb begin
    br_res = '0;
    br_res.valid = wb_v[0] && wb_u[0].is_br;
    br_res.mispredict = wb_mis;
    br_res.tag = wb_u[0].br_tag;
    br_res.rob = wb_u[0].rob;
    br_res.target = wb_tgt;
    br_res.pc = wb_u[0].pc;
    br_res.taken = wb_tkn;
    br_res.br_cond = wb_u[0].br_cond;
    br_res.is_call = wb_u[0].is_call;
    br_res.is_ret = wb_u[0].is_ret;
  end

  logic md_out_v;
  uop_t md_out_u;
  word_t md_out_d;

  muldiv u_md (
    .clk, .rst, .flush, .br_res, .start(ex_v[2]), .u(ex_u[2]), .a(opa[2]), .b(opb[2]),
    .div_busy, .out_valid(md_out_v), .out_uop(md_out_u), .out_data(md_out_d)
  );
  assign md_port_ok = !div_busy && !(rr_v[2] && rr_u[2].funct3[2]) && !(ex_v[2] && ex_u[2].funct3[2]);

  prf_wr_t ld_wr;
  wake_t ld_wake;
  cmpl_t lsu_cmpl;
  logic viol_valid, sq_drained;
  rob_ptr_t viol_rob;
  rob_ptr_t alloc_rob [W];
  word_t cm_st_addr [W], cm_st_data [W];
  logic [3:0] cm_st_strb [W];

  always_comb for (int s = 0; s < W; s++) alloc_rob[s] = rob_tail + rob_ptr_t'(s);

  lsu u_lsu (
    .clk, .rst, .flush, .br_res,
    .lq_alloc, .sq_alloc, .alloc_rob, .lq_tail, .sq_tail, .lq_free, .sq_free,
    .rec_lq, .rec_sq,
    .ex_valid(ex_v[3]), .ex_uop(ex_u[3]), .ex_a(opa[3]), .ex_b(opb[3]),
    .cm_ld_n, .cm_st_n,
    .dmem_rd_req, .dmem_rd_addr, .dmem_rd_data, .dmem_wr_req, .dmem_wr_addr, .dmem_wr_data, .dmem_wr_strb,
    .ld_wr, .ld_wake, .cmpl(lsu_cmpl), .viol_valid, .viol_rob, .sq_drained,
    .cm_st_addr, .cm_st_data, .cm_st_strb
  );

  prf_wr_t csr_wr;
  cmpl_t cmpl [NPORT];

  always_comb begin
    prf_wr[0] = '{valid: wb_v[0] && wb_u[0].rd_en, tag: wb_u[0].pdst, data: wb_data[0]};
    prf_wr[1] = '{valid: wb_v[1] && wb_u[1].rd_en, tag: wb_u[1].pdst, data: wb_data[1]};
    prf_wr[2] = '{valid: md_out_v && md_out_u.rd_en, tag: md_out_u.pdst, data: md_out_d};
    prf_wr[3] = ld_wr;
    prf_wr[4] = csr_wr;

    wake[0] = int_wake[0];
    wake[1] = int_wake[1];
    wake[2] = '{valid: md_out_v && md_out_u.rd_en, tag: md_out_u.pdst};
    wake[3] = ld_wake;

    cmpl[0] = '0;
    cmpl[0].valid = wb_v[0];
    cmpl[0].rob = wb_u[0].rob;
    cmpl[0].exc = wb_u[0].is_br && wb_exc;
    cmpl[0].cause = EXC_IADDR_MISALIGN;
    cmpl[0].tval = wb_tgt;
    cmpl[0].mispred = wb_u[0].is_br && wb_mis;
    cmpl[0].taken = wb_tkn;
    cmpl[0].target = wb_tgt;
    cmpl[1] = '0;
    cmpl[1].valid = wb_v[1];
    cmpl[1].rob = wb_u[1].rob;
    cmpl[2] = '0;
    cmpl[2].valid = md_out_v;
    cmpl[2].rob = md_out_u.rob;
    cmpl[3] = lsu_cmpl;
  end

  preg_t csr_prs1;
  assign prf_raddr[2*NPORT] = csr_prs1;
  assign prf_raddr[2*NPORT + 1] = cm_pdst[0];
  assign prf_raddr[2*NPORT + 2] = cm_pdst[1];

  prf #(.NR(NRD), .NW(5)) u_prf (.clk, .raddr(prf_raddr), .rdata(prf_rdata), .wr(prf_wr));

  logic csr_valid, csr_src_nz, csr_illegal, trap_valid, mret, irq_pending, tr_is_csr;
  logic [11:0] csr_addr;
  logic [2:0] csr_f3;
  word_t csr_src, csr_rdata, trap_cause, trap_epc, trap_tval, mtvec, mepc;
  logic pf_br, pf_mispred, pf_replay;
  word_t rtr_pc [W], rtr_inst [W];
  logic rtr_st [W];
  logic [31:0] rtr_id [W];

  rob u_rob (
    .clk, .rst, .alloc(rob_alloc), .ent(rob_ent), .tail(rob_tail), .free(rob_free),
    .cmpl, .viol_valid, .viol_rob, .br_res,
    .cm_valid, .cm_rd_en, .cm_rd, .cm_pdst, .cm_old, .cm_ld_n, .cm_st_n,
    .upd_valid, .upd_pc, .upd_taken, .upd_target, .upd_type, .upd_cond, .upd_ghr,
    .csr_valid, .csr_addr, .csr_f3, .csr_prs1, .csr_rs1_val(prf_rdata[2*NPORT]), .csr_src, .csr_src_nz,
    .csr_rdata, .csr_illegal, .csr_wr,
    .trap_valid, .trap_cause, .trap_epc, .trap_tval, .mret, .mtvec, .mepc, .irq_pending, .sq_drained,
    .flush, .flush_pc, .pf_br, .pf_mispred, .pf_replay,
    .tr_pc(rtr_pc), .tr_inst(rtr_inst), .tr_st(rtr_st), .tr_is_csr, .tr_id(rtr_id), .tr_irq
  );

  logic [1:0] hpm_inc [NHPM];
  always_comb begin
    hpm_inc[0] = {1'b0, pf_br};
    hpm_inc[1] = {1'b0, pf_mispred};
    hpm_inc[2] = pf_fe;
    hpm_inc[3] = pf_be;
    hpm_inc[4] = pf_disp;
    hpm_inc[5] = pf_rec;
    hpm_inc[6] = {1'b0, pf_replay};
    hpm_inc[7] = {1'b0, pf_rob_full};
  end

  csr u_csr (
    .clk, .rst, .op_valid(csr_valid), .addr(csr_addr), .f3(csr_f3), .src(csr_src), .src_field_nz(csr_src_nz),
    .rdata(csr_rdata), .illegal(csr_illegal),
    .trap_valid, .trap_cause, .trap_epc, .trap_tval, .mret, .mtvec, .mepc, .irq_mtip, .irq_pending,
    .retire_n(2'(cm_valid[0]) + 2'(cm_valid[1])), .hpm_inc, .perf
  );

  always_comb begin
    logic [1:0] si;
    si = 0;
    for (int s = 0; s < W; s++) begin
      tr_valid[s] = cm_valid[s];
      tr_pc[s] = rtr_pc[s];
      tr_inst[s] = rtr_inst[s];
      tr_rd_en[s] = cm_rd_en[s];
      tr_rd[s] = cm_rd[s];
      tr_wdata[s] = (s == 0 && tr_is_csr) ? csr_rdata : prf_rdata[2*NPORT + 1 + s];
      tr_st[s] = rtr_st[s];
      tr_id[s] = rtr_id[s];
      tr_st_addr[s] = cm_st_addr[si[0]];
      tr_st_data[s] = cm_st_data[si[0]];
      tr_st_strb[s] = cm_st_strb[si[0]];
      if (cm_valid[s] && rtr_st[s]) si++;
    end
    tr_trap = trap_valid;
    tr_cause = trap_cause;
    tr_epc = trap_epc;
    tr_tval = trap_tval;
  end
`ifdef PIPEVIEW
  // stage ids: 0=F 1=Dc 2=Rn 3=Is 4=Rr 5=Ex 6=Mem 7=Wb 8=Cm
  import "DPI-C" function void pv_fetch(input int unsigned id, input int unsigned pc, input int unsigned inst);
  import "DPI-C" function void pv_stage(input int unsigned id, input int unsigned stage);
  import "DPI-C" function void pv_retire(input int unsigned id);
  always_ff @(posedge clk) if (!rst) begin
    for (int s = 0; s < W; s++) begin
      if (push_valid[s]) pv_fetch(push[s].id, push[s].pc, push[s].inst);
      if (u_dec.can_load && !fe_redirect && u_dec.pop_n > 2'(s)) pv_stage(fb_head[s].id, 1);
      if (disp_fire && grp[s].valid) pv_stage(grp[s].id, 2);
      if (cm_valid[s]) begin pv_stage(rtr_id[s], 8); pv_retire(rtr_id[s]); end
    end
    for (int p = 0; p < NPORT; p++) begin
      if (iss_v[p]) pv_stage(iss_u[p].id, 3);
      if (rr_v[p]) pv_stage(rr_u[p].id, 4);
      if (ex_v[p]) pv_stage(ex_u[p].id, 5);
    end
    if (u_lsu.m_valid) pv_stage(u_lsu.m_uop.id, 6);
    for (int q = 0; q < 2; q++) if (wb_v[q]) pv_stage(wb_u[q].id, 7);
    if (md_out_v) pv_stage(md_out_u.id, 7);
    if (u_lsu.w_valid) pv_stage(u_lsu.w_uop.id, 7);
  end
`endif
endmodule
