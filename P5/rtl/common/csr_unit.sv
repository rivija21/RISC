// Machine-mode CSR file, trap/MRET state, interrupt gating, and cycle/instret counters.
// Only M-mode is implemented. csr_rdata and csr_illegal are combinational from csr_addr;
// writes, traps, and MRET updates commit on posedge clk.
module csr_unit
  import rv_pkg::*;
#(
  parameter bit HAS_M = 1'b1          // sets the M bit in misa
)(
  input  logic        clk,
  input  logic        rst,

  // CSR read/write port
  input  logic [11:0] csr_addr,       // instr[31:20]
  input  logic [1:0]  csr_cmd,        // funct3[1:0]: 01=RW, 10=RS (set), 11=RC (clear)
  input  logic [31:0] csr_src,        // rs1 value or zero-extended uimm
  input  logic        csr_wr_intent,  // 0 for CSRRS/C when rs1/uimm == 0 (pure read)
  input  logic        csr_commit,     // actually commit the write this cycle
  output logic [31:0] csr_rdata,      // pre-write CSR value (written to rd)
  output logic        csr_illegal,    // unimplemented CSR or write to read-only CSR

  // Trap and MRET interface
  input  logic        trap_take,
  input  logic [31:0] trap_cause,
  input  logic [31:0] trap_epc,       // PC to save into mepc
  input  logic [31:0] trap_tval,      // faulting address or instruction word
  input  logic        mret_take,
  output logic [31:0] mtvec_o,
  output logic [31:0] mepc_o,

  // Performance counters and interrupts
  input  logic        retire,         // pulse high when an instruction retires
  input  logic [63:0] mtime,          // live timer count from MMIO
  input  logic        mtip,           // timer interrupt pending
  input  logic        meip,           // external interrupt pending
  output logic        irq_pending,    // enabled interrupt ready to be taken
  output logic [31:0] irq_cause
);
  // Note: CSRRS/CSRRC with rs1=x0 (or uimm=0) suppress csr_wr_intent in the core
  // so software can read read-only CSRs like cycle/time without trapping.

  logic        mstatus_mie, mstatus_mpie;
  logic        mie_msie, mie_mtie, mie_meie;
  logic [31:0] mtvec, mscratch, mepc, mcause, mtval;
  logic [63:0] mcycle, minstret;

  // misa: MXL=01 (32-bit), bit 8='I', bit 12='M'
  localparam logic [31:0] MISA = 32'h4000_0100 | (HAS_M ? 32'h0000_1000 : 32'h0);

  // MPP (mstatus[12:11]) is hardwired to 2'b11 since we only support M-mode.
  logic [31:0] mstatus_val, mie_val, mip_val;
  assign mstatus_val = {19'b0, 2'b11, 3'b0, mstatus_mpie, 3'b0, mstatus_mie, 3'b0};
  assign mie_val     = {20'b0, mie_meie, 3'b0, mie_mtie, 3'b0, mie_msie, 3'b0};
  assign mip_val     = {20'b0, meip, 3'b0, mtip, 7'b0};

  // Combinational read mux and address legality check
  logic known;
  always_comb begin
    known     = 1'b1;
    csr_rdata = 32'b0;
    case (csr_addr)
      CSR_MSTATUS:   csr_rdata = mstatus_val;
      CSR_MSTATUSH:  csr_rdata = 32'b0;
      CSR_MISA:      csr_rdata = MISA;
      CSR_MIE:       csr_rdata = mie_val;
      CSR_MTVEC:     csr_rdata = mtvec;
      CSR_MSCRATCH:  csr_rdata = mscratch;
      CSR_MEPC:      csr_rdata = mepc;
      CSR_MCAUSE:    csr_rdata = mcause;
      CSR_MTVAL:     csr_rdata = mtval;
      CSR_MIP:       csr_rdata = mip_val;
      CSR_MCYCLE,   CSR_CYCLE:    csr_rdata = mcycle[31:0];
      CSR_MCYCLEH,  CSR_CYCLEH:   csr_rdata = mcycle[63:32];
      CSR_MINSTRET, CSR_INSTRET:  csr_rdata = minstret[31:0];
      CSR_MINSTRETH,CSR_INSTRETH: csr_rdata = minstret[63:32];
      CSR_TIME:      csr_rdata = mtime[31:0];
      CSR_TIMEH:     csr_rdata = mtime[63:32];
      CSR_MVENDORID, CSR_MARCHID, CSR_MIMPID, CSR_MHARTID: csr_rdata = 32'b0;
      default:       known = 1'b0;
    endcase
  end
  // Per RISC-V spec, CSR addresses with bits [11:10] == 2'b11 are read-only.
  assign csr_illegal = !known || (csr_wr_intent && csr_addr[11:10] == 2'b11);

  // Compute next CSR value for RW / RS / RC
  logic [31:0] wval;
  always_comb begin
    case (csr_cmd)
      2'b01:   wval = csr_src;
      2'b10:   wval = csr_rdata |  csr_src;
      2'b11:   wval = csr_rdata & ~csr_src;
      default: wval = csr_rdata;
    endcase
  end

  logic do_write;
  assign do_write = csr_commit && csr_wr_intent && !csr_illegal;

  always_ff @(posedge clk) begin
    if (rst) begin
      mstatus_mie  <= 1'b0;
      mstatus_mpie <= 1'b0;
      {mie_msie, mie_mtie, mie_meie} <= 3'b0;
      mtvec    <= 32'b0;
      mscratch <= 32'b0;
      mepc     <= 32'b0;
      mcause   <= 32'b0;
      mtval    <= 32'b0;
      mcycle   <= 64'b0;
      minstret <= 64'b0;
    end else begin
      // Counters increment every cycle/retire unless overridden by an explicit CSR write below.
      mcycle   <= mcycle + 64'd1;
      if (retire) minstret <= minstret + 64'd1;

      if (trap_take) begin
        // Save faulting PC (word-aligned), cause/tval, and push MIE -> MPIE
        mepc         <= {trap_epc[31:2], 2'b00};
        mcause       <= trap_cause;
        mtval        <= trap_tval;
        mstatus_mpie <= mstatus_mie;
        mstatus_mie  <= 1'b0;
      end else if (mret_take) begin
        // Restore MIE from MPIE; MPIE resets to 1 per spec
        mstatus_mie  <= mstatus_mpie;
        mstatus_mpie <= 1'b1;
      end else if (do_write) begin
        case (csr_addr)
          CSR_MSTATUS: begin
            mstatus_mie  <= wval[3];
            mstatus_mpie <= wval[7];
          end
          CSR_MIE: begin
            mie_msie <= wval[3];
            mie_mtie <= wval[7];
            mie_meie <= wval[11];
          end
          CSR_MTVEC:     mtvec    <= {wval[31:2], 2'b00};   // direct mode only (low 2 bits 0)
          CSR_MSCRATCH:  mscratch <= wval;
          CSR_MEPC:      mepc     <= {wval[31:2], 2'b00};
          CSR_MCAUSE:    mcause   <= wval;
          CSR_MTVAL:     mtval    <= wval;
          CSR_MCYCLE:    mcycle[31:0]    <= wval;
          CSR_MCYCLEH:   mcycle[63:32]   <= wval;
          CSR_MINSTRET:  minstret[31:0]  <= wval;
          CSR_MINSTRETH: minstret[63:32] <= wval;
          default: ;                  // misa, mip, mstatush ignore writes
        endcase
      end
    end
  end

  assign mtvec_o = mtvec;
  assign mepc_o  = mepc;

  // Interrupts require global MIE, individual MIE bit, and pending line.
  // External interrupts take priority over timer interrupts.
  logic ext_irq, tmr_irq;
  assign ext_irq     = mstatus_mie && mie_meie && meip;
  assign tmr_irq     = mstatus_mie && mie_mtie && mtip;
  assign irq_pending = ext_irq || tmr_irq;
  assign irq_cause   = ext_irq ? CAUSE_IRQ_M_EXT : CAUSE_IRQ_M_TIMER;

endmodule
