module muldiv
  import ooo_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic flush,
  input br_res_t br_res,
  input logic start,
  input uop_t u,
  input word_t a,
  input word_t b,
  output logic div_busy,
  output logic out_valid,
  output uop_t out_uop,
  output word_t out_data
);
  logic signed [32:0] ma, mb;
  logic signed [65:0] prod;
  always_comb begin
    ma = (u.funct3 == 3'd1 || u.funct3 == 3'd2) ? {a[31], a} : {1'b0, a};
    mb = (u.funct3 == 3'd1) ? {b[31], b} : {1'b0, b};
    prod = ma * mb;
  end

  logic busy_q, is_rem_q, neg_q_q, neg_r_q;
  logic [5:0] cnt_q;
  logic [31:0] rem_q, quo_q, dvs_q;
  uop_t du_q;

  logic is_div, sgn, special;
  word_t spec_res, abs_a, abs_b;
  assign is_div = u.funct3[2];
  assign sgn = !u.funct3[0];
  assign abs_a = (sgn && a[31]) ? -a : a;
  assign abs_b = (sgn && b[31]) ? -b : b;
  // x/0 and INT_MIN/-1 finish in one cycle
  always_comb begin
    special = 1'b1;
    spec_res = '0;
    if (b == '0) spec_res = u.funct3[1] ? a : 32'hFFFF_FFFF;
    else if (sgn && a == 32'h8000_0000 && b == '1) spec_res = u.funct3[1] ? 32'd0 : a;
    else special = 1'b0;
  end

  logic [32:0] trial;
  assign trial = {rem_q, quo_q[31]} - {1'b0, dvs_q};

  assign div_busy = busy_q;

  always_ff @(posedge clk) begin
    if (rst || flush) begin
      busy_q <= 1'b0; out_valid <= 1'b0;
    end else begin
      out_valid <= 1'b0;
      if (start && !br_killed(u.br_mask, br_res) && (!is_div || special)) begin
        out_valid <= 1'b1;
        out_uop <= u;
        out_uop.br_mask <= br_clear(u.br_mask, br_res);
        out_data <= is_div ? spec_res : (u.funct3 == 3'd0 ? prod[31:0] : prod[63:32]);
      end
      if (start && !br_killed(u.br_mask, br_res) && is_div && !special) begin
        busy_q <= 1'b1;
        cnt_q <= 6'd32;
        rem_q <= '0;
        quo_q <= abs_a;
        dvs_q <= abs_b;
        is_rem_q <= u.funct3[1];
        neg_q_q <= sgn && (a[31] ^ b[31]);
        neg_r_q <= sgn && a[31];
        du_q <= u;
        du_q.br_mask <= br_clear(u.br_mask, br_res);
      end else if (busy_q) begin
        du_q.br_mask <= br_clear(du_q.br_mask, br_res);
        if (br_killed(du_q.br_mask, br_res)) busy_q <= 1'b0;
        else if (cnt_q != 0) begin
          if (!trial[32]) begin rem_q <= trial[31:0]; quo_q <= {quo_q[30:0], 1'b1}; end
          else begin rem_q <= {rem_q[30:0], quo_q[31]}; quo_q <= {quo_q[30:0], 1'b0}; end
          cnt_q <= cnt_q - 1'b1;
        end else begin
          busy_q <= 1'b0;
          out_valid <= 1'b1;
          out_uop <= du_q;
          out_uop.br_mask <= br_clear(du_q.br_mask, br_res);
          out_data <= is_rem_q ? (neg_r_q ? -rem_q : rem_q) : (neg_q_q ? -quo_q : quo_q);
        end
      end
    end
  end
endmodule
