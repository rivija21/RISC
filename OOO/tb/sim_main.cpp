#include <cinttypes>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <memory>
#include "Vtb_top.h"
#include "Vtb_top__Dpi.h"
#include "verilated.h"
#if VM_TRACE
#include "verilated_vcd_c.h"
#endif
#include "elf_loader.h"
#include "iss.h"

static Platform* g_plat = nullptr;

// kanata pipeline viewer trace state
namespace pv {
FILE* f = nullptr;
uint64_t cycle = 0, last_cycle = 0;
uint64_t next_kid = 0, retired = 0;
std::map<uint32_t, uint64_t> open;
const char* names[] = {"F", "Dc", "Rn", "Is", "Rr", "Ex", "Mem", "Wb", "Cm"};
void sync() {
  if (cycle > last_cycle) { fprintf(f, "C\t%llu\n", (unsigned long long)(cycle - last_cycle)); last_cycle = cycle; }
}
void close_older(uint32_t id) {
  for (auto it = open.begin(); it != open.end() && it->first < id;) {
    fprintf(f, "R\t%llu\t0\t1\n", (unsigned long long)it->second);
    it = open.erase(it);
  }
}
}

extern "C" void pv_fetch(unsigned int id, unsigned int pc, unsigned int inst) {
  if (!pv::f) return;
  pv::sync();
  uint64_t k = pv::next_kid++;
  pv::open[id] = k;
  fprintf(pv::f, "I\t%llu\t%u\t0\nL\t%llu\t0\t%08x: %s\nS\t%llu\t0\tF\n", (unsigned long long)k, id,
          (unsigned long long)k, pc, disasm(inst, pc).c_str(), (unsigned long long)k);
}
extern "C" void pv_stage(unsigned int id, unsigned int stage) {
  if (!pv::f || stage == 0 || stage > 8) return;
  auto it = pv::open.find(id);
  if (it == pv::open.end()) return;
  pv::sync();
  fprintf(pv::f, "S\t%llu\t0\t%s\n", (unsigned long long)it->second, pv::names[stage]);
}
extern "C" void pv_retire(unsigned int id) {
  if (!pv::f) return;
  pv::close_older(id);
  auto it = pv::open.find(id);
  if (it == pv::open.end()) return;
  pv::sync();
  fprintf(pv::f, "R\t%llu\t%llu\t0\n", (unsigned long long)it->second, (unsigned long long)pv::retired++);
  pv::open.erase(it);
}

extern "C" unsigned int dpi_mem_read(unsigned int addr) { return g_plat->read32(addr); }
extern "C" void dpi_mem_write(unsigned int addr, unsigned int data, unsigned int strb) {
  g_plat->write32(addr, data, uint8_t(strb));
}

namespace {
template <typename T> uint32_t lane32(const T& v, int s) { return uint32_t(v >> (32 * s)); }

struct Args {
  const char* elf = nullptr;
  bool cosim = true, log = false, quiet = false, perf = false;
  uint64_t max_cycles = 20'000'000;
  uint32_t timer_div = 1;
  const char* vcd = nullptr;
  const char* kanata = nullptr;
  uint64_t kanata_max = 20000;
};

Args parse(int argc, char** argv) {
  Args a;
  for (int k = 1; k < argc; k++) {
    if (!strcmp(argv[k], "--no-cosim")) a.cosim = false;
    else if (!strcmp(argv[k], "--log")) a.log = true;
    else if (!strcmp(argv[k], "--quiet")) a.quiet = true;
    else if (!strcmp(argv[k], "--perf")) a.perf = true;
    else if (!strcmp(argv[k], "--max-cycles") && k + 1 < argc) a.max_cycles = strtoull(argv[++k], nullptr, 0);
    else if (!strcmp(argv[k], "--timer-div") && k + 1 < argc) a.timer_div = uint32_t(strtoul(argv[++k], nullptr, 0));
    else if (!strcmp(argv[k], "--vcd") && k + 1 < argc) a.vcd = argv[++k];
    else if (!strcmp(argv[k], "--kanata") && k + 1 < argc) a.kanata = argv[++k];
    else if (!strcmp(argv[k], "--kanata-cycles") && k + 1 < argc) a.kanata_max = strtoull(argv[++k], nullptr, 0);
    else if (argv[k][0] == '+') ;
    else a.elf = argv[k];
  }
  return a;
}
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  Args args = parse(argc, argv);
  if (!args.elf) {
    fprintf(stderr, "usage: sim <prog.elf> [--no-cosim] [--max-cycles N] [--log] [--quiet] [--perf]\n");
    return 2;
  }

