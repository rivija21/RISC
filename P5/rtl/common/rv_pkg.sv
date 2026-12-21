// Shared RV32I/M definitions: opcodes, control word, CSR map, MMIO map, and LSU helpers.
package rv_pkg;

  // Major opcodes (instr[6:0]); all standard 32-bit RV32 encodings have instr[1:0] == 2'b11.
  localparam logic [6:0] OPC_LOAD     = 7'b0000011;
  localparam logic [6:0] OPC_MISC_MEM = 7'b0001111;  // FENCE, FENCE.I
  localparam logic [6:0] OPC_OP_IMM   = 7'b0010011;  // ADDI, SLTI, ...
  localparam logic [6:0] OPC_AUIPC    = 7'b0010111;
  localparam logic [6:0] OPC_STORE    = 7'b0100011;
  localparam logic [6:0] OPC_OP       = 7'b0110011;  // ADD, SUB, ... and RV32M
  localparam logic [6:0] OPC_LUI      = 7'b0110111;
  localparam logic [6:0] OPC_BRANCH   = 7'b1100011;
  localparam logic [6:0] OPC_JALR     = 7'b1100111;
  localparam logic [6:0] OPC_JAL      = 7'b1101111;
  localparam logic [6:0] OPC_SYSTEM   = 7'b1110011;  // ECALL, EBREAK, CSR*, MRET

  // ALU operations (covers all 10 base RV32I arithmetic/logic ops)
  typedef enum logic [3:0] {
    ALU_ADD  = 4'd0,
    ALU_SUB  = 4'd1,
    ALU_SLL  = 4'd2,   // shift left logical
    ALU_SLT  = 4'd3,   // set if less than (signed)
    ALU_SLTU = 4'd4,   // set if less than (unsigned)
    ALU_XOR  = 4'd5,
    ALU_SRL  = 4'd6,   // shift right logical (zero-fill)
    ALU_SRA  = 4'd7,   // shift right arithmetic (sign-fill)
    ALU_OR   = 4'd8,
    ALU_AND  = 4'd9
  } alu_op_e;

  // Immediate format selector for imm_gen
  typedef enum logic [2:0] {
    IMM_I = 3'd0,      // 12-bit signed: loads, OP-IMM, JALR
    IMM_S = 3'd1,      // 12-bit signed: stores
    IMM_B = 3'd2,      // 13-bit signed, LSB=0: branches
    IMM_U = 3'd3,      // upper 20 bits << 12: LUI, AUIPC
    IMM_J = 3'd4       // 21-bit signed, LSB=0: JAL
  } imm_e;

  // ALU operand A mux select
  typedef enum logic [1:0] {
    A_RS1  = 2'd0,
    A_PC   = 2'd1,
    A_ZERO = 2'd2
  } asel_e;

  // ALU operand B mux select
  typedef enum logic [0:0] {
    B_RS2 = 1'b0,
    B_IMM = 1'b1
  } bsel_e;

  // Register-file write-back mux select
  typedef enum logic [2:0] {
    WB_ALU = 3'd0,     // ALU output
    WB_MEM = 3'd1,     // sign/zero-extended load data
    WB_PC4 = 3'd2,     // return address (PC + 4) for JAL/JALR
    WB_CSR = 3'd3,     // previous CSR value
    WB_MD  = 3'd4      // RV32M mul/div result
  } wb_e;

  // Decoded control word driving the single-cycle and pipelined datapaths.
  // Both control_hardwired and control_rom emit this exact packed layout.
  typedef struct packed {
    logic    illegal;    // unrecognized or unsupported encoding
    logic    reg_write;  // enable rd write-back
    asel_e   a_sel;      // ALU input A source
    bsel_e   b_sel;      // ALU input B source
    alu_op_e alu_op;     // ALU operation
    imm_e    imm_type;   // immediate format
    logic    mem_read;   // data memory load
    logic    mem_write;  // data memory store
    wb_e     wb_sel;     // write-back data source
    logic    branch;     // conditional branch
    logic    jal;        // jump and link
    logic    jalr;       // jump and link register
    logic    csr;        // CSR read/modify/write
    logic    ecall;
    logic    ebreak;
    logic    mret;
    logic    muldiv;     // RV32M multiply/divide op
  } ctrl_t;

  localparam int CTRL_W = $bits(ctrl_t);

  // Compact instruction ID used to index control_rom and the multi-cycle dispatch table.
  typedef enum logic [5:0] {
    I_ILLEGAL = 6'd0,
    I_LUI, I_AUIPC, I_JAL, I_JALR,
    I_BEQ, I_BNE, I_BLT, I_BGE, I_BLTU, I_BGEU,
    I_LB, I_LH, I_LW, I_LBU, I_LHU,
    I_SB, I_SH, I_SW,
    I_ADDI, I_SLTI, I_SLTIU, I_XORI, I_ORI, I_ANDI, I_SLLI, I_SRLI, I_SRAI,
    I_ADD, I_SUB, I_SLL, I_SLT, I_SLTU, I_XOR, I_SRL, I_SRA, I_OR, I_AND,
    I_FENCE, I_FENCE_I, I_ECALL, I_EBREAK, I_MRET, I_WFI,
    I_CSRRW, I_CSRRS, I_CSRRC, I_CSRRWI, I_CSRRSI, I_CSRRCI,
    I_MUL, I_MULH, I_MULHSU, I_MULHU, I_DIV, I_DIVU, I_REM, I_REMU
  } instr_id_e;

  // Machine-mode and read-only counter CSR addresses
  localparam logic [11:0] CSR_MSTATUS   = 12'h300;
  localparam logic [11:0] CSR_MISA      = 12'h301;
  localparam logic [11:0] CSR_MIE       = 12'h304;
  localparam logic [11:0] CSR_MTVEC     = 12'h305;
  localparam logic [11:0] CSR_MSTATUSH  = 12'h310;
  localparam logic [11:0] CSR_MSCRATCH  = 12'h340;
  localparam logic [11:0] CSR_MEPC      = 12'h341;
  localparam logic [11:0] CSR_MCAUSE    = 12'h342;
  localparam logic [11:0] CSR_MTVAL     = 12'h343;
  localparam logic [11:0] CSR_MIP       = 12'h344;
  localparam logic [11:0] CSR_MCYCLE    = 12'hB00;
  localparam logic [11:0] CSR_MINSTRET  = 12'hB02;
  localparam logic [11:0] CSR_MCYCLEH   = 12'hB80;
  localparam logic [11:0] CSR_MINSTRETH = 12'hB82;
  localparam logic [11:0] CSR_CYCLE     = 12'hC00;   // user-visible read-only mirrors
  localparam logic [11:0] CSR_TIME      = 12'hC01;
  localparam logic [11:0] CSR_INSTRET   = 12'hC02;
  localparam logic [11:0] CSR_CYCLEH    = 12'hC80;
  localparam logic [11:0] CSR_TIMEH     = 12'hC81;
  localparam logic [11:0] CSR_INSTRETH  = 12'hC82;
  localparam logic [11:0] CSR_MVENDORID = 12'hF11;
  localparam logic [11:0] CSR_MARCHID   = 12'hF12;
  localparam logic [11:0] CSR_MIMPID    = 12'hF13;
  localparam logic [11:0] CSR_MHARTID   = 12'hF14;

  // Trap cause codes for mcause (interrupts have bit 31 set)
  localparam logic [31:0] CAUSE_INSTR_MISALIGNED = 32'd0;
  localparam logic [31:0] CAUSE_ILLEGAL_INSTR    = 32'd2;
  localparam logic [31:0] CAUSE_BREAKPOINT       = 32'd3;
  localparam logic [31:0] CAUSE_LOAD_MISALIGNED  = 32'd4;
  localparam logic [31:0] CAUSE_STORE_MISALIGNED = 32'd6;
  localparam logic [31:0] CAUSE_ECALL_M          = 32'd11;
  localparam logic [31:0] CAUSE_IRQ_M_TIMER      = 32'h8000_0007;
  localparam logic [31:0] CAUSE_IRQ_M_EXT        = 32'h8000_000B;

  // SoC address map shared across single-cycle, multi-cycle, and pipelined variants:
  //   0x0000_0000 .. RAM_BYTES-1 : main RAM (lowest 16 MiB window)
  //   0x0200_4000 / 0x0200_BFF8  : CLINT-style mtimecmp / mtime (64-bit, lo then hi)
  //   0x1000_0000                : sim console TX (write a byte)
  //   0x1000_0004                : sim exit trigger (write exit code)
  //   0x1000_0008                : 32-bit GPIO output (drives LEDs on FPGA)
  //   0x1000_0010 .. 0x1000_0020 : read-only cache perf counters
  localparam logic [31:0] MMIO_MTIMECMP = 32'h0200_4000;
  localparam logic [31:0] MMIO_MTIME    = 32'h0200_BFF8;
  localparam logic [31:0] MMIO_CONSOLE  = 32'h1000_0000;
  localparam logic [31:0] MMIO_EXIT     = 32'h1000_0004;
  localparam logic [31:0] MMIO_GPIO     = 32'h1000_0008;
  localparam logic [31:0] MMIO_IC_HIT   = 32'h1000_0010;
  localparam logic [31:0] MMIO_IC_MISS  = 32'h1000_0014;
  localparam logic [31:0] MMIO_DC_HIT   = 32'h1000_0018;
  localparam logic [31:0] MMIO_DC_MISS  = 32'h1000_001C;
  localparam logic [31:0] MMIO_DC_WB    = 32'h1000_0020;

  // Anything above 0x00FF_FFFF is treated as uncached MMIO space.
  function automatic logic is_mmio(input logic [31:0] addr);
    return (addr[31:24] != 8'h00);
  endfunction

  // Derive the ALU op from funct3 and bit 30 for OP / OP-IMM instructions.
  // Note: SUB only exists for reg-reg (OPC_OP); ADDI ignores bit 30 since it's part of the imm.
  function automatic alu_op_e alu_op_from_ir(input logic [31:0] ir);
    logic [2:0] f3;
    logic       is_op, b30;
    f3    = ir[14:12];
    is_op = (ir[6:0] == OPC_OP);
    b30   = ir[30];
    case (f3)
      3'b000:  if (is_op && b30) return ALU_SUB; else return ALU_ADD;
      3'b001:  return ALU_SLL;
      3'b010:  return ALU_SLT;
      3'b011:  return ALU_SLTU;
      3'b100:  return ALU_XOR;
      3'b101:  if (b30) return ALU_SRA; else return ALU_SRL;
      3'b110:  return ALU_OR;
      default: return ALU_AND;
    endcase
  endfunction

  // Check natural alignment from the low 2 address bits and funct3[1:0] (00=B, 01=H, 10=W).
  function automatic logic lsu_misaligned(input logic [1:0] off,
                                          input logic [2:0] f3);
    case (f3[1:0])
      2'b00:   return 1'b0;           // byte accesses never misalign
      2'b01:   return off[0];         // halfword must be 2-byte aligned
      default: return (off != 2'b00); // word must be 4-byte aligned
    endcase
  endfunction

  // Pack byte enables and replicated write data for little-endian 32-bit memory.
  // Replicating the byte/halfword across all lanes avoids a barrel shifter on the store path.
  function automatic logic [35:0] lsu_store(input logic [31:0] data,
                                            input logic [1:0]  off,
                                            input logic [2:0]  f3);
    logic [31:0] wdata;
    logic [3:0]  be;
    case (f3[1:0])
      2'b00: begin wdata = {4{data[7:0]}};  be = 4'b0001 << off;          end
      2'b01: begin wdata = {2{data[15:0]}}; be = off[1] ? 4'b1100 : 4'b0011; end
      default: begin wdata = data;          be = 4'b1111;                  end
    endcase
    return {be, wdata};
  endfunction

  // Extract the addressed byte/halfword from a 32-bit little-endian word and sign/zero extend.
  // funct3[2] == 1 selects zero-extension (LBU/LHU).
  function automatic logic [31:0] lsu_load(input logic [31:0] word,
                                           input logic [1:0]  off,
                                           input logic [2:0]  f3);
    logic [7:0]  b;
    logic [15:0] h;
    b = word[8*off +: 8];
    h = off[1] ? word[31:16] : word[15:0];
    case (f3)
      3'b000:  return {{24{b[7]}},  b};   // LB
      3'b001:  return {{16{h[15]}}, h};   // LH
      3'b100:  return {24'b0, b};         // LBU
      3'b101:  return {16'b0, h};         // LHU
      default: return word;               // LW
    endcase
  endfunction

endpackage
