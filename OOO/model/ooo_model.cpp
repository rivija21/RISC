#include "ooo_model.h"
#include <algorithm>

namespace {
enum { IQ_NONE = -1, Q_INT = 0, Q_MEM = 1, Q_MD = 2 };
enum { BT_COND, BT_JUMP, BT_CALL, BT_RET };
inline bool is_link(uint32_t r) { return r == 1 || r == 5; }
}

OooModel::OooModel(const ModelConfig& c) : cfg(c) {
  pht.assign(size_t(1) << cfg.ghr_bits, 1);
  btb_tag.assign(cfg.btb, 0); btb_tgt.assign(cfg.btb, 0);
  btb_v.assign(cfg.btb, 0); btb_type.assign(cfg.btb, 0);
  ras.assign(cfg.ras, 0x80000000u);
  disp_used = cfg.width;
}

uint64_t OooModel::take_port(uint64_t from, int first, int count, int occupy) {
  for (uint64_t c = from;; c++) {
    for (int p = first; p < first + count; p++) {
      bool free = true;
      for (int k = 0; k < occupy && free; k++) {
        size_t s = (c + k) & (PRING - 1);
        if (port_cyc[s] == c + k && (port_mask[s] >> p & 1)) free = false;
      }
      if (!free) continue;
      for (int k = 0; k < occupy; k++) {
        size_t s = (c + k) & (PRING - 1);
        if (port_cyc[s] != c + k) { port_cyc[s] = c + k; port_mask[s] = 0; }
        port_mask[s] |= 1u << p;
      }
      return c;
    }
  }
}

void OooModel::account_dispatch(uint64_t cyc, int cause) {
  if (cyc > last_dispatch) {
    uint64_t empty = uint64_t(cfg.width - disp_used) + uint64_t(cfg.width) * (cyc - last_dispatch - 1);
    if (cause == 1) st.slots_frontend += empty;
    else if (cause == 2) st.slots_badspec += empty;
    else st.slots_backend += empty;
    last_dispatch = cyc;
    disp_used = 0;
  }
  disp_used++;
}

void OooModel::train(uint64_t now) {
  size_t k = 0;
  while (k < pend.size() && pend[k].at < now) {
    const PendUpd& u = pend[k++];
    uint32_t bi = (u.pc >> 2) % uint32_t(cfg.btb);
    if (u.taken) { btb_v[bi] = 1; btb_tag[bi] = u.pc; btb_tgt[bi] = u.target; btb_type[bi] = u.type; }
    if (u.cond) {
      uint8_t& c = pht[((u.pc >> 2) ^ u.ghr) & ((1u << cfg.ghr_bits) - 1)];
      if (u.taken && c < 3) c++;
      if (!u.taken && c > 0) c--;
    }
  }
  pend.erase(pend.begin(), pend.begin() + long(k));
}

bool OooModel::predict(const CommitRec& r, bool& btb_hit) {
  const uint32_t rd = (r.insn >> 7) & 31, rs1 = (r.insn >> 15) & 31;
  const bool cond = r.cls == InsnClass::BRANCH;
  uint8_t type = cond ? BT_COND : is_link(rd) ? BT_CALL
               : (r.cls == InsnClass::JALR && is_link(rs1)) ? BT_RET : BT_JUMP;
  bool mis = false;
  btb_hit = false;
  if (cfg.bp == BpKind::Perfect) { btb_hit = r.taken; return false; }
  if (cfg.bp == BpKind::NotTaken) return r.taken;

  const uint32_t bi = (r.pc >> 2) % uint32_t(cfg.btb);
  const uint32_t ghr_used = ghr & ((1u << cfg.ghr_bits) - 1);
  uint32_t pred = r.pc + 4;
  btb_hit = btb_v[bi] && btb_tag[bi] == r.pc;
  if (btb_hit) {
    if (btb_type[bi] == BT_COND) {
      bool t = pht[((r.pc >> 2) ^ ghr_used) & ((1u << cfg.ghr_bits) - 1)] >= 2;
      pred = t ? btb_tgt[bi] : r.pc + 4;
    } else if (btb_type[bi] == BT_RET) pred = ras[ras_ptr];
    else pred = btb_tgt[bi];
  }
  mis = pred != r.next_pc;
  if (cond && (btb_hit || mis)) ghr = (ghr << 1) | (r.taken ? 1u : 0u);
  if (type == BT_CALL) { ras_ptr = (ras_ptr + 1) % cfg.ras; ras[ras_ptr] = r.pc + 4; }
  else if (type == BT_RET) ras_ptr = (ras_ptr + cfg.ras - 1) % cfg.ras;
  pend.push_back({~0ull, r.pc, r.next_pc, ghr_used, r.taken, cond, type});
  return mis;
}

