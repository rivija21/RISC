// Pipelined SoC: pipe_core + split L1 I/D caches + arbiter + burst RAM + uncached MMIO.
// Default caches are 2-way, 32 sets, 4-word lines (1 KiB each). No I/D cache coherence
// is implemented, so self-modifying code is not supported.
module soc_pipe
  import rv_pkg::*;
#(
  parameter int RAM_BYTES   = 16384,
  parameter int MEM_LATENCY = 8,
  parameter     INIT_FILE   = "",
  parameter int TIMER_DIV   = 1,
  parameter int IC_WAYS = 2, IC_SETS = 32,
  parameter int DC_WAYS = 2, DC_SETS = 32,
  parameter int LINE_WORDS = 4
)(
  input  logic        clk,
  input  logic        rst,
  input  logic        meip,
  output logic [31:0] gpio_out,
  output logic        sim_putc,
  output logic [7:0]  sim_char,
  output logic        sim_exit,
  output logic [31:0] sim_exit_code,
  output logic        retire,
  output logic [31:0] ic_hit, ic_miss, dc_hit, dc_miss, dc_wb
);
  localparam int LW = LINE_WORDS * 32;

  logic [31:0] i_addr, i_rdata;
  logic        i_ready, i_count;
  logic        d_req, d_we, d_ready;
  logic [3:0]  d_be;
  logic [31:0] d_addr, d_wdata, d_rdata;
  logic [63:0] mtime;
  logic        mtip;
  logic [31:0] rpc_unused, rinstr_unused;

  pipe_core u_core (
    .clk, .rst,
    .i_addr, .i_rdata, .i_ready, .i_count,
    .d_req, .d_we, .d_be, .d_addr, .d_wdata, .d_rdata, .d_ready,
    .mtip, .meip, .mtime,
    .retire_o(retire), .retire_pc(rpc_unused), .retire_instr(rinstr_unused)
  );

  // Read-only L1 instruction cache
  logic          ic_m_req, ic_m_we, ic_m_done;
  logic [31:0]   ic_m_addr;
  logic [LW-1:0] ic_m_wline, m_rline;
  logic [31:0]   ic_wb_unused;

  cache #(.WAYS(IC_WAYS), .SETS(IC_SETS), .LINE_WORDS(LINE_WORDS), .WRITABLE(1'b0)) u_icache (
    .clk, .rst,
    .req(1'b1), .we(1'b0), .be(4'b0), .addr(i_addr), .wdata(32'b0),
    .rdata(i_rdata), .ready(i_ready), .count(i_count),
    .m_req(ic_m_req), .m_we(ic_m_we), .m_addr(ic_m_addr), .m_wline(ic_m_wline),
    .m_rline(m_rline), .m_done(ic_m_done),
    .stat_hit(ic_hit), .stat_miss(ic_miss), .stat_wb(ic_wb_unused)
  );

  // Data path: RAM addresses go through D-cache; MMIO bypasses cache and completes immediately.
  logic        sel_io;
  logic [31:0] dc_rdata, io_rdata;
  logic        dc_ready;
  logic          dc_m_req, dc_m_we, dc_m_done;
  logic [31:0]   dc_m_addr;
  logic [LW-1:0] dc_m_wline;

  assign sel_io = is_mmio(d_addr);

  cache #(.WAYS(DC_WAYS), .SETS(DC_SETS), .LINE_WORDS(LINE_WORDS), .WRITABLE(1'b1)) u_dcache (
    .clk, .rst,
    .req(d_req && !sel_io), .we(d_we), .be(d_be), .addr(d_addr), .wdata(d_wdata),
    .rdata(dc_rdata), .ready(dc_ready), .count(d_req && !sel_io && dc_ready),
    .m_req(dc_m_req), .m_we(dc_m_we), .m_addr(dc_m_addr), .m_wline(dc_m_wline),
    .m_rline(m_rline), .m_done(dc_m_done),
    .stat_hit(dc_hit), .stat_miss(dc_miss), .stat_wb(dc_wb)
  );

  mmio #(.TIMER_DIV(TIMER_DIV)) u_io (
    .clk, .rst,
    .we(d_req && d_we && sel_io), .addr(d_addr), .wdata(d_wdata), .rdata(io_rdata),
    .mtime, .mtip, .gpio_out,
    .sim_putc, .sim_char, .sim_exit, .sim_exit_code,
    .ic_hit, .ic_miss, .dc_hit, .dc_miss, .dc_wb
  );

  assign d_ready = sel_io ? 1'b1     : dc_ready;
  assign d_rdata = sel_io ? io_rdata : dc_rdata;

  // Arbiter + backing burst RAM shared by I-cache and D-cache
  logic          m_req, m_we, m_done;
  logic [31:0]   m_addr;
  logic [LW-1:0] m_wline;

  mem_arbiter #(.LINE_WORDS(LINE_WORDS)) u_arb (
    .clk, .rst,
    .i_req(ic_m_req), .i_we(ic_m_we), .i_addr(ic_m_addr), .i_wline(ic_m_wline), .i_done(ic_m_done),
    .d_req(dc_m_req), .d_we(dc_m_we), .d_addr(dc_m_addr), .d_wline(dc_m_wline), .d_done(dc_m_done),
    .m_req, .m_we, .m_addr, .m_wline, .m_done
  );

  mem_burst #(.RAM_BYTES(RAM_BYTES), .LINE_WORDS(LINE_WORDS), .LATENCY(MEM_LATENCY),
              .INIT_FILE(INIT_FILE)) u_mem (
    .clk, .rst,
    .req(m_req), .we(m_we), .addr(m_addr), .wline(m_wline), .rline(m_rline), .done(m_done)
  );

endmodule
