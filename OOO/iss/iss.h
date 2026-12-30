#pragma once
#include <cstdint>
#include <string>
#include "platform.h"

enum : uint32_t {
  CAUSE_MISALIGNED_FETCH = 0, CAUSE_ILLEGAL = 2, CAUSE_BREAKPOINT = 3,
  CAUSE_MISALIGNED_LOAD = 4, CAUSE_MISALIGNED_STORE = 6, CAUSE_ECALL_M = 11,
  CAUSE_IRQ_MTIMER = 0x80000007u,
};

enum class InsnClass : uint8_t { ALU, BRANCH, JAL, JALR, LOAD, STORE, MUL, DIV, CSR, SYSTEM, FENCE };

struct CommitRec {
  uint32_t pc = 0, insn = 0, next_pc = 0;
  InsnClass cls = InsnClass::ALU;
  bool trap = false, interrupt = false;
  uint32_t cause = 0, tval = 0;
  bool rd_wen = false; uint8_t rd = 0; uint32_t rd_val = 0;
  uint8_t rs1 = 0, rs2 = 0; bool uses_rs1 = false, uses_rs2 = false;
  bool ld = false; uint32_t ld_addr = 0;
  bool st = false; uint32_t st_addr = 0, st_data = 0; uint8_t st_strb = 0;
  bool taken = false;
  bool nondet = false; // counter CSR or MMIO read
};

class Iss {
 public:
  explicit Iss(Platform& p) : plat(p) { reset(Platform::RAM_BASE); }
  void reset(uint32_t start_pc);

  CommitRec step();
  CommitRec take_interrupt(uint32_t cause);
  bool interrupt_pending() const;

  uint32_t pc = 0;
  uint32_t x[32] = {};
  uint32_t mstatus_mie = 0, mstatus_mpie = 0;
  uint32_t mie = 0, mtvec = 0, mscratch = 0, mepc = 0, mcause = 0, mtval = 0;
  uint64_t mcycle = 0, minstret = 0;
  bool auto_irq = true;

  bool csr_read(uint32_t addr, uint32_t& val, bool& nondet) const;
  bool csr_write(uint32_t addr, uint32_t val);

 private:
  Platform& plat;
  CommitRec trap(CommitRec& r, uint32_t cause, uint32_t tval);
};

std::string disasm(uint32_t insn, uint32_t pc);
