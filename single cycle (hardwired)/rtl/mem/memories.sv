// Main memory models for the three SoC variants (little-endian, 32-bit words).
// Each model loads INIT_FILE via $readmemh and also accepts +hex=<file> when
// compiled with +define+RV_SIM.


// Dual-port asynchronous-read RAM for the single-cycle core (port A: fetch, port B: data).
// Cyclone V M10K blocks only do synchronous reads, so we hint MLAB (LUT-RAM) here.
// Keep RAM_BYTES modest (e.g., 16 KiB) to avoid blowing up LUT usage.
module mem_dp_async #(
  parameter int RAM_BYTES = 16384,
  parameter     INIT_FILE = ""
)(
  input  logic        clk,
  // Instruction fetch port (read-only)
  input  logic [31:0] a_addr,
  output logic [31:0] a_rdata,
  // Data port (read/write with byte enables)
  input  logic [31:0] b_addr,
  input  logic        b_we,
  input  logic [3:0]  b_be,
  input  logic [31:0] b_wdata,
  output logic [31:0] b_rdata
);
  localparam int DEPTH = RAM_BYTES / 4;
  localparam int AW    = $clog2(DEPTH);

  (* ramstyle = "MLAB, no_rw_check" *) logic [3:0][7:0] ram [0:DEPTH-1];

  initial begin
    if (INIT_FILE != "") $readmemh(INIT_FILE, ram);
`ifdef RV_SIM
    begin
      string f;
      if ($value$plusargs("hex=%s", f)) $readmemh(f, ram);
    end
`endif
  end

  logic [AW-1:0] a_idx, b_idx;
  assign a_idx = a_addr[AW+1:2];      // drop byte offset [1:0]
  assign b_idx = b_addr[AW+1:2];

  assign a_rdata = ram[a_idx];
  assign b_rdata = ram[b_idx];

  always_ff @(posedge clk) begin
    if (b_we) begin
      for (int i = 0; i < 4; i++)
        if (b_be[i]) ram[b_idx][i] <= b_wdata[8*i +: 8];
    end
  end
endmodule


// Single-port word memory with fixed LATENCY cycles for the multi-cycle core.
// Latches the request on req=1 and holds done=1 + rdata once LATENCY cycles elapse.
// Synchronous read allows Quartus to infer M10K block RAM.
module mem_word #(
  parameter int RAM_BYTES = 16384,
  parameter int LATENCY   = 4,        // must be >= 1
  parameter     INIT_FILE = ""
)(
  input  logic        clk,
  input  logic        rst,
  input  logic        req,
  input  logic        we,
  input  logic [3:0]  be,
  input  logic [31:0] addr,
  input  logic [31:0] wdata,
  output logic [31:0] rdata,
  output logic        done
);
  localparam int DEPTH = RAM_BYTES / 4;
  localparam int AW    = $clog2(DEPTH);
  localparam int         LAT_I  = LATENCY - 1;
  localparam logic [7:0] LAT_M1 = LAT_I[7:0];

  logic [3:0][7:0] ram [0:DEPTH-1];

  initial begin
    if (INIT_FILE != "") $readmemh(INIT_FILE, ram);
