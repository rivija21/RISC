module decode
  import ooo_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic flush,
  input logic fb_valid [W],
  input fb_entry_t fb_head [W],
  output logic [1:0] pop_n,
  input logic accept,
  output dec_uop_t group [W]
);
  dec_uop_t dec [W];
  dec_uop_t q [W];
  logic can_load;

  for (genvar s = 0; s < W; s++) begin : g_dec
    decoder u_dec (.fe(fb_head[s]), .fe_valid(fb_valid[s]), .u(dec[s]));
  end

  assign can_load = !q[0].valid || accept;

  // max one branch per group so rename only needs one checkpoint a cycle
  always_comb begin
    pop_n = 2'd0;
    if (can_load && !flush && fb_valid[0]) begin
      pop_n = 2'd1;
      if (fb_valid[1] && !(dec[0].is_br && dec[1].is_br)) pop_n = 2'd2;
    end
  end

  always_ff @(posedge clk) begin
    if (rst || flush) begin
      for (int s = 0; s < W; s++) q[s].valid <= 1'b0;
    end else if (can_load) begin
      for (int s = 0; s < W; s++) begin
        q[s] <= dec[s];
        q[s].valid <= pop_n > 2'(s);
      end
    end
  end

  assign group = q;
endmodule
