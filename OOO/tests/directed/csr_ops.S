#include "env.h"
TEST_START

  .text
main:
  li a0, 0x12345678
  csrw mscratch, a0
  csrrs a1, mscratch, zero
  CHECK(a1, 0x12345678, 1)
  li a2, 0xF0
  csrrs a1, mscratch, a2
  CHECK(a1, 0x12345678, 2)
  csrr a1, mscratch
  CHECK(a1, 0x123456F8, 3)
  csrrci a1, mscratch, 0x18
  csrr a1, mscratch
  CHECK(a1, 0x123456E0, 4)
  csrrwi a1, mscratch, 7
  CHECK(a1, 0x123456E0, 5)
  csrr a1, mscratch
  CHECK(a1, 7, 6)
  csrr a1, misa
  CHECK(a1, 0x40001100, 7)
  rdcycle s1
  rdinstret s2
  nop
  nop
  rdcycle s3
  rdinstret s4
  bleu s3, s1, bad
  bleu s4, s2, bad
  # new mtvec must apply to the ecall right after
  la t0, handler2
  csrw mtvec, t0
  ecall
  CHECK(s5, 1, 8)
  PASS
bad: FAIL(9)

handler2:
  li s5, 1
  csrr t5, mepc
  addi t5, t5, 4
  csrw mepc, t5
  mret

  .align 2
trap_vector:
  FAIL(10)
TOHOST
