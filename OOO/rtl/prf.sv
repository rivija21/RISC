module prf
  import ooo_pkg::*;
#(
  parameter int NR = 8,
  parameter int NW = 5
)(
  input logic clk,
  input preg_t raddr [NR],
  output word_t rdata [NR],
  input prf_wr_t wr [NW]
);
  word_t regs [PRF_N];

  // same-cycle write-through bypass, p0 always reads zero
  always_comb begin
    for (int r = 0; r < NR; r++) begin
      rdata[r] = regs[raddr[r]];
      for (int w = 0; w < NW; w++)
        if (wr[w].valid && wr[w].tag == raddr[r]) rdata[r] = wr[w].data;
      if (raddr[r] == '0) rdata[r] = '0;
    end
  end

  always_ff @(posedge clk) begin
    for (int w = 0; w < NW; w++)
      if (wr[w].valid && wr[w].tag != '0) regs[wr[w].tag] <= wr[w].data;
  end

  initial for (int i = 0; i < PRF_N; i++) regs[i] = '0;
endmodule