  Platform rtl_plat, iss_plat;
  rtl_plat.echo_console = !args.quiet;
  iss_plat.echo_console = false;
  g_plat = &rtl_plat;
  ElfImage img;
  try {
    img = load_elf(args.elf, rtl_plat);
    load_elf(args.elf, iss_plat);
  } catch (const std::exception& e) { fprintf(stderr, "%s\n", e.what()); return 2; }

  Iss iss(iss_plat);
  iss.reset(img.entry);
  iss.auto_irq = false; // RTL drives interrupt timing

  auto top = std::make_unique<Vtb_top>();
#if VM_TRACE
  std::unique_ptr<VerilatedVcdC> vcd;
  if (args.vcd) {
    Verilated::traceEverOn(true);
    vcd = std::make_unique<VerilatedVcdC>();
    top->trace(vcd.get(), 99);
    vcd->open(args.vcd);
  }
#endif
  if (args.kanata) {
    pv::f = fopen(args.kanata, "w");
    if (pv::f) fprintf(pv::f, "Kanata\t0004\nC=\t0\n");
  }
  top->clk = 0; top->rst = 1; top->irq_mtip = 0;
  for (int i = 0; i < 4; i++) { top->clk = 1; top->eval(); top->clk = 0; top->eval(); }
  top->rst = 0;
  top->eval();

  uint64_t cycle = 0, commits = 0, traps = 0, last_commit = 0;
  int status = 0;
  const char* why = nullptr;
  char msg[512] = {0};

  auto fail = [&](const char* fmt, auto... v) {
    snprintf(msg, sizeof msg, fmt, v...);
    why = "MISMATCH"; status = 1;
  };

