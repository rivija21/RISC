#pragma once
#include <cstdint>
#include <set>
#include <string>
#include <vector>
#include "iss.h"

enum class BpKind { Perfect, Gshare, NotTaken };

struct ModelConfig {
  int width = 2;
  int rob = 32;
  int iq_int = 16, iq_mem = 8, iq_md = 4;
  int lq = 8, sq = 8;
  int alu = 2;
  int mem_ports = 1;
  int max_br = 4;
  int fb = 8;
  int fe_depth = 3;
  // issue-to-wake and issue-to-done latencies
  int lat_alu = 1, done_alu = 3;
  int lat_mul = 4, done_mul = 3;
  int lat_div = 37, done_div = 36;
  int lat_load = 5, done_mem = 4;
  int br_resolve = 3;
  int extra_load_lat = 0;
  BpKind bp = BpKind::Gshare;
  int ghr_bits = 10, btb = 64, ras = 8;
  bool mem_dep_spec = true;
};

struct ModelStats {
  uint64_t insns = 0, cycles = 0;
  uint64_t branches = 0, mispredicts = 0, replays = 0, flushes = 0;
  uint64_t slots = 0, slots_retiring = 0, slots_frontend = 0, slots_badspec = 0, slots_backend = 0;
  double ipc() const { return cycles ? double(insns) / double(cycles) : 0.0; }
};

class OooModel {
 public:
  explicit OooModel(const ModelConfig& c);
  void push(const CommitRec& r);
  ModelStats finish();

 private:
  struct Inflight { uint64_t fetch, dispatch, issue, done, commit; };
  ModelConfig cfg;
  ModelStats st;
  uint64_t n = 0;

  static constexpr int HIST = 4096;
  std::vector<Inflight> h = std::vector<Inflight>(HIST);
  std::vector<uint64_t> load_commit, store_drain, branch_resolve;
  std::multiset<uint64_t> iq_issue[3];
  std::multiset<uint64_t> br_unresolved;

  uint64_t reg_ready[32] = {};

  uint64_t fetch_cycle = 0;
  int fetch_slot = 0;
  bool group_end = false;
  uint64_t redirect_at = 0;
  bool redirected = false;
  uint64_t last_dispatch = 0;
  int disp_used = 0;
  uint64_t last_commit = 0;
  int commit_used = 0;
  bool last_commit_br = false;

  static constexpr int PRING = 1 << 16;
  std::vector<uint64_t> port_cyc = std::vector<uint64_t>(PRING, ~0ull);
  std::vector<uint32_t> port_mask = std::vector<uint32_t>(PRING, 0);
  uint64_t div_free_at = 0;

  struct StoreRec { uint64_t issue, commit; uint32_t addr; uint8_t strb; };
  std::vector<StoreRec> stores;

  std::vector<uint8_t> pht;
  std::vector<uint32_t> btb_tag, btb_tgt;
  std::vector<uint8_t> btb_v, btb_type;
  std::vector<uint32_t> ras;
  int ras_ptr = 0;
  uint32_t ghr = 0;
  struct PendUpd { uint64_t at; uint32_t pc, target, ghr; bool taken, cond; uint8_t type; };
  std::vector<PendUpd> pend;

  bool predict(const CommitRec& r, bool& btb_hit);
  void train(uint64_t now);
  uint64_t take_port(uint64_t from, int first, int count, int occupy);
  void account_dispatch(uint64_t cyc, int cause);
};
