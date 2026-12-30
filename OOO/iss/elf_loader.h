#pragma once
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>
#include "platform.h"

struct ElfImage {
  uint32_t entry = 0;
  std::map<std::string, uint32_t> symbols;
  uint32_t sym(const std::string& n, uint32_t dflt = 0) const {
    auto it = symbols.find(n);
    return it == symbols.end() ? dflt : it->second;
  }
};

namespace elf_detail {
#pragma pack(push, 1)
struct Ehdr { uint8_t ident[16]; uint16_t type, machine; uint32_t version, entry, phoff, shoff, flags;
              uint16_t ehsize, phentsize, phnum, shentsize, shnum, shstrndx; };
struct Phdr { uint32_t type, offset, vaddr, paddr, filesz, memsz, flags, align; };
struct Shdr { uint32_t name, type, flags, addr, offset, size, link, info, addralign, entsize; };
struct Sym { uint32_t name, value, size; uint8_t info, other; uint16_t shndx; };
#pragma pack(pop)
}

inline std::vector<uint8_t> read_file(const std::string& path) {
  FILE* f = fopen(path.c_str(), "rb");
  if (!f) throw std::runtime_error("cannot open " + path);
  std::vector<uint8_t> buf;
  uint8_t tmp[65536];
  size_t n;
  while ((n = fread(tmp, 1, sizeof tmp, f)) > 0) buf.insert(buf.end(), tmp, tmp + n);
  fclose(f);
  return buf;
}

inline ElfImage load_elf(const std::string& path, Platform& plat) {
  using namespace elf_detail;
  std::vector<uint8_t> f = read_file(path);
  if (f.size() < sizeof(Ehdr) || memcmp(f.data(), "\x7f" "ELF", 4) != 0)
    throw std::runtime_error(path + ": not an ELF file");
  Ehdr eh; memcpy(&eh, f.data(), sizeof eh);
  if (eh.ident[4] != 1 || eh.machine != 243)
    throw std::runtime_error(path + ": not a 32-bit RISC-V ELF");
  ElfImage img; img.entry = eh.entry;
  // load PT_LOAD segments into RAM
  for (int i = 0; i < eh.phnum; i++) {
    Phdr ph; memcpy(&ph, &f[eh.phoff + i * eh.phentsize], sizeof ph);
    if (ph.type != 1 || ph.memsz == 0) continue;
    for (uint32_t b = 0; b < ph.memsz; b++) {
      uint32_t a = ph.paddr + b;
      if (!Platform::in_ram(a)) throw std::runtime_error(path + ": segment outside RAM");
      plat.ram[a - Platform::RAM_BASE] = b < ph.filesz ? f[ph.offset + b] : 0;
    }
  }
  for (int i = 0; i < eh.shnum; i++) {
    Shdr sh; memcpy(&sh, &f[eh.shoff + i * eh.shentsize], sizeof sh);
    if (sh.type != 2) continue;
    Shdr str; memcpy(&str, &f[eh.shoff + sh.link * eh.shentsize], sizeof str);
    for (uint32_t o = 0; o + sizeof(Sym) <= sh.size; o += sizeof(Sym)) {
      Sym s; memcpy(&s, &f[sh.offset + o], sizeof s);
      if (s.name) img.symbols[std::string((const char*)&f[str.offset + s.name])] = s.value;
    }
  }
  plat.tohost_addr = img.sym("tohost");
  return img;
}
