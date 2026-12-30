#include <cstdio>
#include <cstdlib>
#include <cstring>
#include "elf_loader.h"
#include "iss.h"

int main(int argc, char** argv) {
  const char* path = nullptr;
  bool trace = false, quiet = false;
  uint64_t max_insns = 50'000'000;
  for (int k = 1; k < argc; k++) {
    if (!strcmp(argv[k], "--trace")) trace = true;
    else if (!strcmp(argv[k], "--quiet")) quiet = true;
    else if (!strcmp(argv[k], "--max-insns") && k + 1 < argc) max_insns = strtoull(argv[++k], nullptr, 0);
    else path = argv[k];
  }
  if (!path) { fprintf(stderr, "usage: iss <prog.elf> [--trace] [--max-insns N] [--quiet]\n"); return 2; }

  Platform plat;
  plat.echo_console = !quiet;
  ElfImage img;
  try { img = load_elf(path, plat); } catch (const std::exception& e) { fprintf(stderr, "%s\n", e.what()); return 2; }
  Iss iss(plat);
  iss.reset(img.entry);

  uint64_t n = 0;
  while (!plat.done && n < max_insns) {
    CommitRec r = iss.step();
    plat.mtime++;
    n++;
    if (trace) {
      if (r.trap)
        printf("%10llu  %08x  %-28s  trap cause=0x%x tval=0x%08x\n", (unsigned long long)n, r.pc,
               disasm(r.insn, r.pc).c_str(), r.cause, r.tval);
      else if (r.rd_wen)
        printf("%10llu  %08x  %-28s  x%-2u <- 0x%08x\n", (unsigned long long)n, r.pc, disasm(r.insn, r.pc).c_str(), r.rd, r.rd_val);
      else if (r.st)
        printf("%10llu  %08x  %-28s  mem[0x%08x] <- 0x%08x/%x\n", (unsigned long long)n, r.pc,
               disasm(r.insn, r.pc).c_str(), r.st_addr, r.st_data, r.st_strb);
      else
        printf("%10llu  %08x  %s\n", (unsigned long long)n, r.pc, disasm(r.insn, r.pc).c_str());
    }
  }
  if (!plat.done) { printf("TIMEOUT after %llu instructions\n", (unsigned long long)n); return 3; }
  if (!quiet || plat.exit_code)
    printf("%s  %s  (%llu instructions, exit code %u)\n", plat.exit_code ? "FAIL" : "PASS", path,
           (unsigned long long)n, plat.exit_code);
  return plat.exit_code ? 1 : 0;
}
