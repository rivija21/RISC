module fetch
  import ooo_pkg::*;
(
  input logic clk,
  input logic rst,
  output logic imem_req,
  output word_t imem_addr,
  input word_t imem_rdata [W],
  input logic redirect,
  input word_t redirect_pc,
  input logic [$clog2(FB_N):0] fb_count,
  output logic push_valid [W],
  output fb_entry_t push [W],
  input logic rec_valid,
  input ghr_t rec_ghr,
  input logic rec_shift,
  input logic rec_taken,
  input ras_ptr_t rec_ras_ptr,
  input word_t rec_ras_top,
  input logic rec_push,
  input word_t rec_push_addr,
  input logic rec_pop,
  input logic flush,
  input logic upd_valid,
  input word_t upd_pc,
  input logic upd_taken,
  input word_t upd_target,
  input btb_type_e upd_type,
  input logic upd_cond,
  input ghr_t upd_ghr
);
  word_t pc_q;

  logic hit [W];
  btb_type_e btype [W];
  word_t tgt [W];
  logic ctr [W];
  ghr_t ghr;
  ras_ptr_t ras_ptr;
  word_t ras_top;

  logic f1_fire;
  logic slot_v [W];
  logic slot_pt [W];
  word_t slot_npc [W];
  logic cti_found, cti_taken, cti_cond, cti_call, cti_ret;
  word_t cti_pc, next_pc;

  // stop the fetch group at the first known control transfer
  always_comb begin
    word_t spc;
    logic t;
    cti_found = 1'b0; cti_taken = 1'b0; cti_cond = 1'b0; cti_call = 1'b0; cti_ret = 1'b0;
    cti_pc = pc_q; next_pc = pc_q + 32'd8;
    for (int s = 0; s < W; s++) begin
      spc = pc_q + 32'(4 * s);
      t = (btype[s] == BT_COND) ? ctr[s] : 1'b1;
      slot_v[s] = !cti_found;
      slot_pt[s] = 1'b0;
      slot_npc[s] = spc + 32'd4;
      if (!cti_found && hit[s]) begin
        cti_found = 1'b1;
        cti_taken = t;
        cti_cond = btype[s] == BT_COND;
        cti_call = btype[s] == BT_CALL;
        cti_ret = btype[s] == BT_RET;
        cti_pc = spc;
        slot_pt[s] = t;
        slot_npc[s] = t ? tgt[s] : spc + 32'd4;
        next_pc = slot_npc[s];
      end
    end
  end

  // leave room for both f2 and this new group so f2 never stalls
  assign f1_fire = !rst && !redirect && (fb_count <= ($clog2(FB_N)+1)'(FB_N - 2 * W));
  assign imem_req = f1_fire;
  assign imem_addr = pc_q;

  bpu u_bpu (
    .clk, .rst, .pc(pc_q),
    .hit, .btype, .target(tgt), .ctr_taken(ctr), .ghr, .ras_ptr, .ras_top,
    .spec_valid(f1_fire), .spec_shift(cti_found && cti_cond), .spec_taken(cti_taken),
    .spec_push(cti_found && cti_call), .spec_push_addr(cti_pc + 32'd4), .spec_pop(cti_found && cti_ret),
    .rec_valid, .rec_ghr, .rec_shift, .rec_taken, .rec_ras_ptr, .rec_ras_top,
    .rec_push, .rec_push_addr, .rec_pop, .flush,
    .upd_valid, .upd_pc, .upd_taken, .upd_target, .upd_type, .upd_cond, .upd_ghr
  );

  logic f2_valid_q;
  word_t f2_pc_q;
  logic f2_slot_v_q [W];
  logic f2_pt_q [W];
  word_t f2_npc_q [W];
  ghr_t f2_ghr_q;
  ras_ptr_t f2_ras_ptr_q;
  word_t f2_ras_top_q;
  logic [31:0] id_q;

  always_ff @(posedge clk) begin
    if (rst) begin
      pc_q <= RESET_PC;
      f2_valid_q <= 1'b0;
    end else if (redirect) begin
      pc_q <= redirect_pc;
      f2_valid_q <= 1'b0;
    end else begin
      f2_valid_q <= f1_fire;
      if (f1_fire) begin
        pc_q <= next_pc;
        f2_pc_q <= pc_q;
        f2_slot_v_q <= slot_v;
        f2_pt_q <= slot_pt;
        f2_npc_q <= slot_npc;
        f2_ghr_q <= ghr;
        f2_ras_ptr_q <= ras_ptr;
        f2_ras_top_q <= ras_top;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (rst) id_q <= 32'd1;
    else if (!redirect && f2_valid_q) id_q <= id_q + (f2_slot_v_q[1] ? 32'd2 : 32'd1);
  end

  always_comb begin
    for (int s = 0; s < W; s++) begin
      push_valid[s] = f2_valid_q && f2_slot_v_q[s] && !redirect;
      push[s].pc = f2_pc_q + 32'(4 * s);
      push[s].inst = imem_rdata[s];
      push[s].pred_taken = f2_pt_q[s];
      push[s].pred_npc = f2_npc_q[s];
      push[s].ghr = f2_ghr_q;
      push[s].ras_ptr = f2_ras_ptr_q;
      push[s].ras_top = f2_ras_top_q;
      push[s].id = id_q + 32'(s);
    end
  end
endmodule