// functional-first: stamp fetch/dispatch/issue/done/commit cycles in program order
void OooModel::push(const CommitRec& r) {
  const uint64_t i = n++;
  if (r.interrupt) {
    redirect_at = std::max(redirect_at, last_commit + 1); redirected = true; st.flushes++;
    return;
  }
  const bool cti = !r.trap && (r.cls == InsnClass::BRANCH || r.cls == InsnClass::JAL || r.cls == InsnClass::JALR);
  const bool ld = r.cls == InsnClass::LOAD, stx = r.cls == InsnClass::STORE;
  const bool fencei = r.cls == InsnClass::FENCE && ((r.insn >> 12) & 7) == 1;
  const bool flush_after = r.trap || r.cls == InsnClass::CSR || fencei || r.insn == 0x30200073u;
  int q = IQ_NONE;
  if (r.cls == InsnClass::ALU || cti) q = Q_INT;
  else if (ld || stx) q = Q_MEM;
  else if (r.cls == InsnClass::MUL || r.cls == InsnClass::DIV) q = Q_MD;
  if (r.trap && (r.cls == InsnClass::SYSTEM || r.cls == InsnClass::ALU || r.cls == InsnClass::CSR)) q = IQ_NONE;

  uint64_t f = fetch_cycle;
  if (group_end || fetch_slot >= cfg.width) f++;
  if (i >= uint64_t(cfg.fb) && h[(i - cfg.fb) % HIST].dispatch > f + 1) f = h[(i - cfg.fb) % HIST].dispatch - 1;
  bool after_redirect = false;
  if (redirected) { f = std::max(f, redirect_at); after_redirect = true; redirected = false; }
  if (f != fetch_cycle || group_end) fetch_slot = 0;
  fetch_cycle = f; fetch_slot++;
  train(f);
  bool mis = false, hit = false;
  if (cti) { mis = predict(r, hit); st.branches++; }
  group_end = cti && (hit || mis);

  uint64_t d = f + cfg.fe_depth;
  uint64_t d_fe = std::max(d, last_dispatch + ((disp_used >= cfg.width) ? 1 : 0));
  d = d_fe;
  if (i >= uint64_t(cfg.rob)) d = std::max(d, h[(i - cfg.rob) % HIST].commit + 1);
  auto occupancy = [&](std::multiset<uint64_t>& s, size_t cap) {
    while (!s.empty() && *s.begin() < d) s.erase(s.begin());
    while (s.size() >= cap) { d = std::max(d, *s.begin() + 1); s.erase(s.begin());
                              while (!s.empty() && *s.begin() < d) s.erase(s.begin()); }
  };
  if (q == Q_INT) occupancy(iq_issue[0], size_t(cfg.iq_int));
  if (q == Q_MEM) occupancy(iq_issue[1], size_t(cfg.iq_mem));
  if (q == Q_MD) occupancy(iq_issue[2], size_t(cfg.iq_md));
  if (cti) occupancy(br_unresolved, size_t(cfg.max_br));
  if (ld && load_commit.size() >= size_t(cfg.lq)) d = std::max(d, load_commit[load_commit.size() - cfg.lq] + 1);
  if (stx && store_drain.size() >= size_t(cfg.sq)) d = std::max(d, store_drain[store_drain.size() - cfg.sq] + 1);
  account_dispatch(d, d > d_fe ? 3 : (after_redirect ? 2 : 1));

  uint64_t ready = d + 1, iss = d, done = d;
  if (r.uses_rs1 && r.rs1) ready = std::max(ready, reg_ready[r.rs1]);
  if (r.uses_rs2 && r.rs2) ready = std::max(ready, reg_ready[r.rs2]);
  int lat = 0;
  bool replay = false;
  if (q == Q_INT) {
    iss = cti ? take_port(ready, 0, 1, 1) : take_port(ready, 0, cfg.alu, 1);
    lat = cfg.lat_alu; done = iss + cfg.done_alu;
  } else if (q == Q_MD) {
    ready = std::max(ready, div_free_at);
    iss = take_port(ready, cfg.alu, 1, 1);
    if (r.cls == InsnClass::DIV) { lat = cfg.lat_div; done = iss + cfg.done_div; div_free_at = iss + cfg.lat_div - 1; }
    else { lat = cfg.lat_mul; done = iss + cfg.done_mul; }
  } else if (q == Q_MEM) {
    uint64_t want = ready;
    const StoreRec* dep = nullptr;
    if (ld && !r.trap) {
      uint8_t lstrb = 0; const uint32_t sz = (r.insn >> 12) & 3;
      lstrb = uint8_t(((sz == 0) ? 1 : (sz == 1) ? 3 : 15) << (r.ld_addr & 3));
      for (auto it = stores.rbegin(); it != stores.rend(); ++it)
        if (it->addr == (r.ld_addr & ~3u) && (it->strb & lstrb)) { dep = &*it; break; }
      if (dep && dep->commit < want) dep = nullptr;
      if (dep && !cfg.mem_dep_spec) want = std::max(want, dep->issue + 1);
      iss = take_port(want, cfg.alu + 1, cfg.mem_ports, 1);
      if (dep && dep->issue >= iss) replay = true;
      if (dep && dep->issue < iss && (lstrb & ~dep->strb)) replay = true;
    } else iss = take_port(want, cfg.alu + 1, cfg.mem_ports, 1);
    lat = cfg.lat_load + cfg.extra_load_lat; done = iss + cfg.done_mem + (ld ? cfg.extra_load_lat : 0);
  }

  uint64_t c = std::max(done + 1, last_commit);
  if (c == last_commit && (commit_used >= cfg.width || (cti && last_commit_br))) c++;
  if (replay) {
    st.replays++;
    uint64_t f2 = c + 1, d2 = f2 + cfg.fe_depth;
    account_dispatch(d2, 2);
    iss = take_port(d2 + 1, cfg.alu + 1, cfg.mem_ports, 1);
    done = iss + cfg.done_mem + cfg.extra_load_lat;
    c = done + 1;
    fetch_cycle = f2; fetch_slot = 1; group_end = false;
    d = d2;
  }
  if (c != last_commit) { last_commit = c; commit_used = 0; last_commit_br = false; }
  commit_used++;
  last_commit_br = last_commit_br || cti;
  if (r.rd_wen) reg_ready[r.rd] = iss + uint64_t(lat);

  if (cti) {
    const uint64_t res = iss + cfg.br_resolve;
    br_unresolved.insert(res);
    if (!pend.empty() && pend.back().at == ~0ull) pend.back().at = c;
    if (mis) { st.mispredicts++; redirect_at = res + 1; redirected = true; }
  }
  if (q >= 0) iq_issue[q].insert(iss);
  if (flush_after) { redirect_at = std::max(redirect_at, c + 1); redirected = true; st.flushes++; }
  if (ld) { load_commit.push_back(c); if (load_commit.size() > 64) load_commit.erase(load_commit.begin()); }
  if (stx && !r.trap) {
    uint64_t dr = std::max(c + 1, store_drain.empty() ? 0 : store_drain.back() + 1);
    store_drain.push_back(dr);
    if (store_drain.size() > 64) store_drain.erase(store_drain.begin());
    stores.push_back({iss, c, r.st_addr, r.st_strb});
    if (stores.size() > 64) stores.erase(stores.begin());
  }
  h[i % HIST] = {f, d, iss, done, c};
  if (!r.trap) st.insns++;
  st.cycles = c + 1;
}

ModelStats OooModel::finish() {
  ModelStats s = st;
  s.slots = uint64_t(cfg.width) * s.cycles;
  s.slots_retiring = s.insns;
  uint64_t used = s.slots_retiring + s.slots_frontend + s.slots_badspec + s.slots_backend;
  if (s.slots > used) s.slots_backend += s.slots - used;
  return s;
}