  while (!rtl_plat.done && !why) {
    if (cycle >= args.max_cycles) { why = "TIMEOUT"; status = 3; break; }
    if (cycle - last_commit > 5000) { why = "DEADLOCK (no commit for 5000 cycles)"; status = 4; break; }
    top->irq_mtip = rtl_plat.mtip();
    top->clk = 0;
    top->eval();

    for (int s = 0; s < 2 && !why; s++) {
      if (!((top->tr_valid >> s) & 1)) continue;
      const uint32_t pc = lane32(top->tr_pc, s), inst = lane32(top->tr_inst, s);
      const uint32_t wdata = lane32(top->tr_wdata, s);
      const bool rd_en = (top->tr_rd_en >> s) & 1;
      const uint32_t rd = (top->tr_rd >> (5 * s)) & 31;
      const bool st = (top->tr_st >> s) & 1;
      commits++; last_commit = cycle;
      if (args.log) {
        if (rd_en) printf("%8" PRIu64 " C%d %08x %-28s x%-2u=%08x\n", cycle, s, pc, disasm(inst, pc).c_str(), rd, wdata);
        else printf("%8" PRIu64 " C%d %08x %s\n", cycle, s, pc, disasm(inst, pc).c_str());
      }
      if (!args.cosim) continue;
      CommitRec r = iss.step();
      if (r.trap) { fail("cycle %" PRIu64 ": RTL committed %08x but the ISS trapped (cause %u)", cycle, pc, r.cause); break; }
      if (r.pc != pc || r.insn != inst) { fail("cycle %" PRIu64 ": pc/inst RTL %08x %08x  ISS %08x %08x", cycle, pc, inst, r.pc, r.insn); break; }
      if (rd_en != r.rd_wen || (rd_en && rd != r.rd)) {
        fail("cycle %" PRIu64 ": pc %08x %s: rd RTL %s x%u  ISS %s x%u", cycle, pc, disasm(inst, pc).c_str(),
             rd_en ? "writes" : "no", rd, r.rd_wen ? "writes" : "no", r.rd); break;
      }
      if (rd_en) {
        // adopt RTL value for counter CSRs and MMIO reads
        if (r.nondet) iss.x[rd] = wdata;
        else if (wdata != r.rd_val) {
          fail("cycle %" PRIu64 ": pc %08x %s: x%u RTL %08x  ISS %08x", cycle, pc, disasm(inst, pc).c_str(), rd, wdata, r.rd_val);
          break;
        }
      }
      if (st != r.st) { fail("cycle %" PRIu64 ": pc %08x store flag differs", cycle, pc); break; }
      if (st) {
        const uint32_t sa = lane32(top->tr_st_addr, s), sd = lane32(top->tr_st_data, s);
        const uint32_t sb = (top->tr_st_strb >> (4 * s)) & 15;
        uint32_t m = 0;
        for (int b = 0; b < 4; b++) if (sb >> b & 1) m |= 0xFFu << (8 * b);
        if (sa != r.st_addr || sb != r.st_strb || (sd & m) != (r.st_data & m)) {
          fail("cycle %" PRIu64 ": pc %08x store RTL [%08x]=%08x/%x  ISS [%08x]=%08x/%x", cycle, pc,
               sa, sd & m, sb, r.st_addr, r.st_data & m, r.st_strb);
          break;
        }
      }
    }
    if (!why && top->tr_trap) {
      traps++; last_commit = cycle;
      if (args.log)
        printf("%8" PRIu64 " %s cause=%08x epc=%08x tval=%08x\n", cycle, top->tr_irq ? "IRQ " : "TRAP",
               top->tr_cause, top->tr_epc, top->tr_tval);
      if (args.cosim) {
        if (top->tr_irq) {
          if (iss.pc != top->tr_epc) fail("cycle %" PRIu64 ": interrupt epc RTL %08x  ISS pc %08x", cycle, top->tr_epc, iss.pc);
          else iss.take_interrupt(top->tr_cause);
        } else {
          CommitRec r = iss.step();
          if (!r.trap || r.cause != top->tr_cause || r.pc != top->tr_epc || r.tval != top->tr_tval)
            fail("cycle %" PRIu64 ": trap RTL cause %x epc %08x tval %08x  ISS %s cause %x epc %08x tval %08x", cycle,
                 top->tr_cause, top->tr_epc, top->tr_tval, r.trap ? "trap" : "no trap", r.cause, r.pc, r.tval);
        }
      }
    }

    top->clk = 1;
    top->eval();
#if VM_TRACE
    if (vcd) { vcd->dump(2 * cycle); top->clk = 0; top->eval(); vcd->dump(2 * cycle + 1); }
#endif
    cycle++;
    pv::cycle = cycle;
    if (pv::f && cycle >= args.kanata_max) { pv::close_older(~0u); fclose(pv::f); pv::f = nullptr; }
    if (cycle % args.timer_div == 0) rtl_plat.mtime++;
  }

  if (!why) why = rtl_plat.exit_code ? "FAIL" : "PASS";
  if (!why[0] || strcmp(why, "PASS")) status = status ? status : 1;
  printf("%s  %s  cycles=%" PRIu64 " commits=%" PRIu64 " IPC=%.3f traps=%" PRIu64 "%s%s\n", why, args.elf, cycle,
         commits, cycle ? double(commits) / double(cycle) : 0.0, traps, msg[0] ? "\n  " : "", msg);
  if (rtl_plat.done && rtl_plat.exit_code) printf("  exit code %u\n", rtl_plat.exit_code);

  if (args.perf) {
    auto P = [&](int i) { return (uint64_t(top->perf[2 * i + 1]) << 32) | top->perf[2 * i]; };
    const double cyc = double(P(0)), slots = 2.0 * cyc, ret = double(P(1));
    const double br = double(P(2)), mis = double(P(3)), fe = double(P(4)), be = double(P(5));
    const double disp = double(P(6)), rec = double(P(7));
    printf("  perf: cycles %.0f  instret %.0f  IPC %.3f\n", cyc, ret, ret / cyc);
    printf("  perf: branches %.0f  mispredicts %.0f (%.2f%%)  replays %" PRIu64 "  rob-full cycles %" PRIu64 "\n",
           br, mis, br ? 100.0 * mis / br : 0.0, P(8), P(9));
    printf("  top-down: retiring %.1f%%  bad-spec %.1f%%  frontend %.1f%%  backend %.1f%%\n",
           100.0 * ret / slots, 100.0 * (disp - ret + rec) / slots, 100.0 * fe / slots, 100.0 * be / slots);
  }
  if (pv::f) { pv::close_older(~0u); fclose(pv::f); }
  top->final();
#if VM_TRACE
  if (vcd) vcd->close();
#endif
  return status;
}
