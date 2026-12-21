// 32-bit two-level Carry Look-Ahead adder (eight 4-bit groups).
// Note: on Cyclone V, Quartus maps plain "+" onto dedicated carry chains which
// usually beat LUT-based CLA in Fmax; ALU.USE_CLA lets us toggle between the two.
module cla_adder (
  input  logic [31:0] a,
  input  logic [31:0] b,
  input  logic        cin,     // 1 when doing subtraction (a + ~b + 1)
  output logic [31:0] sum,
  output logic        cout
);

  logic [31:0] g, p;           // per-bit generate and propagate
  logic [7:0]  gg, gp;         // 4-bit group generate and propagate
  logic [8:0]  gc;             // carry-in to each 4-bit group (gc[8] is cout)
  logic [31:0] c;              // carry-in to each bit

  assign g = a & b;
  assign p = a ^ b;

  // Level 1: compute group generate (gg) and group propagate (gp) for each 4-bit nibble.
  always_comb begin
    for (int k = 0; k < 8; k++) begin
      gg[k] = g[4*k+3]
            | (p[4*k+3] & g[4*k+2])
            | (p[4*k+3] & p[4*k+2] & g[4*k+1])
            | (p[4*k+3] & p[4*k+2] & p[4*k+1] & g[4*k]);
      gp[k] = p[4*k+3] & p[4*k+2] & p[4*k+1] & p[4*k];
    end
  end

  // Level 2: look-ahead across all 8 groups to get each group's carry-in (gc).
  // Written with loops so it stays readable, but elaborates to flat sum-of-products.
  logic term, acc;
  always_comb begin
    gc[0] = cin;
    for (int j = 1; j <= 8; j++) begin
      acc = 1'b0;
      // Terms generated inside group k and propagated through groups k+1 .. j-1
      for (int k = 0; k < 8; k++) begin
        if (k < j) begin
          term = gg[k];
          for (int m = 0; m < 8; m++)
            if (m > k && m < j) term = term & gp[m];
          acc = acc | term;
        end
      end
      // Term propagated all the way from cin through groups 0 .. j-1
      term = cin;
      for (int m = 0; m < 8; m++)
        if (m < j) term = term & gp[m];
      gc[j] = acc | term;
    end
  end

  // Intra-group carries: 4-bit look-ahead fed by each group's carry-in gc[k].
  always_comb begin
    for (int k = 0; k < 8; k++) begin
      c[4*k]   = gc[k];
      c[4*k+1] = g[4*k]   | (p[4*k] & gc[k]);
      c[4*k+2] = g[4*k+1] | (p[4*k+1] & g[4*k])
                          | (p[4*k+1] & p[4*k] & gc[k]);
      c[4*k+3] = g[4*k+2] | (p[4*k+2] & g[4*k+1])
                          | (p[4*k+2] & p[4*k+1] & g[4*k])
                          | (p[4*k+2] & p[4*k+1] & p[4*k] & gc[k]);
    end
  end

  assign sum  = p ^ c;
  assign cout = gc[8];

endmodule
