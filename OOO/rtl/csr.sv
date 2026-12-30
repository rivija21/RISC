module csr
  import ooo_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic op_valid,
  input logic [11:0] addr,
  input logic [2:0] f3,
  input word_t src,
  input logic src_field_nz,
  output word_t rdata,
  output logic illegal,
  input logic trap_valid,
  input word_t trap_cause,
  input word_t trap_epc,
  input word_t trap_tval,
  input logic mret,
  output word_t mtvec,
  output word_t mepc,
  input logic irq_mtip,
  output logic irq_pending,
  input logic [1:0] retire_n,
  input logic [1:0] hpm_inc [NHPM],
  output logic [63:0] perf [NHPM + 2]
);
  logic mie_b, mpie_b;
  logic [31:0] mie_q, mtvec_q, mscratch_q, mepc_q, mcause_q, mtval_q;
  logic [63:0] mcycle_q, minstret_q;
  logic [63:0] hpm_q [NHPM];

  assign mtvec = mtvec_q;
  assign mepc = mepc_q;
  assign irq_pending = mie_b && mie_q[7] && irq_mtip;
  assign perf[0] = mcycle_q;
  assign perf[1] = minstret_q;
  for (genvar i = 0; i < NHPM; i++) begin : g_perf
    assign perf[2+i] = hpm_q[i];
  end

  logic writes, known;
  assign writes = (f3[1:0] == 2'b01) || src_field_nz;

  always_comb begin
    known = 1'b1;
    rdata = '0;
    case (addr)
      12'h300: rdata = {19'b0, 2'b11, 3'b0, mpie_b, 3'b0, mie_b, 3'b0};
      12'h301: rdata = 32'h4000_1100;
      12'h304: rdata = mie_q;
      12'h305: rdata = mtvec_q;
      12'h340: rdata = mscratch_q;
      12'h341: rdata = mepc_q;
      12'h342: rdata = mcause_q;
      12'h343: rdata = mtval_q;
      12'h344: rdata = {24'b0, irq_mtip, 7'b0};
      12'h320, 12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hF15: rdata = '0;
      12'hB00, 12'hC00: rdata = mcycle_q[31:0];
      12'hB80, 12'hC80: rdata = mcycle_q[63:32];
      12'hB02, 12'hC02: rdata = minstret_q[31:0];
      12'hB82, 12'hC82: rdata = minstret_q[63:32];
      default: begin
        if ((addr >= 12'hB03 && addr <= 12'hB0A) || (addr >= 12'hC03 && addr <= 12'hC0A))
          rdata = hpm_q[3'(addr[3:0] - 4'd3)][31:0];
        else if ((addr >= 12'hB83 && addr <= 12'hB8A) || (addr >= 12'hC83 && addr <= 12'hC8A))
          rdata = hpm_q[3'(addr[3:0] - 4'd3)][63:32];
        else if (addr >= 12'h323 && addr <= 12'h32A)
          rdata = '0;
        else known = 1'b0;
      end
    endcase
    illegal = !known || (writes && addr[11:10] == 2'b11);
  end

  word_t wval;
  always_comb begin
    case (f3[1:0])
      2'b01: wval = src;
      2'b10: wval = rdata | src;
      default: wval = rdata & ~src;
    endcase
  end

  logic do_wr;
  assign do_wr = op_valid && !illegal && writes;

  always_ff @(posedge clk) begin
    if (rst) begin
      mie_b <= 0; mpie_b <= 0;
      mie_q <= '0; mtvec_q <= '0; mscratch_q <= '0; mepc_q <= '0; mcause_q <= '0; mtval_q <= '0;
      mcycle_q <= '0; minstret_q <= '0;
      for (int i = 0; i < NHPM; i++) hpm_q[i] <= '0;
    end else begin
      mcycle_q <= mcycle_q + 64'd1;
      minstret_q <= minstret_q + 64'(retire_n);
      for (int i = 0; i < NHPM; i++) hpm_q[i] <= hpm_q[i] + 64'(hpm_inc[i]);

      if (do_wr) case (addr)
        12'h300: begin mie_b <= wval[3]; mpie_b <= wval[7]; end
        12'h304: mie_q <= wval & 32'h888;
        12'h305: mtvec_q <= {wval[31:2], 2'b00};
        12'h340: mscratch_q <= wval;
        12'h341: mepc_q <= {wval[31:2], 2'b00};
        12'h342: mcause_q <= wval;
        12'h343: mtval_q <= wval;
        12'hB00: mcycle_q[31:0] <= wval;
        12'hB80: mcycle_q[63:32] <= wval;
        12'hB02: minstret_q[31:0] <= wval;
        12'hB82: minstret_q[63:32] <= wval;
        default: ;
      endcase

      if (trap_valid) begin
        mepc_q <= trap_epc;
        mcause_q <= trap_cause;
        mtval_q <= trap_tval;
        mpie_b <= mie_b;
        mie_b <= 1'b0;
      end else if (mret) begin
        mie_b <= mpie_b;
        mpie_b <= 1'b1;
      end
    end
  end
endmodule
