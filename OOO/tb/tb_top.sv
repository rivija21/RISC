module tb_top
  import ooo_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic irq_mtip,
  output logic [W-1:0] tr_valid,
  output logic [W-1:0][31:0] tr_pc,
  output logic [W-1:0][31:0] tr_inst,
  output logic [W-1:0] tr_rd_en,
  output logic [W-1:0][4:0] tr_rd,
  output logic [W-1:0][31:0] tr_wdata,
  output logic [W-1:0] tr_st,
  output logic [W-1:0][31:0] tr_st_addr,
  output logic [W-1:0][31:0] tr_st_data,
  output logic [W-1:0][3:0] tr_st_strb,
  output logic [W-1:0][31:0] tr_id,
  output logic tr_trap,
  output logic tr_irq,
  output logic [31:0] tr_cause,
  output logic [31:0] tr_epc,
  output logic [31:0] tr_tval,
  output logic [NHPM+1:0][63:0] perf
);
  import "DPI-C" function int unsigned dpi_mem_read(input int unsigned addr);
  import "DPI-C" function void dpi_mem_write(input int unsigned addr, input int unsigned data, input int unsigned strb);

  logic imem_req, dmem_rd_req, dmem_wr_req;
  word_t imem_addr, dmem_rd_addr, dmem_rd_data, dmem_wr_addr, dmem_wr_data;
  word_t imem_rdata [W];
  logic [3:0] dmem_wr_strb;

  logic c_tr_valid [W], c_tr_rd_en [W], c_tr_st [W];
  word_t c_tr_pc [W], c_tr_inst [W], c_tr_wdata [W], c_tr_st_addr [W], c_tr_st_data [W];
  logic [4:0] c_tr_rd [W];
  logic [3:0] c_tr_st_strb [W];
  logic [31:0] c_tr_id [W];
  logic [63:0] c_perf [NHPM + 2];

  core_top u_core (
    .clk, .rst, .imem_req, .imem_addr, .imem_rdata,
    .dmem_rd_req, .dmem_rd_addr, .dmem_rd_data, .dmem_wr_req, .dmem_wr_addr, .dmem_wr_data, .dmem_wr_strb,
    .irq_mtip,
    .tr_valid(c_tr_valid), .tr_pc(c_tr_pc), .tr_inst(c_tr_inst), .tr_rd_en(c_tr_rd_en), .tr_rd(c_tr_rd),
    .tr_wdata(c_tr_wdata), .tr_st(c_tr_st), .tr_st_addr(c_tr_st_addr), .tr_st_data(c_tr_st_data),
    .tr_st_strb(c_tr_st_strb), .tr_id(c_tr_id), .tr_trap, .tr_irq, .tr_cause, .tr_epc, .tr_tval, .perf(c_perf)
  );

  always_comb begin
    for (int s = 0; s < W; s++) begin
      tr_valid[s] = c_tr_valid[s]; tr_pc[s] = c_tr_pc[s]; tr_inst[s] = c_tr_inst[s];
      tr_rd_en[s] = c_tr_rd_en[s]; tr_rd[s] = c_tr_rd[s]; tr_wdata[s] = c_tr_wdata[s];
      tr_st[s] = c_tr_st[s]; tr_st_addr[s] = c_tr_st_addr[s]; tr_st_data[s] = c_tr_st_data[s];
      tr_st_strb[s] = c_tr_st_strb[s]; tr_id[s] = c_tr_id[s];
    end
    for (int i = 0; i < NHPM + 2; i++) perf[i] = c_perf[i];
  end

  // sync memory: reads see pre-write state on the same clock edge
  always_ff @(posedge clk) begin
    if (imem_req) begin
      imem_rdata[0] <= dpi_mem_read(imem_addr);
      imem_rdata[1] <= dpi_mem_read(imem_addr + 32'd4);
    end
    if (dmem_rd_req) dmem_rd_data <= dpi_mem_read(dmem_rd_addr);
    if (dmem_wr_req && !rst) dpi_mem_write(dmem_wr_addr, dmem_wr_data, {28'b0, dmem_wr_strb});
  end
endmodule
