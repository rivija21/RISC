#include "iss.h"
#include <cstdio>

namespace {
inline int32_t sx(uint32_t v, int bits) { return int32_t(v << (32 - bits)) >> (32 - bits); }
inline uint32_t bits(uint32_t v, int hi, int lo) { return (v >> lo) & ((1u << (hi - lo + 1)) - 1); }

inline int32_t imm_i(uint32_t i) { return int32_t(i) >> 20; }
inline int32_t imm_s(uint32_t i) { return sx((bits(i, 31, 25) << 5) | bits(i, 11, 7), 12); }
inline int32_t imm_b(uint32_t i) {
  return sx((bits(i, 31, 31) << 12) | (bits(i, 7, 7) << 11) | (bits(i, 30, 25) << 5) | (bits(i, 11, 8) << 1), 13);
}
inline uint32_t imm_u(uint32_t i) { return i & 0xFFFFF000u; }
inline int32_t imm_j(uint32_t i) {
  return sx((bits(i, 31, 31) << 20) | (bits(i, 19, 12) << 12) | (bits(i, 20, 20) << 11) | (bits(i, 30, 21) << 1), 21);
}

uint32_t muldiv(uint32_t f3, uint32_t a, uint32_t b) {
  int32_t sa = int32_t(a), sb = int32_t(b);
  switch (f3) {
    case 0: return a * b;
    case 1: return uint32_t((int64_t(sa) * int64_t(sb)) >> 32);
    case 2: return uint32_t((int64_t(sa) * int64_t(uint64_t(b))) >> 32);
    case 3: return uint32_t((uint64_t(a) * uint64_t(b)) >> 32);
    case 4: return b == 0 ? 0xFFFFFFFFu : (sa == INT32_MIN && sb == -1) ? a : uint32_t(sa / sb);
    case 5: return b == 0 ? 0xFFFFFFFFu : a / b;
    case 6: return b == 0 ? a : (sa == INT32_MIN && sb == -1) ? 0 : uint32_t(sa % sb);
    default: return b == 0 ? a : a % b;
  }
}
}

void Iss::reset(uint32_t start_pc) {
  pc = start_pc;
  for (auto& r : x) r = 0;
  mstatus_mie = mstatus_mpie = 0;
  mie = mtvec = mscratch = mepc = mcause = mtval = 0;
  mcycle = minstret = 0;
}

// matches rtl/csr.sv
bool Iss::csr_read(uint32_t a, uint32_t& v, bool& nondet) const {
  nondet = false;
  switch (a) {
    case 0x300: v = (mstatus_mie << 3) | (mstatus_mpie << 7) | (3u << 11); return true;
    case 0x301: v = 0x40001100u; return true;
    case 0x304: v = mie; return true;
    case 0x305: v = mtvec; return true;
    case 0x340: v = mscratch; return true;
    case 0x341: v = mepc; return true;
    case 0x342: v = mcause; return true;
    case 0x343: v = mtval; return true;
    case 0x344: v = plat.mtip() ? (1u << 7) : 0; nondet = true; return true;
    case 0x320: v = 0; return true;
    case 0xF11: case 0xF12: case 0xF13: case 0xF14: case 0xF15: v = 0; return true;
  }
  if (a == 0xB00 || a == 0xC00) { v = uint32_t(mcycle); nondet = true; return true; }
  if (a == 0xB80 || a == 0xC80) { v = uint32_t(mcycle >> 32); nondet = true; return true; }
  if (a == 0xB02 || a == 0xC02) { v = uint32_t(minstret); nondet = true; return true; }
  if (a == 0xB82 || a == 0xC82) { v = uint32_t(minstret >> 32); nondet = true; return true; }
  if ((a >= 0xB03 && a <= 0xB0A) || (a >= 0xB83 && a <= 0xB8A) ||
      (a >= 0xC03 && a <= 0xC0A) || (a >= 0xC83 && a <= 0xC8A)) { v = 0; nondet = true; return true; }
  if (a >= 0x323 && a <= 0x32A) { v = 0; return true; }
  return false;
}

