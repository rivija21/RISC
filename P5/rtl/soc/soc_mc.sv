// Multi-cycle SoC: wires mc_core to single-port mem_word RAM and MMIO peripherals.
// Tracks which slave was targeted on the request cycle so done/rdata mux back properly.
module soc_mc
  import rv_pkg::*;
#(
  parameter int RAM_BYTES   = 16384,
  parameter int MEM_LATENCY = 4,
  parameter     INIT_FILE   = "",
  parameter int TIMER_DIV   = 1
)(
  input  logic        clk,
  input  logic        rst,
  input  logic        meip,
  output logic [31:0] gpio_out,
  output logic        sim_putc,
  output logic [7:0]  sim_char,
  output logic        sim_exit,
  output logic [31:0] sim_exit_code,
  output logic        retire
);
  logic        req, we, done;
  logic [3:0]  be;
  logic [31:0] addr, wdata, rdata;
  logic [63:0] mtime;
  logic        mtip;
  logic [31:0] pc_unused;
  logic [6:0]  mpc_unused;

  mc_core u_core (
    .clk, .rst,
    .mem_req(req), .mem_we(we), .mem_be(be), .mem_addr(addr), .mem_wdata(wdata),
    .mem_rdata(rdata), .mem_done(done),
    .mtip, .meip, .mtime,
    .retire_o(retire), .pc_o(pc_unused), .mpc_o(mpc_unused)
  );

  logic sel_io, sel_io_q;
  assign sel_io = is_mmio(addr);

  logic [31:0] ram_rdata;
  logic        ram_done;
  mem_word #(.RAM_BYTES(RAM_BYTES), .LATENCY(MEM_LATENCY), .INIT_FILE(INIT_FILE)) u_ram (
    .clk, .rst,
    .req(req && !sel_io), .we, .be, .addr, .wdata,
    .rdata(ram_rdata), .done(ram_done)
  );

  // MMIO responds in 1 cycle: register io_rdata and io_done to match mc_core's req/done handshake.
  logic [31:0] io_rdata, io_rdata_q;
  logic        io_done;
  mmio #(.TIMER_DIV(TIMER_DIV)) u_io (
    .clk, .rst,
    .we(req && we && sel_io), .addr, .wdata, .rdata(io_rdata),
    .mtime, .mtip, .gpio_out,
    .sim_putc, .sim_char, .sim_exit, .sim_exit_code,
    .ic_hit(32'b0), .ic_miss(32'b0), .dc_hit(32'b0), .dc_miss(32'b0), .dc_wb(32'b0)
  );

  always_ff @(posedge clk) begin
    if (rst) begin
      io_done  <= 1'b0;
      sel_io_q <= 1'b0;
    end else if (req) begin
      sel_io_q   <= sel_io;
      io_done    <= sel_io;
      io_rdata_q <= io_rdata;
    end
  end

  assign done  = sel_io_q ? io_done    : ram_done;
  assign rdata = sel_io_q ? io_rdata_q : ram_rdata;

endmodule