`ifdef RV_SIM
    begin
      string f;
      if ($value$plusargs("hex=%s", f)) $readmemh(f, ram);
    end
`endif
  end

  // Latched request registers (MAR/MDR equivalent)
  logic [AW-1:0] a_q;
  logic          we_q;
  logic [3:0]    be_q;
  logic [31:0]   wd_q;
  logic [7:0]    cnt;
  logic          busy;

  always_ff @(posedge clk) begin
    if (rst) begin
      busy <= 1'b0;
      done <= 1'b0;
    end else if (req && !busy) begin
      a_q  <= addr[AW+1:2];
      we_q <= we;
      be_q <= be;
      wd_q <= wdata;
      cnt  <= LAT_M1;
      busy <= 1'b1;
      done <= 1'b0;
    end else if (busy) begin
      if (cnt == 8'd0) begin
        busy <= 1'b0;
        done <= 1'b1;
      end else begin
        cnt <= cnt - 8'd1;
      end
    end
  end

  // Perform the synchronous RAM read/write on the final wait cycle
  logic access;
  assign access = busy && (cnt == 8'd0);

  always_ff @(posedge clk) begin
    if (access) begin
      if (we_q) begin
        for (int i = 0; i < 4; i++)
          if (be_q[i]) ram[a_q][i] <= wd_q[8*i +: 8];
      end else begin
        rdata <= ram[a_q];
      end
    end
  end
endmodule


// Burst line-transfer memory backing the caches in the pipelined SoC.
// Requester holds req=1 (with line-aligned addr) until the 1-cycle done pulse.
// Transfer time: LATENCY wait cycles + LINE_WORDS burst beats + 2 cycles (flush/done).
module mem_burst #(
  parameter int RAM_BYTES  = 16384,
  parameter int LINE_WORDS = 4,
  parameter int LATENCY    = 8,       // must be >= 1
  parameter     INIT_FILE  = ""
)(
  input  logic                       clk,
  input  logic                       rst,
  input  logic                       req,
  input  logic                       we,
  input  logic [31:0]                addr,     // line-aligned byte address
  input  logic [LINE_WORDS*32-1:0]   wline,
  output logic [LINE_WORDS*32-1:0]   rline,
  output logic                       done
);
  localparam int DEPTH = RAM_BYTES / 4;
  localparam int AW    = $clog2(DEPTH);
  localparam int OW    = $clog2(LINE_WORDS);
  localparam int            LAT_I     = LATENCY - 1;
  localparam int            LAST_I    = LINE_WORDS - 1;
  localparam logic [7:0]    LAT_M1    = LAT_I[7:0];
  localparam logic [OW-1:0] LAST_BEAT = LAST_I[OW-1:0];

  logic [31:0] ram [0:DEPTH-1];

  initial begin
    if (INIT_FILE != "") $readmemh(INIT_FILE, ram);
`ifdef RV_SIM
    begin
      string f;
      if ($value$plusargs("hex=%s", f)) $readmemh(f, ram);
    end
`endif
  end

  typedef enum logic [2:0] {S_IDLE, S_WAIT, S_XFER, S_FLUSH, S_DONE} state_e;
  state_e state;

  logic [7:0]    cnt;
  logic [OW-1:0] beat;
  logic          we_q;
  logic [AW-1:0] base;

  // 1-cycle registered read pipeline: drive cur on cycle k, capture q into rline on k+1
  logic [31:0]   q;
  logic          rd_v;
  logic [OW-1:0] rd_beat;
  logic [AW-1:0] cur;
  assign cur = base + {{(AW-OW){1'b0}}, beat};

  always_ff @(posedge clk) begin
    if (rst) begin
      state <= S_IDLE;
      rd_v  <= 1'b0;
    end else begin
      rd_v <= 1'b0;
      case (state)
        S_IDLE: if (req) begin
          we_q  <= we;
          base  <= {addr[AW+1:OW+2], {OW{1'b0}}};
          cnt   <= LAT_M1;
          state <= S_WAIT;
        end
        S_WAIT: if (cnt == 8'd0) begin
          beat  <= '0;
          state <= S_XFER;
        end else cnt <= cnt - 8'd1;
        S_XFER: begin
          rd_v    <= !we_q;
          rd_beat <= beat;
          beat    <= beat + 1'b1;
          if (beat == LAST_BEAT) state <= S_FLUSH;
        end
        S_FLUSH: state <= S_DONE;     // allows the last read word (q) to latch into rline
        S_DONE:  state <= S_IDLE;
        default: state <= S_IDLE;
      endcase
    end
  end

  always_ff @(posedge clk) begin
    if (state == S_XFER && we_q) ram[cur] <= wline[32*beat +: 32];
    q <= ram[cur];
  end

  always_ff @(posedge clk)
    if (rd_v) rline[32*rd_beat +: 32] <= q;

  assign done = (state == S_DONE);

endmodule
