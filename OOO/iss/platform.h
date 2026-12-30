#pragma once
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

struct Platform {
  static constexpr uint32_t RAM_BASE = 0x80000000u;
  static constexpr uint32_t RAM_SIZE = 4u << 20;
  static constexpr uint32_t CLINT_BASE = 0x02000000u;
  static constexpr uint32_t CLINT_SIZE = 0x00010000u;
  static constexpr uint32_t MTIMECMP = 0x02004000u;
  static constexpr uint32_t MTIME = 0x0200BFF8u;
  static constexpr uint32_t CONSOLE = 0x10000000u;

  std::vector<uint8_t> ram = std::vector<uint8_t>(RAM_SIZE, 0);
  uint64_t mtime = 0;
  uint64_t mtimecmp = ~0ull;
  uint32_t tohost_addr = 0;
  bool done = false;
  uint32_t exit_code = 0;
  bool echo_console = true;
  std::string console;

  static bool in_ram(uint32_t a) { return a - RAM_BASE < RAM_SIZE; }
  static bool is_mmio(uint32_t a) {
    return (a - CLINT_BASE < CLINT_SIZE) || ((a & ~0xFFFu) == CONSOLE);
  }
  bool mtip() const { return mtime >= mtimecmp; }

  uint32_t read32(uint32_t addr) const {
    addr &= ~3u;
    if (in_ram(addr)) {
      const uint8_t* p = &ram[addr - RAM_BASE];
      return p[0] | (p[1] << 8) | (p[2] << 16) | (uint32_t(p[3]) << 24);
    }
    if (addr == MTIME) return uint32_t(mtime);
    if (addr == MTIME + 4) return uint32_t(mtime >> 32);
    if (addr == MTIMECMP) return uint32_t(mtimecmp);
    if (addr == MTIMECMP + 4) return uint32_t(mtimecmp >> 32);
    return 0;
  }

  void write32(uint32_t addr, uint32_t data, uint8_t strb) {
    addr &= ~3u;
    if (in_ram(addr)) {
      uint8_t* p = &ram[addr - RAM_BASE];
      for (int i = 0; i < 4; i++)
        if (strb >> i & 1) p[i] = uint8_t(data >> (8 * i));
      // non-zero write to tohost ends simulation
      if (tohost_addr && addr == tohost_addr && data != 0 && !done) {
        done = true;
        exit_code = (data & 1) ? (data >> 1) : 0xFFFFu;
      }
      return;
    }
    auto merge = [&](uint64_t& reg, int hi) {
      uint32_t cur = hi ? uint32_t(reg >> 32) : uint32_t(reg);
      for (int i = 0; i < 4; i++)
        if (strb >> i & 1) cur = (cur & ~(0xFFu << 8 * i)) | (data & (0xFFu << 8 * i));
      reg = hi ? ((reg & 0xFFFFFFFFull) | (uint64_t(cur) << 32))
               : ((reg & ~0xFFFFFFFFull) | cur);
    };
    if (addr == MTIME) { merge(mtime, 0); return; }
    if (addr == MTIME + 4) { merge(mtime, 1); return; }
    if (addr == MTIMECMP) { merge(mtimecmp, 0); return; }
    if (addr == MTIMECMP + 4) { merge(mtimecmp, 1); return; }
    if (addr == CONSOLE) {
      for (int i = 0; i < 4; i++)
        if (strb >> i & 1) {
          char c = char(data >> (8 * i));
          console.push_back(c);
          if (echo_console) { fputc(c, stdout); fflush(stdout); }
        }
    }
  }
};