bool Iss::csr_write(uint32_t a, uint32_t v) {
  if ((a >> 10) == 3) return false;
  switch (a) {
    case 0x300: mstatus_mie = (v >> 3) & 1; mstatus_mpie = (v >> 7) & 1; return true;
    case 0x301: return true;
    case 0x304: mie = v & 0x888u; return true;
    case 0x305: mtvec = v & ~3u; return true;
    case 0x340: mscratch = v; return true;
    case 0x341: mepc = v & ~3u; return true;
    case 0x342: mcause = v; return true;
    case 0x343: mtval = v; return true;
    case 0x344: return true;
    case 0x320: return true;
    case 0xB00: mcycle = (mcycle & ~0xFFFFFFFFull) | v; return true;
    case 0xB80: mcycle = (mcycle & 0xFFFFFFFFull) | (uint64_t(v) << 32); return true;
    case 0xB02: minstret = (minstret & ~0xFFFFFFFFull) | v; return true;
    case 0xB82: minstret = (minstret & 0xFFFFFFFFull) | (uint64_t(v) << 32); return true;
  }
  if ((a >= 0xB03 && a <= 0xB0A) || (a >= 0xB83 && a <= 0xB8A)) return true;
  if (a >= 0x323 && a <= 0x32A) return true;
  return false;
}

bool Iss::interrupt_pending() const {
  return mstatus_mie && (mie & (1u << 7)) && plat.mtip();
}

CommitRec Iss::trap(CommitRec& r, uint32_t cause, uint32_t tval) {
  r.trap = true; r.cause = cause; r.tval = tval;
  r.rd_wen = false; r.st = false; r.ld = false;
  mepc = r.pc; mcause = cause; mtval = tval;
  mstatus_mpie = mstatus_mie; mstatus_mie = 0;
  pc = mtvec; r.next_pc = pc;
  mcycle++;
  return r;
}

CommitRec Iss::take_interrupt(uint32_t cause) {
  CommitRec r; r.pc = pc; r.insn = plat.read32(pc); r.interrupt = true;
  mcycle--;
  return trap(r, cause, 0);
}

