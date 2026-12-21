// Shared memory-mapped peripherals: CLINT-style 64-bit timer, 32-bit GPIO,
// read-only cache perf counters, and sim-only console/exit ports.
// Reads are combinational so soc_sc can use them in a single cycle; writes commit on posedge clk.
module mmio
  import rv_pkg::*;
#(
  parameter int TIMER_DIV = 1           // clock cycles per mtime tick
)(
  input  logic        clk,
  input  logic        rst,
  // MMIO bus (caller has already decoded is_mmio(addr))
  input  logic        we,
  input  logic [31:0] addr,
  input  logic [31:0] wdata,
  output logic [31:0] rdata,
  // Machine timer
  output logic [63:0] mtime,
  output logic        mtip,
  // Peripheral and simulation outputs
  output logic [31:0] gpio_out,
  output logic        sim_putc,         // 1-cycle pulse when a char is written to CONSOLE
  output logic [7:0]  sim_char,
  output logic        sim_exit,         // 1-cycle pulse when software writes EXIT
  output logic [31:0] sim_exit_code,
  // Cache performance counters (tied to 0 in uncached SoCs)
  input  logic [31:0] ic_hit, ic_miss, dc_hit, dc_miss, dc_wb
);
  logic [63:0] mtimecmp;
  logic [31:0] div_cnt;

  always_comb begin
    case (addr)
      MMIO_MTIMECMP:        rdata = mtimecmp[31:0];
      MMIO_MTIMECMP + 32'd4: rdata = mtimecmp[63:32];
      MMIO_MTIME:           rdata = mtime[31:0];
      MMIO_MTIME + 32'd4:   rdata = mtime[63:32];
      MMIO_GPIO:            rdata = gpio_out;
      MMIO_IC_HIT:          rdata = ic_hit;
      MMIO_IC_MISS:         rdata = ic_miss;
      MMIO_DC_HIT:          rdata = dc_hit;
      MMIO_DC_MISS:         rdata = dc_miss;
      MMIO_DC_WB:           rdata = dc_wb;
      default:              rdata = 32'b0;
    endcase
  end

  always_ff @(posedge clk) begin
    sim_putc <= 1'b0;
    sim_exit <= 1'b0;
    if (rst) begin
      mtime    <= 64'b0;
      mtimecmp <= 64'hFFFF_FFFF_FFFF_FFFF;   // keep timer IRQ silent until configured
      div_cnt  <= 32'b0;
      gpio_out <= 32'b0;
    end else begin
      if (div_cnt == TIMER_DIV - 1) begin
        div_cnt <= 32'b0;
        mtime   <= mtime + 64'd1;
      end else begin
        div_cnt <= div_cnt + 32'd1;
      end

      if (we) begin
        case (addr)
          MMIO_MTIMECMP:         mtimecmp[31:0]  <= wdata;
          MMIO_MTIMECMP + 32'd4: mtimecmp[63:32] <= wdata;
          MMIO_MTIME:            mtime[31:0]     <= wdata;
          MMIO_MTIME + 32'd4:    mtime[63:32]    <= wdata;
          MMIO_GPIO:             gpio_out        <= wdata;
          MMIO_CONSOLE: begin sim_putc <= 1'b1; sim_char <= wdata[7:0]; end
          MMIO_EXIT:    begin sim_exit <= 1'b1; sim_exit_code <= wdata;  end
          default: ;
        endcase
      end
    end
  end

  assign mtip = (mtime >= mtimecmp);

endmodule
