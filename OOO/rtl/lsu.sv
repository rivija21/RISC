module lsu
  import ooo_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic flush,
  input br_res_t br_res,
  input logic lq_alloc [W],
  input logic sq_alloc [W],
  input rob_ptr_t alloc_rob [W],
  output lq_ptr_t lq_tail,
  output sq_ptr_t sq_tail,
  output logic [LQ_W:0] lq_free,
  output logic [SQ_W:0] sq_free,
  input lq_ptr_t rec_lq,
  input sq_ptr_t rec_sq,
  input logic ex_valid,
  input uop_t ex_uop,
  input word_t ex_a,
  input word_t ex_b,
  input logic [1:0] cm_ld_n,
  input logic [1:0] cm_st_n,
  output logic dmem_rd_req,
  output word_t dmem_rd_addr,
  input word_t dmem_rd_data,
  output logic dmem_wr_req,
  output word_t dmem_wr_addr,
  output word_t dmem_wr_data,
  output logic [3:0] dmem_wr_strb,
  output prf_wr_t ld_wr,
  output wake_t ld_wake,
  output cmpl_t cmpl,
  output logic viol_valid,
  output rob_ptr_t viol_rob,
  output logic sq_drained,
  output word_t cm_st_addr [W],
  output word_t cm_st_data [W],
  output logic [3:0] cm_st_strb [W]
);
  lq_ptr_t lq_head;
  sq_ptr_t sq_head, sq_cmt;
  lq_ptr_t lq_tail_q;
  sq_ptr_t sq_tail_q;

  logic [LQ_N-1:0] lq_av;
  logic [29:0] lq_addr [LQ_N];
  logic [3:0] lq_mask [LQ_N];
  rob_ptr_t lq_rob [LQ_N];
  logic [LQ_N-1:0] lq_fwd;
  sq_ptr_t lq_fsq [LQ_N];

  logic [SQ_N-1:0] sq_av;
  logic [29:0] sq_addr [SQ_N];
  logic [3:0] sq_mask [SQ_N];
  word_t sq_data [SQ_N];

  assign lq_tail = lq_tail_q;
  assign sq_tail = sq_tail_q;
  assign lq_free = (LQ_W+1)'(LQ_N) - (lq_tail_q - lq_head);
  assign sq_free = (SQ_W+1)'(SQ_N) - (sq_tail_q - sq_head);
  assign sq_drained = sq_head == sq_cmt;

  function automatic logic sq_younger(sq_ptr_t a, sq_ptr_t b);
    sq_ptr_t d;
    d = a - b;
    return d != '0 && !d[SQ_W];
  endfunction

  word_t ex_addr;
  logic [3:0] ex_mask;
  logic ex_mis;
  assign ex_addr = ex_a + ex_uop.imm;
  always_comb begin
    case (ex_uop.funct3[1:0])
      2'd0: begin ex_mask = 4'b0001 << ex_addr[1:0]; ex_mis = 1'b0; end
      2'd1: begin ex_mask = 4'b0011 << ex_addr[1:0]; ex_mis = ex_addr[0]; end
      default: begin ex_mask = 4'b1111; ex_mis = ex_addr[1:0] != 2'b00; end
    endcase
  end

  logic m_valid;
  uop_t m_uop;
  word_t m_addr, m_data;
  logic [3:0] m_mask;
  logic m_exc;

  always_ff @(posedge clk) begin
    if (rst || flush) m_valid <= 1'b0;
    else begin
      m_valid <= ex_valid && !br_killed(ex_uop.br_mask, br_res);
      m_uop <= ex_uop;
      m_uop.br_mask <= br_clear(ex_uop.br_mask, br_res);
      m_addr <= ex_addr;
      m_mask <= ex_mask;
      m_data <= ex_b << (8 * ex_addr[1:0]);
      m_exc <= ex_mis;
    end
  end

  // load scans older stores youngest-first for forwarding
  logic fwd_hit, fwd_full;
  sq_ptr_t fwd_ptr;
  word_t fwd_data;
  always_comb begin
    sq_ptr_t p;
    sq_ptr_t n_older;
    fwd_hit = 1'b0; fwd_full = 1'b0; fwd_ptr = '0; fwd_data = '0; p = '0;
    n_older = m_uop.sq - sq_head;
    for (int k = 0; k < SQ_N; k++) begin
      p = m_uop.sq - sq_ptr_t'(k + 1);
      if (!fwd_hit && sq_ptr_t'(k) < n_older && sq_av[SQ_W'(p)] &&
          sq_addr[SQ_W'(p)] == m_addr[31:2] && (sq_mask[SQ_W'(p)] & m_mask) != '0) begin
        fwd_hit = 1'b1;
        fwd_ptr = p;
        fwd_full = (m_mask & ~sq_mask[SQ_W'(p)]) == '0;
        fwd_data = sq_data[SQ_W'(p)];
      end
    end
  end

  // store checks younger executed loads for ordering violations
  always_comb begin
    lq_ptr_t p;
    lq_ptr_t n_younger;
    viol_valid = 1'b0; viol_rob = '0; p = '0;
    n_younger = lq_tail_q - m_uop.lq;
    if (m_valid && m_uop.is_st && !m_exc)
      for (int k = 0; k < LQ_N; k++) begin
        p = m_uop.lq + lq_ptr_t'(k);
        if (!viol_valid && lq_ptr_t'(k) < n_younger && lq_av[LQ_W'(p)] &&
            lq_addr[LQ_W'(p)] == m_addr[31:2] && (lq_mask[LQ_W'(p)] & m_mask) != '0 &&
            !(lq_fwd[LQ_W'(p)] && sq_younger(lq_fsq[LQ_W'(p)], m_uop.sq))) begin
          viol_valid = 1'b1;
          viol_rob = lq_rob[LQ_W'(p)];
        end
      end
  end

  assign dmem_rd_req = m_valid && m_uop.is_ld && !m_exc;
  assign dmem_rd_addr = {m_addr[31:2], 2'b00};

  logic w_valid, w_exc, w_fwd, w_replay;
  uop_t w_uop;
  word_t w_addr, w_fwd_data;

  always_ff @(posedge clk) begin
    if (rst || flush) w_valid <= 1'b0;
    else begin
      w_valid <= m_valid && !br_killed(m_uop.br_mask, br_res);
      w_uop <= m_uop;
      w_uop.br_mask <= br_clear(m_uop.br_mask, br_res);
      w_addr <= m_addr;
      w_exc <= m_exc;
      w_fwd <= m_uop.is_ld && fwd_hit && fwd_full;
      w_replay <= m_uop.is_ld && !m_exc && fwd_hit && !fwd_full;
      w_fwd_data <= fwd_data;
    end
  end

  word_t ld_word, ld_shift, ld_val;
  always_comb begin
    ld_word = w_fwd ? w_fwd_data : dmem_rd_data;
    ld_shift = ld_word >> (8 * w_addr[1:0]);
    case (w_uop.funct3)
      3'd0: ld_val = {{24{ld_shift[7]}}, ld_shift[7:0]};
      3'd1: ld_val = {{16{ld_shift[15]}}, ld_shift[15:0]};
      3'd4: ld_val = {24'b0, ld_shift[7:0]};
      3'd5: ld_val = {16'b0, ld_shift[15:0]};
      default: ld_val = ld_shift;
    endcase
    ld_wr.valid = w_valid && w_uop.is_ld && !w_exc && w_uop.rd_en;
    ld_wr.tag = w_uop.pdst;
    ld_wr.data = ld_val;
    ld_wake.valid = ld_wr.valid;
    ld_wake.tag = w_uop.pdst;
    cmpl = '0;
    cmpl.valid = w_valid;
    cmpl.rob = w_uop.rob;
    cmpl.exc = w_exc;
    cmpl.cause = w_uop.is_ld ? EXC_LD_MISALIGN : EXC_ST_MISALIGN;
    cmpl.tval = w_addr;
    cmpl.replay = w_replay;
  end

  assign dmem_wr_req = !sq_drained;
  assign dmem_wr_addr = {sq_addr[SQ_W'(sq_head)], 2'b00};
  assign dmem_wr_data = sq_data[SQ_W'(sq_head)];
  assign dmem_wr_strb = sq_mask[SQ_W'(sq_head)];

  always_comb
    for (int s = 0; s < W; s++) begin
      cm_st_addr[s] = {sq_addr[SQ_W'(sq_cmt + sq_ptr_t'(s))], 2'b00};
      cm_st_data[s] = sq_data[SQ_W'(sq_cmt + sq_ptr_t'(s))];
      cm_st_strb[s] = sq_mask[SQ_W'(sq_cmt + sq_ptr_t'(s))];
    end

  always_ff @(posedge clk) begin
    lq_ptr_t lt;
    sq_ptr_t st;
    lq_ptr_t lh_next;
    sq_ptr_t sc_next;
    if (rst) begin
      lq_head <= '0; lq_tail_q <= '0; sq_head <= '0; sq_cmt <= '0; sq_tail_q <= '0;
      lq_av <= '0; sq_av <= '0;
    end else begin
      lh_next = lq_head + lq_ptr_t'(cm_ld_n);
      sc_next = sq_cmt + sq_ptr_t'(cm_st_n);
      lq_head <= lh_next;
      sq_cmt <= sc_next;
      if (!sq_drained) sq_head <= sq_head + 1'b1;

      if (m_valid && !m_exc && m_uop.is_ld) begin
        lq_av[LQ_W'(m_uop.lq)] <= 1'b1;
        lq_addr[LQ_W'(m_uop.lq)] <= m_addr[31:2];
        lq_mask[LQ_W'(m_uop.lq)] <= m_mask;
        lq_fwd[LQ_W'(m_uop.lq)] <= fwd_hit && fwd_full;
        lq_fsq[LQ_W'(m_uop.lq)] <= fwd_ptr;
      end
      if (m_valid && !m_exc && m_uop.is_st) begin
        sq_av[SQ_W'(m_uop.sq)] <= 1'b1;
        sq_addr[SQ_W'(m_uop.sq)] <= m_addr[31:2];
        sq_mask[SQ_W'(m_uop.sq)] <= m_mask;
        sq_data[SQ_W'(m_uop.sq)] <= m_data;
      end

      if (flush) begin
        lq_tail_q <= lh_next;
        sq_tail_q <= sc_next;
      end else if (br_res.valid && br_res.mispredict) begin
        lq_tail_q <= rec_lq;
        sq_tail_q <= rec_sq;
      end else begin
        lt = lq_tail_q; st = sq_tail_q;
        for (int s = 0; s < W; s++) begin
          if (lq_alloc[s]) begin
            lq_av[LQ_W'(lt)] <= 1'b0;
            lq_rob[LQ_W'(lt)] <= alloc_rob[s];
            lt = lt + 1'b1;
          end
          if (sq_alloc[s]) begin
            sq_av[SQ_W'(st)] <= 1'b0;
            st = st + 1'b1;
          end
        end
        lq_tail_q <= lt;
        sq_tail_q <= st;
      end
    end
  end
endmodule