CommitRec Iss::step() {
  if (auto_irq && interrupt_pending()) return take_interrupt(CAUSE_IRQ_MTIMER);

  CommitRec r;
  const uint32_t i = plat.read32(pc);
  r.pc = pc; r.insn = i;
  const uint32_t opc = bits(i, 6, 0), rd = bits(i, 11, 7), f3 = bits(i, 14, 12);
  const uint32_t rs1 = bits(i, 19, 15), rs2 = bits(i, 24, 20), f7 = bits(i, 31, 25);
  const uint32_t a = x[rs1], b = x[rs2];
  uint32_t npc = pc + 4;
  r.rs1 = uint8_t(rs1); r.rs2 = uint8_t(rs2);
  auto wr = [&](uint32_t v) { r.rd_wen = rd != 0; r.rd = uint8_t(rd); r.rd_val = v; };
  auto illegal = [&]() { return trap(r, CAUSE_ILLEGAL, i); };

  switch (opc) {
    case 0x37: wr(imm_u(i)); break;
    case 0x17: wr(pc + imm_u(i)); break;
    case 0x6F: {
      r.cls = InsnClass::JAL; r.taken = true;
      uint32_t t = pc + imm_j(i);
      if (t & 3) return trap(r, CAUSE_MISALIGNED_FETCH, t);
      wr(pc + 4); npc = t; break;
    }
    case 0x67: {
      if (f3 != 0) return illegal();
      r.cls = InsnClass::JALR; r.uses_rs1 = true; r.taken = true;
      uint32_t t = (a + imm_i(i)) & ~1u;
      if (t & 3) return trap(r, CAUSE_MISALIGNED_FETCH, t);
      wr(pc + 4); npc = t; break;
    }
    case 0x63: {
      r.cls = InsnClass::BRANCH; r.uses_rs1 = r.uses_rs2 = true;
      bool t;
      switch (f3) {
        case 0: t = a == b; break;
        case 1: t = a != b; break;
        case 4: t = int32_t(a) < int32_t(b); break;
        case 5: t = int32_t(a) >= int32_t(b); break;
        case 6: t = a < b; break;
        case 7: t = a >= b; break;
        default: return illegal();
      }
      r.taken = t;
      if (t) {
        uint32_t tg = pc + imm_b(i);
        if (tg & 3) return trap(r, CAUSE_MISALIGNED_FETCH, tg);
        npc = tg;
      }
      break;
    }
    case 0x03: {
      if (f3 == 3 || f3 > 5) return illegal();
      r.cls = InsnClass::LOAD; r.uses_rs1 = true;
      uint32_t ad = a + imm_i(i);
      if (((f3 & 3) == 1 && (ad & 1)) || ((f3 & 3) == 2 && (ad & 3)))
        return trap(r, CAUSE_MISALIGNED_LOAD, ad);
      uint32_t w = plat.read32(ad) >> (8 * (ad & 3)), v;
      switch (f3) {
        case 0: v = uint32_t(sx(w & 0xFF, 8)); break;
        case 1: v = uint32_t(sx(w & 0xFFFF, 16)); break;
        case 4: v = w & 0xFF; break;
        case 5: v = w & 0xFFFF; break;
        default: v = w;
      }
      r.ld = true; r.ld_addr = ad; r.nondet = Platform::is_mmio(ad);
      wr(v); break;
    }
    case 0x23: {
      if (f3 > 2) return illegal();
      r.cls = InsnClass::STORE; r.uses_rs1 = r.uses_rs2 = true;
      uint32_t ad = a + imm_s(i);
      if ((f3 == 1 && (ad & 1)) || (f3 == 2 && (ad & 3))) return trap(r, CAUSE_MISALIGNED_STORE, ad);
      uint8_t strb = uint8_t((f3 == 0 ? 0x1 : f3 == 1 ? 0x3 : 0xF) << (ad & 3));
      uint32_t data = b << (8 * (ad & 3));
      r.st = true; r.st_addr = ad & ~3u; r.st_data = data; r.st_strb = strb;
      plat.write32(ad, data, strb);
      break;
    }
    case 0x13: {
      r.uses_rs1 = true;
      int32_t im = imm_i(i); uint32_t sh = rs2;
      switch (f3) {
        case 0: wr(a + im); break;
        case 2: wr(int32_t(a) < im); break;
        case 3: wr(a < uint32_t(im)); break;
        case 4: wr(a ^ im); break;
        case 6: wr(a | im); break;
        case 7: wr(a & im); break;
        case 1: if (f7 != 0) return illegal(); wr(a << sh); break;
        default:
          if (f7 == 0x00) wr(a >> sh);
          else if (f7 == 0x20) wr(uint32_t(int32_t(a) >> sh));
          else return illegal();
      }
      break;
    }
    case 0x33: {
      r.uses_rs1 = r.uses_rs2 = true;
      if (f7 == 0x01) { r.cls = f3 < 4 ? InsnClass::MUL : InsnClass::DIV; wr(muldiv(f3, a, b)); break; }
      if (f7 != 0x00 && !(f7 == 0x20 && (f3 == 0 || f3 == 5))) return illegal();
      switch (f3) {
        case 0: wr(f7 ? a - b : a + b); break;
        case 1: wr(a << (b & 31)); break;
        case 2: wr(int32_t(a) < int32_t(b)); break;
        case 3: wr(a < b); break;
        case 4: wr(a ^ b); break;
        case 5: wr(f7 ? uint32_t(int32_t(a) >> (b & 31)) : a >> (b & 31)); break;
        case 6: wr(a | b); break;
        default: wr(a & b);
      }
      break;
    }
    case 0x0F:
      if (f3 > 1) return illegal();
      r.cls = InsnClass::FENCE; break;
    case 0x73: {
      r.cls = InsnClass::SYSTEM;
      if (f3 == 0) {
        if (i == 0x00000073u) return trap(r, CAUSE_ECALL_M, 0);
        if (i == 0x00100073u) return trap(r, CAUSE_BREAKPOINT, pc);
        if (i == 0x30200073u) { mstatus_mie = mstatus_mpie; mstatus_mpie = 1; npc = mepc; r.taken = true; break; }
        if (i == 0x10500073u) break;
        return illegal();
      }
      if (f3 == 4) return illegal();
      r.cls = InsnClass::CSR;
      const uint32_t csr = bits(i, 31, 20), src = (f3 & 4) ? rs1 : a;
      r.uses_rs1 = !(f3 & 4);
      const bool writes = (f3 & 3) == 1 || rs1 != 0;
      uint32_t old = 0; bool nd = false;
      if (!csr_read(csr, old, nd)) return illegal();
      if (writes && (csr >> 10) == 3) return illegal();
      if (writes) {
        uint32_t nv = (f3 & 3) == 1 ? src : (f3 & 3) == 2 ? (old | src) : (old & ~src);
        csr_write(csr, nv);
      }
      r.nondet = nd;
      wr(old);
      break;
    }
    default: return illegal();
  }
  if (r.rd_wen) x[rd] = r.rd_val;
  x[0] = 0;
  pc = npc; r.next_pc = npc;
  minstret++; mcycle++;
  return r;
}

