module fetch_buffer
  import ooo_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic flush,
  input logic push_valid [W],
  input fb_entry_t push [W],
  input logic [1:0] pop_n,
  output logic [$clog2(FB_N):0] count,
  output logic head_valid [W],
  output fb_entry_t head [W]
);
  localparam int IW = $clog2(FB_N);
  fb_entry_t mem [FB_N];
  logic [IW:0] rd_q, wr_q;

  assign count = wr_q - rd_q;

  always_comb begin
    for (int s = 0; s < W; s++) begin
      head_valid[s] = count > ($clog2(FB_N)+1)'(s);
      head[s] = mem[IW'(rd_q + (IW+1)'(s))];
    end
  end

  always_ff @(posedge clk) begin
    logic [IW:0] wp;
    if (rst || flush) begin
      rd_q <= '0; wr_q <= '0;
    end else begin
      wp = wr_q;
      for (int s = 0; s < W; s++)
        if (push_valid[s]) begin
          mem[IW'(wp)] <= push[s];
          wp = wp + 1'b1;
        end
      wr_q <= wp;
      rd_q <= rd_q + (IW+1)'(pop_n);
    end
  end
endmodule
