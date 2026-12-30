#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include "elf_loader.h"
#include "iss.h"
#include "ooo_model.h"

int main(int argc, char** argv) {
  ModelConfig cfg;
  const char* path = nullptr;
  bool csv = false;
  std::string bpname = "gshare";
  for (int k = 1; k < argc; k++) {
    auto num = [&]() { return (k + 1 < argc) ? atoi(argv[++k]) : 0; };
    if (!strcmp(argv[k], "--width")) cfg.width = num();
    else if (!strcmp(argv[k], "--rob")) cfg.rob = num();
    else if (!strcmp(argv[k], "--iq")) { int v = num(); cfg.iq_int = v; cfg.iq_mem = std::max(1, v / 2); cfg.iq_md = std::max(1, v / 4); }
    else if (!strcmp(argv[k], "--lq")) cfg.lq = num();
    else if (!strcmp(argv[k], "--sq")) cfg.sq = num();
    else if (!strcmp(argv[k], "--alu")) cfg.alu = num();
    else if (!strcmp(argv[k], "--ghr")) cfg.ghr_bits = num();
    else if (!strcmp(argv[k], "--btb")) cfg.btb = num();
    else if (!strcmp(argv[k], "--load-lat")) cfg.extra_load_lat = num();
    else if (!strcmp(argv[k], "--no-memdep-spec")) cfg.mem_dep_spec = false;
    else if (!strcmp(argv[k], "--csv")) csv = true;
    else if (!strcmp(argv[k], "--bp") && k + 1 < argc) {
      bpname = argv[++k];
      cfg.bp = bpname == "perfect" ? BpKind::Perfect : bpname == "nt" ? BpKind::NotTaken : BpKind::Gshare;
    } else path = argv[k];
  }
  if (!path) { fprintf(stderr, "usage: model <prog.elf> [options]\n"); return 2; }
  if (cfg.width > 2 && cfg.max_br < 2 * cfg.width) cfg.max_br = 2 * cfg.width;

  Platform plat;
  plat.echo_console = false;
  ElfImage img;
  try { img = load_elf(path, plat); } catch (const std::exception& e) { fprintf(stderr, "%s\n", e.what()); return 2; }
  Iss iss(plat);
  iss.reset(img.entry);
  OooModel m(cfg);
  uint64_t steps = 0;
  while (!plat.done && steps < 200'000'000) {
    m.push(iss.step());
    plat.mtime++;
    steps++;
  }
  ModelStats s = m.finish();
  const double sl = double(s.slots);
  std::string name = path;
  if (auto p = name.find_last_of('/'); p != std::string::npos) name = name.substr(p + 1);
  if (csv) {
    printf("%s,%d,%d,%d,%s,%d,%llu,%llu,%.4f,%llu,%llu,%.4f,%.4f,%.4f,%.4f\n", name.c_str(), cfg.width, cfg.rob,
           cfg.iq_int, bpname.c_str(), cfg.extra_load_lat, (unsigned long long)s.insns, (unsigned long long)s.cycles,
           s.ipc(), (unsigned long long)s.mispredicts, (unsigned long long)s.replays, s.slots_retiring / sl,
           s.slots_badspec / sl, s.slots_frontend / sl, s.slots_backend / sl);
  } else {
    printf("%s: insns %llu  cycles %llu  IPC %.3f\n", name.c_str(), (unsigned long long)s.insns,
           (unsigned long long)s.cycles, s.ipc());
    printf("  branches %llu  mispredicts %llu (%.2f%%)  replays %llu  flushes %llu\n",
           (unsigned long long)s.branches, (unsigned long long)s.mispredicts,
           s.branches ? 100.0 * double(s.mispredicts) / double(s.branches) : 0.0,
           (unsigned long long)s.replays, (unsigned long long)s.flushes);
    printf("  top-down: retiring %.1f%%  bad-spec %.1f%%  frontend %.1f%%  backend %.1f%%\n",
           100 * s.slots_retiring / sl, 100 * s.slots_badspec / sl, 100 * s.slots_frontend / sl,
           100 * s.slots_backend / sl);
  }
  return plat.exit_code ? 1 : 0;
}