std::string disasm(uint32_t i, uint32_t pc) {
  static const char* rn[32] = {"zero","ra","sp","gp","tp","t0","t1","t2","s0","s1","a0","a1","a2","a3","a4","a5",
                               "a6","a7","s2","s3","s4","s5","s6","s7","s8","s9","s10","s11","t3","t4","t5","t6"};
  char b[96];
  const uint32_t opc = bits(i, 6, 0), rd = bits(i, 11, 7), f3 = bits(i, 14, 12);
  const uint32_t rs1 = bits(i, 19, 15), rs2 = bits(i, 24, 20), f7 = bits(i, 31, 25);
  switch (opc) {
    case 0x37: snprintf(b, sizeof b, "lui %s,0x%x", rn[rd], i >> 12); break;
    case 0x17: snprintf(b, sizeof b, "auipc %s,0x%x", rn[rd], i >> 12); break;
    case 0x6F: snprintf(b, sizeof b, "jal %s,%x", rn[rd], pc + imm_j(i)); break;
    case 0x67: snprintf(b, sizeof b, "jalr %s,%d(%s)", rn[rd], imm_i(i), rn[rs1]); break;
    case 0x63: { static const char* n[8] = {"beq","bne","?","?","blt","bge","bltu","bgeu"};
      snprintf(b, sizeof b, "%s %s,%s,%x", n[f3], rn[rs1], rn[rs2], pc + imm_b(i)); break; }
    case 0x03: { static const char* n[8] = {"lb","lh","lw","?","lbu","lhu","?","?"};
      snprintf(b, sizeof b, "%s %s,%d(%s)", n[f3], rn[rd], imm_i(i), rn[rs1]); break; }
    case 0x23: { static const char* n[8] = {"sb","sh","sw","?","?","?","?","?"};
      snprintf(b, sizeof b, "%s %s,%d(%s)", n[f3], rn[rs2], imm_s(i), rn[rs1]); break; }
    case 0x13: { static const char* n[8] = {"addi","slli","slti","sltiu","xori","srli","ori","andi"};
      const char* m = (f3 == 5 && f7 == 0x20) ? "srai" : n[f3];
      if (f3 == 1 || f3 == 5) snprintf(b, sizeof b, "%s %s,%s,%u", m, rn[rd], rn[rs1], rs2);
      else snprintf(b, sizeof b, "%s %s,%s,%d", m, rn[rd], rn[rs1], imm_i(i));
      break; }
    case 0x33: { static const char* n[8] = {"add","sll","slt","sltu","xor","srl","or","and"};
      static const char* m[8] = {"mul","mulh","mulhsu","mulhu","div","divu","rem","remu"};
      const char* s = f7 == 1 ? m[f3] : (f7 == 0x20 && f3 == 0) ? "sub" : (f7 == 0x20 && f3 == 5) ? "sra" : n[f3];
      snprintf(b, sizeof b, "%s %s,%s,%s", s, rn[rd], rn[rs1], rn[rs2]); break; }
    case 0x0F: snprintf(b, sizeof b, f3 ? "fence.i" : "fence"); break;
    case 0x73:
      if (i == 0x00000073u) snprintf(b, sizeof b, "ecall");
      else if (i == 0x00100073u) snprintf(b, sizeof b, "ebreak");
      else if (i == 0x30200073u) snprintf(b, sizeof b, "mret");
      else if (i == 0x10500073u) snprintf(b, sizeof b, "wfi");
      else { static const char* n[8] = {"?","csrrw","csrrs","csrrc","?","csrrwi","csrrsi","csrrci"};
        if (f3 & 4) snprintf(b, sizeof b, "%s %s,0x%x,%u", n[f3], rn[rd], i >> 20, rs1);
        else snprintf(b, sizeof b, "%s %s,0x%x,%s", n[f3], rn[rd], i >> 20, rn[rs1]); }
      break;
    default: snprintf(b, sizeof b, "unknown 0x%08x", i);
  }
  return b;
}
