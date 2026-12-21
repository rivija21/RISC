// N-way set-associative write-back cache with true LRU replacement.
// Hits complete combinationally (ready=1 in the same cycle). On a miss, the CPU
// holds its request while the FSM runs [WRITEBACK if dirty] -> REFILL -> IDLE.
// Requires SETS >= 2 and both SETS and LINE_WORDS to be powers of two.
module cache #(
  parameter int  WAYS       = 2,
  parameter int  SETS       = 32,
  parameter int  LINE_WORDS = 4,
  parameter bit  WRITABLE   = 1'b1    // tie 0 for read-only I-cache
)(
  input  logic                      clk,
  input  logic                      rst,
  // CPU-side interface
  input  logic                      req,
  input  logic                      we,
  input  logic [3:0]                be,
  input  logic [31:0]               addr,
  input  logic [31:0]               wdata,
  output logic [31:0]               rdata,
  output logic                      ready,
  input  logic                      count,  // gate stat_hit so stalled retries aren't double-counted
  // Memory-side burst line interface
  output logic                      m_req,
  output logic                      m_we,
  output logic [31:0]               m_addr,
  output logic [LINE_WORDS*32-1:0]  m_wline,
  input  logic [LINE_WORDS*32-1:0]  m_rline,
  input  logic                      m_done,
  // Performance counters
  output logic [31:0]               stat_hit,
  output logic [31:0]               stat_miss,
  output logic [31:0]               stat_wb
);
  // Address breakdown: [tag | set index | word offset | 2-bit byte offset]
  localparam int OFF_W = $clog2(LINE_WORDS);
  localparam int IDX_W = $clog2(SETS);
  localparam int TAG_W = 30 - OFF_W - IDX_W;
  localparam int WAY_W = (WAYS > 1) ? $clog2(WAYS) : 1;
  localparam int LN_W  = WAY_W + IDX_W;               // flat line index = {way, set}
  localparam int NLINE = 1 << LN_W;
  localparam int               OLDEST_I = WAYS - 1;
  localparam logic [WAY_W-1:0] OLDEST   = OLDEST_I[WAY_W-1:0];

  // Tag, LRU age (0 = MRU, WAYS-1 = LRU), data, and status bit arrays
  logic [TAG_W-1:0] tag_mem  [0:NLINE-1];
  logic [WAY_W-1:0] age_mem  [0:NLINE-1];
  logic [31:0]      data_mem [0:NLINE*LINE_WORDS-1];
  logic [NLINE-1:0] valid_bits;
  logic [NLINE-1:0] dirty_bits;

  logic [TAG_W-1:0] tag;
  logic [IDX_W-1:0] idx;
  logic [OFF_W-1:0] off;
  assign tag = addr[31 -: TAG_W];
  assign idx = addr[2+OFF_W +: IDX_W];
  assign off = addr[2 +: OFF_W];

  // Parallel tag compare across all ways in the indexed set
  logic             hit;
  logic [WAY_W-1:0] hit_way;
  always_comb begin
    hit     = 1'b0;
    hit_way = '0;
    for (int w = 0; w < WAYS; w++) begin
      if (valid_bits[{w[WAY_W-1:0], idx}] && tag_mem[{w[WAY_W-1:0], idx}] == tag) begin
        hit     = 1'b1;
        hit_way = w[WAY_W-1:0];
      end
    end
  end

  // Miss-handling FSM
  typedef enum logic [1:0] {S_IDLE, S_WRITEBACK, S_REFILL} state_e;
  state_e state;

  logic [IDX_W-1:0] miss_idx;
  logic [TAG_W-1:0] miss_tag;
  logic [WAY_W-1:0] victim;

  assign ready = (state == S_IDLE) && req && hit;
  assign rdata = data_mem[{hit_way, idx, off}];

  // Pick an invalid way first if one is free; otherwise evict the LRU way.
  logic [WAY_W-1:0] victim_c;
  logic             found;
  always_comb begin
    found    = 1'b0;
    victim_c = '0;
    for (int w = 0; w < WAYS; w++)
      if (!found && !valid_bits[{w[WAY_W-1:0], idx}]) begin
        victim_c = w[WAY_W-1:0];
        found    = 1'b1;
      end
    for (int w = 0; w < WAYS; w++)
      if (!found && age_mem[{w[WAY_W-1:0], idx}] == OLDEST) begin
        victim_c = w[WAY_W-1:0];
        found    = 1'b1;
      end
  end

  // Memory-side signals: line-aligned address and packed writeback line
  logic [LN_W-1:0] vline;
  assign vline  = {victim, miss_idx};
  assign m_req  = (state != S_IDLE);
  assign m_we   = (state == S_WRITEBACK);
  assign m_addr = (state == S_WRITEBACK)
                ? {tag_mem[vline], miss_idx, {(OFF_W+2){1'b0}}}   // evicted dirty line
                : {miss_tag,       miss_idx, {(OFF_W+2){1'b0}}};  // requested line
  always_comb
    for (int k = 0; k < LINE_WORDS; k++)
      m_wline[32*k +: 32] = data_mem[{vline, k[OFF_W-1:0]}];

  logic [LN_W-1:0]  hline;
  logic [WAY_W-1:0] hage;
  assign hline = {hit_way, idx};
  assign hage  = age_mem[hline];

  always_ff @(posedge clk) begin
    if (rst) begin
      state      <= S_IDLE;
      valid_bits <= '0;
      dirty_bits <= '0;
      stat_hit   <= '0;
      stat_miss  <= '0;
      stat_wb    <= '0;
      // Initialize LRU ages to a distinct 0..WAYS-1 permutation per set
      for (int w = 0; w < (1 << WAY_W); w++)
        for (int s = 0; s < SETS; s++)
          age_mem[{w[WAY_W-1:0], s[IDX_W-1:0]}] <= w[WAY_W-1:0];
    end else begin
      case (state)
        S_IDLE: if (req) begin
          if (hit) begin
            // Update true LRU: age every way younger than the hit way, reset hit way to 0
            for (int w = 0; w < WAYS; w++)
              if (age_mem[{w[WAY_W-1:0], idx}] < hage)
                age_mem[{w[WAY_W-1:0], idx}] <= age_mem[{w[WAY_W-1:0], idx}] + 1'b1;
            age_mem[hline] <= '0;
            if (count) stat_hit <= stat_hit + 1;

            if (we && WRITABLE) begin
              for (int i = 0; i < 4; i++)
                if (be[i]) data_mem[{hline, off}][8*i +: 8] <= wdata[8*i +: 8];
              dirty_bits[hline] <= 1'b1;
            end
          end else begin
            // Miss: latch miss metadata and start writeback (if dirty) or refill
            stat_miss <= stat_miss + 1;
            miss_idx  <= idx;
            miss_tag  <= tag;
            victim    <= victim_c;
            if (WRITABLE && valid_bits[{victim_c, idx}] && dirty_bits[{victim_c, idx}])
              state <= S_WRITEBACK;
            else
              state <= S_REFILL;
          end
        end

        S_WRITEBACK: if (m_done) begin
          stat_wb           <= stat_wb + 1;
          dirty_bits[vline] <= 1'b0;
          state             <= S_REFILL;
        end

        S_REFILL: if (m_done) begin
          for (int k = 0; k < LINE_WORDS; k++)
            data_mem[{vline, k[OFF_W-1:0]}] <= m_rline[32*k +: 32];
          tag_mem[vline]    <= miss_tag;
          valid_bits[vline] <= 1'b1;
          dirty_bits[vline] <= 1'b0;
          state             <= S_IDLE;   // returning to IDLE lets the stalled CPU request hit
        end
        default: state <= S_IDLE;
      endcase
    end
  end

endmodule


// Simple fixed-priority arbiter letting I-cache and D-cache share one main memory port.
// D-cache gets priority when both miss together; once granted, ownership holds until m_done.
module mem_arbiter #(
  parameter int LINE_WORDS = 4
)(
  input  logic                      clk,
  input  logic                      rst,
  // Master 0: I-cache
  input  logic                      i_req, i_we,
  input  logic [31:0]               i_addr,
  input  logic [LINE_WORDS*32-1:0]  i_wline,
  output logic                      i_done,
  // Master 1: D-cache
  input  logic                      d_req, d_we,
  input  logic [31:0]               d_addr,
  input  logic [LINE_WORDS*32-1:0]  d_wline,
  output logic                      d_done,
  // Shared memory port
  output logic                      m_req, m_we,
  output logic [31:0]               m_addr,
  output logic [LINE_WORDS*32-1:0]  m_wline,
  input  logic                      m_done
);
  typedef enum logic [1:0] {G_NONE, G_I, G_D} grant_e;
  grant_e grant, grant_n;

  always_comb begin
    grant_n = grant;
    if (grant == G_NONE) begin
      if (d_req)      grant_n = G_D;
      else if (i_req) grant_n = G_I;
    end
  end

  always_ff @(posedge clk) begin
    if (rst)                            grant <= G_NONE;
    else if (grant != G_NONE && m_done) grant <= G_NONE;
    else                                grant <= grant_n;
  end

  // Gate m_req on the registered grant so memory never sees an in-flight owner switch.
  assign m_req   = (grant == G_D) ? d_req   : (grant == G_I) ? i_req : 1'b0;
  assign m_we    = (grant == G_D) ? d_we    : (grant == G_I) ? i_we  : 1'b0;
  assign m_addr  = (grant == G_D) ? d_addr  : i_addr;
  assign m_wline = (grant == G_D) ? d_wline : i_wline;
  assign i_done  = (grant == G_I) && m_done;
  assign d_done  = (grant == G_D) && m_done;

endmodule
