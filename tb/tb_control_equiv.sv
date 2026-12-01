// =============================================================================
// tb_control_equiv.sv  -  proves that the microprogrammed (ROM) control unit
//                         and the hardwired control unit produce the SAME
//                         control word for every instruction.
//   1. exhaustive over opcode[6:0] x funct3 x funct7 (2^17 combinations),
//      with the register fields 0 and with random register fields
//   2. every SYSTEM special encoding (ECALL, EBREAK, MRET, WFI) and neighbours
//   3. N_RANDOM completely random 32-bit words
// Both variants are checked: with and without the M extension.
// =============================================================================
`timescale 1ns/1ps
module tb_control_equiv;
  import rv_pkg::*;
  parameter int N_RANDOM = 2_000_000;

  logic [31:0] instr;
  ctrl_t rom_m, hw_m, rom_i, hw_i;
  instr_id_e id_m, id_i;

  control_rom       #(.HAS_M(1'b1)) u_rom_m (.instr, .ctrl(rom_m), .id(id_m));
  control_hardwired #(.HAS_M(1'b1)) u_hw_m  (.instr, .ctrl(hw_m));
  control_rom       #(.HAS_M(1'b0)) u_rom_i (.instr, .ctrl(rom_i), .id(id_i));
  control_hardwired #(.HAS_M(1'b0)) u_hw_i  (.instr, .ctrl(hw_i));

  longint checks = 0, errors = 0, legal = 0;

  task automatic check(input logic [31:0] w);
    instr = w;
    #1;
    checks++;
    if (!rom_m.illegal) legal++;
    if (rom_m !== hw_m || rom_i !== hw_i) begin
      errors++;
      if (errors <= 10)
        $display("MISMATCH instr=%08h  ROM=%h HW=%h (RV32IM)  ROM=%h HW=%h (RV32I)",
                 w, rom_m, hw_m, rom_i, hw_i);
    end
  endtask

  initial begin
    // 1. exhaustive opcode / funct3 / funct7
    for (int op = 0; op < 128; op++)
      for (int f3 = 0; f3 < 8; f3++)
        for (int f7 = 0; f7 < 128; f7++) begin
          check({7'(f7), 5'd0, 5'd0, 3'(f3), 5'd0, 7'(op)});
          check({7'(f7), 5'($urandom), 5'($urandom), 3'(f3), 5'($urandom), 7'(op)});
        end
    // 2. SYSTEM encodings and single-bit neighbours
    begin
      logic [31:0] sys [4] = '{32'h0000_0073, 32'h0010_0073, 32'h3020_0073, 32'h1050_0073};
      for (int k = 0; k < 4; k++) begin
        check(sys[k]);
        for (int bit_i = 0; bit_i < 32; bit_i++) check(sys[k] ^ (32'h1 << bit_i));
      end
    end
    // 3. random words
    for (int n = 0; n < N_RANDOM; n++) check($urandom);

    $display("tb_control_equiv: %0d instructions (%0d legal), %0d mismatches -> %s",
             checks, legal, errors, errors ? "FAIL" : "PASS");
    $finish;
  end
endmodule
