// RV32M iterative multiply/divide unit (booth_mul + restoring_div + muldiv wrapper).
// Handshake: pulse start for 1 cycle -> busy stays high (~32-33 cycles) -> valid latches
// high with result held until the next start. Asserting abort cancels immediately (used on
// pipeline flushes/traps).


// Sequential radix-2 Booth multiplier (1 bit/cycle).
// Both 32-bit operands are extended to 33 bits (sign- or zero-extended based on *_signed)
// so MUL, MULH, MULHSU, and MULHU all run through the exact same signed 33x33 Booth loop.
// Accumulator A is 34 bits wide (1 extra guard bit) so A +/- M never overflows before shifting.
module booth_mul (
  input  logic        clk,
  input  logic        rst,
  input  logic        start,
  input  logic        abort,
  input  logic [31:0] a,            // multiplicand (rs1)
  input  logic [31:0] b,            // multiplier   (rs2)
  input  logic        a_signed,
  input  logic        b_signed,
  output logic        busy,
  output logic        done,         // 1-cycle pulse when product is ready
  output logic [63:0] product
);
  localparam int N = 33;

  logic [N:0]   A;                  // 34-bit accumulator (with guard bit)
  logic [N:0]   M;                  // 34-bit sign-extended multiplicand
  logic [N-1:0] Q;                  // 33-bit multiplier / lower product
  logic         Q_1;                // previous LSB shifted out of Q
  logic [5:0]   count;

  // Booth recoding on {Q[0], Q_1}: 10 -> sub M, 01 -> add M, 00/11 -> hold
  logic [N:0] A_next;
  always_comb begin
    case ({Q[0], Q_1})
      2'b10:   A_next = A - M;
      2'b01:   A_next = A + M;
      default: A_next = A;
    endcase
  end

  always_ff @(posedge clk) begin
    done <= 1'b0;
    if (rst || abort) begin
      busy <= 1'b0;
    end else if (start) begin
      A     <= '0;
      M     <= {{2{a_signed & a[31]}}, a};
      Q     <= {b_signed & b[31], b};
      Q_1   <= 1'b0;
      count <= 6'd33;
      busy  <= 1'b1;
    end else if (busy) begin
      // Arithmetic shift right of {A_next, Q, Q_1}
      A     <= {A_next[N], A_next[N:1]};
      Q     <= {A_next[0], Q[N-1:1]};
      Q_1   <= Q[0];
      count <= count - 6'd1;
      if (count == 6'd1) begin
        busy <= 1'b0;
        done <= 1'b1;
      end
    end
  end

  // Low 64 bits of the 67-bit {A, Q} product
  assign product = {A[30:0], Q};

endmodule


// Unsigned 32-bit restoring divider (1 quotient bit/cycle).
// Shifts the next dividend bit into R, tries R - D, and keeps T if non-negative
// (setting the quotient bit to 1) or restores R_shift otherwise (quotient bit 0).
module restoring_div (
  input  logic        clk,
  input  logic        rst,
  input  logic        start,
  input  logic        abort,
  input  logic [31:0] dividend,
  input  logic [31:0] divisor,
  output logic        busy,
  output logic        done,
  output logic [31:0] quotient,
  output logic [31:0] remainder
);
  logic [32:0] R;                   // 33 bits so trial subtraction carries a sign bit
  logic [31:0] Q, D;
  logic [5:0]  count;

  logic [32:0] R_shift, T;
  assign R_shift = {R[31:0], Q[31]};
  assign T       = R_shift - {1'b0, D};

  always_ff @(posedge clk) begin
    done <= 1'b0;
    if (rst || abort) begin
      busy <= 1'b0;
    end else if (start) begin
      R     <= '0;
      Q     <= dividend;
      D     <= divisor;
      count <= 6'd32;
      busy  <= 1'b1;
    end else if (busy) begin
      if (!T[32]) begin             // T >= 0: keep difference, shift in 1
        R <= T;
        Q <= {Q[30:0], 1'b1};
      end else begin                // T < 0: restore shifted remainder, shift in 0
        R <= R_shift;
        Q <= {Q[30:0], 1'b0};
      end
      count <= count - 6'd1;
      if (count == 6'd1) begin
        busy <= 1'b0;
        done <= 1'b1;
      end
    end
  end

  assign quotient  = Q;
  assign remainder = R[31:0];

endmodule


// RV32M top-level wrapper: decodes funct3, converts signed division to unsigned
// magnitudes, fixes output signs, and handles RISC-V div-by-zero / INT_MIN edge cases.
// (INT_MIN / -1 naturally yields quotient = -2^31 and remainder = 0 in two's complement.)
module muldiv (
  input  logic        clk,
  input  logic        rst,
  input  logic        start,
  input  logic        abort,
  input  logic [2:0]  funct3,
  input  logic [31:0] a,            // rs1
  input  logic [31:0] b,            // rs2
  output logic        busy,
  output logic        valid,        // stays high until next start or abort
  output logic [31:0] result
);
  logic [2:0]  f3_q;
  logic        neg_q, neg_r, div0;
  logic [31:0] a_q;

  logic is_div, a_sgn, b_sgn;
  assign is_div = funct3[2];
  // Signedness per funct3: MULH(001)/MULHSU(010)/DIV(100)/REM(110)
  assign a_sgn  = (funct3 == 3'b001) || (funct3 == 3'b010) ||
                  (funct3 == 3'b100) || (funct3 == 3'b110);
  assign b_sgn  = (funct3 == 3'b001) ||
                  (funct3 == 3'b100) || (funct3 == 3'b110);

  logic [31:0] a_mag, b_mag;
  assign a_mag = (a_sgn && a[31]) ? -a : a;
  assign b_mag = (b_sgn && b[31]) ? -b : b;

  logic        m_busy, m_done, d_busy, d_done;
  logic [63:0] prod;
  logic [31:0] quo, rem;

  booth_mul u_mul (
    .clk, .rst, .abort,
    .start(start && !is_div),
    .a, .b, .a_signed(a_sgn), .b_signed(b_sgn),
    .busy(m_busy), .done(m_done), .product(prod)
  );

  restoring_div u_div (
    .clk, .rst, .abort,
    .start(start && is_div),
    .dividend(a_mag), .divisor(b_mag),
    .busy(d_busy), .done(d_done), .quotient(quo), .remainder(rem)
  );

  // Latch operation metadata at start so inputs don't need to stay stable while busy
  always_ff @(posedge clk) begin
    if (rst || abort) begin
      valid <= 1'b0;
    end else if (start) begin
      valid <= 1'b0;
      f3_q  <= funct3;
      a_q   <= a;
      div0  <= (b == 32'b0);
      neg_q <= a_sgn && (a[31] ^ b[31]);
      neg_r <= a_sgn && a[31];
    end else if (m_done || d_done) begin
      valid <= 1'b1;
    end
  end

  assign busy = m_busy || d_busy;

  // Select output slice and apply sign / divide-by-zero rules per RISC-V M spec
  always_comb begin
    case (f3_q)
      3'b000:  result = prod[31:0];                         // MUL
      3'b001,
      3'b010,
      3'b011:  result = prod[63:32];                        // MULH, MULHSU, MULHU
      3'b100,
      3'b101:  result = div0  ? 32'hFFFF_FFFF              // DIV, DIVU (x/0 -> -1)
                       : (neg_q ? -quo : quo);
      default: result = div0  ? a_q                         // REM, REMU (x%0 -> x)
                       : (neg_r ? -rem : rem);
    endcase
  end

endmodule
