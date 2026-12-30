module bpu
  import ooo_pkg::*;
(
  input logic clk,
  input logic rst,
  input word_t pc,
  output logic hit [W],
  output btb_type_e btype [W],
  output word_t target [W],
  output logic ctr_taken [W],
  output ghr_t ghr,
  output ras_ptr_t ras_ptr,
  output word_t ras_top,
  input logic spec_valid,
  input logic spec_shift,
  input logic spec_taken,
  input logic spec_push,
  input word_t spec_push_addr,
  input logic spec_pop,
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
  localparam int BTB_IW = $clog2(BTB_N);
  localparam int TAG_W = 30 - BTB_IW;
  localparam int PHT_N = 1 << GHR_W;

  logic [BTB_N-1:0] btb_v;
  logic [TAG_W-1:0] btb_tag [BTB_N];
  logic [29:0] btb_tgt [BTB_N];
  btb_type_e btb_typ [BTB_N];
  logic [1:0] pht [PHT_N];
  word_t ras [RAS_N];
  ghr_t ghr_q, ghr_ret_q;
  ras_ptr_t ras_ptr_q;

  assign ghr = ghr_q;
  assign ras_ptr = ras_ptr_q;
  assign ras_top = ras[ras_ptr_q];

  // combinational lookup for both fetch slots
  always_comb begin
    word_t spc;
    logic [BTB_IW-1:0] bi;
    logic [GHR_W-1:0] pi;
    for (int s = 0; s < W; s++) begin
      spc = pc + 32'(4 * s);
      bi = spc[BTB_IW+1:2];
      pi = spc[GHR_W+1:2] ^ ghr_q;
      hit[s] = btb_v[bi] && btb_tag[bi] == spc[31:BTB_IW+2];
      btype[s] = btb_typ[bi];
      target[s] = (btb_typ[bi] == BT_RET) ? ras[ras_ptr_q] : {btb_tgt[bi], 2'b00};
      ctr_taken[s] = pht[pi][1];
    end
  end

  ghr_t ghr_ret_next;
  always_comb begin
    ghr_ret_next = ghr_ret_q;
    if (upd_valid && upd_cond) ghr_ret_next = {ghr_ret_q[GHR_W-2:0], upd_taken};
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      ghr_q <= '0; ghr_ret_q <= '0;
    end else begin
      ghr_ret_q <= ghr_ret_next;
      if (flush) ghr_q <= ghr_ret_next;
      else if (rec_valid) ghr_q <= rec_shift ? {rec_ghr[GHR_W-2:0], rec_taken} : rec_ghr;
      else if (spec_valid && spec_shift) ghr_q <= {ghr_q[GHR_W-2:0], spec_taken};
    end
  end

  // restore RAS snapshot on mispredict and re-apply that branch's push/pop
  always_ff @(posedge clk) begin
    if (rst) begin
      ras_ptr_q <= '0;
      for (int i = 0; i < RAS_N; i++) ras[i] <= RESET_PC;
    end else if (flush) begin
      ;
    end else if (rec_valid) begin
      ras[rec_ras_ptr] <= rec_ras_top;
      if (rec_push) begin
        ras[rec_ras_ptr + 1'b1] <= rec_push_addr;
        ras_ptr_q <= rec_ras_ptr + 1'b1;
      end else if (rec_pop) ras_ptr_q <= rec_ras_ptr - 1'b1;
      else ras_ptr_q <= rec_ras_ptr;
    end else if (spec_valid) begin
      if (spec_push) begin
        ras[ras_ptr_q + 1'b1] <= spec_push_addr;
        ras_ptr_q <= ras_ptr_q + 1'b1;
      end else if (spec_pop) ras_ptr_q <= ras_ptr_q - 1'b1;
    end
  end

  // train BTB and PHT only at commit so wrong path never pollutes them
  wire [BTB_IW-1:0] ubi = upd_pc[BTB_IW+1:2];
  wire [GHR_W-1:0] upi = upd_pc[GHR_W+1:2] ^ upd_ghr;

  always_ff @(posedge clk) begin
    if (rst) begin
      btb_v <= '0;
    end else if (upd_valid) begin
      if (upd_taken) begin
        btb_v[ubi] <= 1'b1;
        btb_tag[ubi] <= upd_pc[31:BTB_IW+2];
        btb_tgt[ubi] <= upd_target[31:2];
        btb_typ[ubi] <= upd_type;
      end
      if (upd_cond) begin
        if (upd_taken && pht[upi] != 2'b11) pht[upi] <= pht[upi] + 2'b01;
        if (!upd_taken && pht[upi] != 2'b00) pht[upi] <= pht[upi] - 2'b01;
      end
    end
  end
  initial for (int i = 0; i < PHT_N; i++) pht[i] = 2'b01;
endmodule
