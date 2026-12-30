#!/usr/bin/env python3
import argparse
import random

POOL = [f"x{i}" for i in range(2, 27) if i != 8]
ALU_RR = ["add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and"]
ALU_RI = ["addi", "slti", "sltiu", "xori", "ori", "andi"]
SHIFT_I = ["slli", "srli", "srai"]
MULDIV = ["mul", "mulh", "mulhsu", "mulhu", "div", "divu", "rem", "remu"]
BRANCH = ["beq", "bne", "blt", "bge", "bltu", "bgeu"]
SPECIAL = [0, 1, -1, 0x7FFFFFFF, -0x80000000, 0x80, 0xFFFF]


class Gen:
    def __init__(self, seed, blocks, irq=False):
        self.r = random.Random(seed)
        self.blocks = blocks
        self.irq = irq
        self.lines = []
        self.lab = 0
        self.funcs = 3

    def emit(self, s):
        self.lines.append("  " + s)

    def label(self):
        self.lab += 1
        return f"L{self.lab}"

    def reg(self):
        return self.r.choice(POOL)

    def imm12(self):
        return self.r.randint(-2048, 2047)

    def alu(self):
        k = self.r.random()
        if k < 0.45:
            self.emit(f"{self.r.choice(ALU_RR)} {self.reg()}, {self.reg()}, {self.reg()}")
        elif k < 0.8:
            self.emit(f"{self.r.choice(ALU_RI)} {self.reg()}, {self.reg()}, {self.imm12()}")
        elif k < 0.92:
            self.emit(f"{self.r.choice(SHIFT_I)} {self.reg()}, {self.reg()}, {self.r.randint(0, 31)}")
        elif k < 0.97:
            self.emit(f"lui {self.reg()}, {self.r.randint(0, 0xFFFFF)}")
        else:
            self.emit(f"auipc {self.reg()}, {self.r.randint(0, 0xFF)}")

    def chain(self):
        d = self.reg()
        for _ in range(self.r.randint(2, 6)):
            nd = self.reg()
            self.emit(f"{self.r.choice(ALU_RR)} {nd}, {d}, {self.reg()}")
            d = nd

    def mem(self):
        size = self.r.choice(["b", "h", "w", "w"])
        align = {"b": 1, "h": 2, "w": 4}[size]
        off = self.r.randrange(0, 256, align)
        if self.r.random() < 0.5:
            self.emit(f"s{size} {self.reg()}, {off}(s0)")
        else:
            op = "l" + size + (self.r.choice(["", "u"]) if size != "w" else "")
            self.emit(f"{op} {self.reg()}, {off}(s0)")

    def store_load_pair(self):
        off = self.r.randrange(0, 252, 4)
        ssz, lsz = self.r.choice(["b", "h", "w"]), self.r.choice(["b", "h", "w"])
        so = off + (self.r.randrange(0, 4, {"b": 1, "h": 2, "w": 4}[ssz]))
        lo = off + (self.r.randrange(0, 4, {"b": 1, "h": 2, "w": 4}[lsz]))
        self.emit(f"s{ssz} {self.reg()}, {so}(s0)")
        if self.r.random() < 0.5:
            self.alu()
        op = "l" + lsz + (self.r.choice(["", "u"]) if lsz != "w" else "")
        self.emit(f"{op} {self.reg()}, {lo}(s0)")

    # forces ordering violation / replay
    def late_store(self):
        t, z = self.reg(), self.reg()
        off = self.r.randrange(0, 128, 4)
        slow = self.r.choice(["mul", "div", "divu"])
        self.emit(f"li {z}, 1")
        self.emit(f"li {t}, {off}")
        self.emit(f"{slow} {t}, {t}, {z}")
        self.emit(f"add {t}, {t}, s0")
        self.emit(f"sw {self.reg()}, 0({t})")
        self.emit(f"lw {self.reg()}, {off}(s0)")

    def muldiv(self):
        if self.r.random() < 0.3:
            a = self.reg()
            self.emit(f"li {a}, {self.r.choice(SPECIAL)}")
        self.emit(f"{self.r.choice(MULDIV)} {self.reg()}, {self.reg()}, {self.reg()}")

    def fwd_branch(self):
        l = self.label()
        self.emit(f"{self.r.choice(BRANCH)} {self.reg()}, {self.reg()}, {l}")
        for _ in range(self.r.randint(1, 4)):
            self.alu()
        self.lines.append(f"{l}:")

    def loop(self):
        l = self.label()
        self.emit(f"li s11, {self.r.randint(1, 6)}")
        self.lines.append(f"{l}:")
        for _ in range(self.r.randint(1, 5)):
            self.r.choice([self.alu, self.alu, self.mem, self.fwd_branch])()
        self.emit("addi s11, s11, -1")
        self.emit(f"bnez s11, {l}")

    def call(self):
        self.emit(f"call func{self.r.randrange(self.funcs)}")

    def indirect(self):
        l, t = self.label(), self.reg()
        self.emit(f"la {t}, {l}")
        self.emit(f"jr {t}")
        self.alu()
        self.lines.append(f"{l}:")

    def trap(self):
        k = self.r.randrange(6)
        if k == 0:
            self.emit("ecall")
        elif k == 1:
            self.emit(".word 0xffffffff")
        elif k == 2:
            self.emit(f"lw {self.reg()}, {self.r.randrange(1, 252, 2)}(s0)")
        elif k == 3:
            self.emit(f"sh {self.reg()}, {self.r.randrange(1, 252, 2)}(s0)")
        elif k == 4:
            l, t = self.label(), self.reg()
            self.emit(f"la {t}, {l}")
            self.emit(f"addi {t}, {t}, 2")
            self.emit(f"jalr x0, 0({t})")
            self.lines.append(f"{l}:")
        else:
            self.emit("ebreak")

    def csr(self):
        k = self.r.randrange(4)
        if k == 0:
            self.emit(f"csrw mscratch, {self.reg()}")
        elif k == 1:
            self.emit(f"csrrs {self.reg()}, mscratch, {self.reg()}")
        elif k == 2:
            self.emit(f"csrr {self.reg()}, mcycle")
        else:
            self.emit(f"csrr {self.reg()}, minstret")

    def program(self):
        out = ['#include "env.h"', "TEST_START", "", "  .text", "main:", "  la s0, data"]
        if self.irq:
            out += ["  li t5, CLINT_MTIMECMP", "  sw zero, 4(t5)", f"  li t6, {self.r.randint(20, 200)}",
                    "  sw t6, 0(t5)", "  li t6, 0x80", "  csrw mie, t6", "  csrsi mstatus, 8"]
        self.lines = []
        for r in POOL:
            self.emit(f"li {r}, {self.r.choice(SPECIAL + [self.r.getrandbits(32) - 2**31] * 4)}")
        menu = [(self.alu, 30), (self.chain, 8), (self.mem, 12), (self.store_load_pair, 6),
                (self.late_store, 3), (self.muldiv, 6), (self.fwd_branch, 10), (self.loop, 4),
                (self.call, 3), (self.indirect, 2), (self.trap, 2), (self.csr, 2)]
        fns, weights = zip(*menu)
        for _ in range(self.blocks):
            self.r.choices(fns, weights)[0]()
        out += self.lines
        out += ["  PASS", ""]
        for f in range(self.funcs):
            self.lines = []
            for _ in range(self.r.randint(2, 6)):
                self.alu()
            out += [f"func{f}:"] + self.lines + ["  ret"]
        out += ["", "  .align 2", "trap_vector:", "  csrr t6, mcause", "  bltz t6, 1f",
                "  csrr t6, mepc", "  addi t6, t6, 4", "  csrw mepc, t6", "  mret",
                "1:", "  li t5, CLINT_MTIME", "  lw t6, 0(t5)", f"  addi t6, t6, {self.r.randint(200, 600)}",
                "  li t5, CLINT_MTIMECMP", "  sw t6, 0(t5)", "  mret", "", "  .data", "  .align 4", "data:"]
        out += ["  .word " + ", ".join(hex(self.r.getrandbits(32)) for _ in range(8)) for _ in range(8)]
        out += ["TOHOST", ""]
        return "\n".join(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("seed", type=int)
    ap.add_argument("-n", "--blocks", type=int, default=400)
    ap.add_argument("--irq", action="store_true", help="enable timer interrupts")
    a = ap.parse_args()
    print(Gen(a.seed, a.blocks, a.irq).program())


if __name__ == "__main__":
    main()
