module issue_queue
  import ooo_pkg::*;
#(
  parameter int N = 16,
  parameter int PORTS = 2,
  parameter int KIND = 0
)(
  input logic clk,
  input logic rst,
  input logic enq [W],
  input uop_t enq_uop [W],
  input logic enq_rdy1 [W],
  input logic enq_rdy2 [W],
  input wake_t [NWAKE-1:0] wake,
  input br_res_t br_res,
  input logic flush,
  input logic port_ok [PORTS],
  output logic [4:0] free_count,
  output logic iss_valid [PORTS],
  output uop_t iss_uop [PORTS],
  output wake_t spec_wake [PORTS]
);
  localparam int IW = $clog2(N);

  logic [N-1:0] valid, rdy1, rdy2;
  uop_t ent [N];
  logic [N-1:0] older [N];

  logic [IW-1:0] slot [W];
  always_comb begin
    logic [N-1:0] fr;
    int k;
    fr = ~valid;
    k = 0;
    for (int s = 0; s < W; s++) slot[s] = '0;
    for (int i = 0; i < N; i++)
      if (fr[i] && k < W) begin
        slot[k] = IW'(i);
        k++;
      end
    free_count = '0;
    for (int i = 0; i < N; i++) free_count += {4'b0, fr[i]};
  end

  logic [IW-1:0] ws [W];
  assign ws[0] = slot[0];
  assign ws[1] = enq[0] ? slot[1] : slot[0];

  logic [N-1:0] req, req_alu, req1;
  logic [PORTS-1:0][N-1:0] grant;

  // oldest-first select via age matrix; port 0 takes branches+alu, port 1 alu only
  always_comb begin
    for (int i = 0; i < N; i++) begin
      req[i] = valid[i] && rdy1[i] && rdy2[i];
      req_alu[i] = req[i] && !ent[i].is_br;
    end
    grant = '0;
    for (int i = 0; i < N; i++)
      grant[0][i] = port_ok[0] && req[i] && ((req & older[i]) == '0);
    req1 = req_alu & ~grant[0];
    if (PORTS > 1)
      for (int i = 0; i < N; i++)
        grant[PORTS-1][i] = port_ok[PORTS-1] && req1[i] && ((req1 & older[i]) == '0);

    for (int p = 0; p < PORTS; p++) begin
      iss_valid[p] = grant[p] != '0;
      iss_uop[p] = '0;
      for (int i = 0; i < N; i++) if (grant[p][i]) iss_uop[p] = ent[i];
      spec_wake[p].valid = (KIND == 0) && iss_valid[p] && iss_uop[p].rd_en;
      spec_wake[p].tag = iss_uop[p].pdst;
    end
  end

  always_ff @(posedge clk) begin
    if (rst || flush) begin
      valid <= '0;
    end else begin
      for (int i = 0; i < N; i++) begin
        logic gone;
        gone = br_killed(ent[i].br_mask, br_res);
        for (int p = 0; p < PORTS; p++) gone |= grant[p][i];
        if (gone) valid[i] <= 1'b0;
        ent[i].br_mask <= br_clear(ent[i].br_mask, br_res);
        if (woken(ent[i].prs1, wake)) rdy1[i] <= 1'b1;
        if (woken(ent[i].prs2, wake)) rdy2[i] <= 1'b1;
      end
      for (int s = 0; s < W; s++)
        if (enq[s]) begin
          valid[ws[s]] <= 1'b1;
          ent[ws[s]] <= enq_uop[s];
          ent[ws[s]].br_mask <= br_clear(enq_uop[s].br_mask, br_res);
          rdy1[ws[s]] <= enq_rdy1[s];
          rdy2[ws[s]] <= enq_rdy2[s];
          older[ws[s]] <= valid | ((s == 1 && enq[0]) ? (N'(1) << ws[0]) : '0);
          for (int i = 0; i < N; i++) older[i][ws[s]] <= 1'b0;
        end
    end
  end
endmodule
