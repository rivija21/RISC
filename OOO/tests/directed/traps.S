#include "env.h"
TEST_START

  .text
main:
  li s1, 0
  ecall
  CHECK(s2, 11, 1)
  la s4, 1f
1: ebreak
  CHECK(s2, 3, 2)
  bne s3, s4, fail_tval
  .word 0xffffffff
  CHECK(s2, 2, 3)
  li t6, -1
  bne s3, t6, fail_tval
  la a0, data
  li a1, 7
  lw a2, 1(a0)
  li a1, 99
  CHECK(s2, 4, 4)
  CHECK(a1, 99, 5)
  addi t5, a0, 1
  bne s3, t5, fail_tval
  li a3, 0x55
  sh a3, 3(a0)
  CHECK(s2, 6, 6)
  lw a4, 0(a0)
  li t6, 0x11223344
  bne a4, t6, fail_mem
  la a5, 2f
  addi a5, a5, 2
  jalr ra, 0(a5)
  CHECK(s2, 0, 7)
  bne s3, a5, fail_tval
  # wrong-path illegal must not trap
  li a6, 1
  bnez a6, 3f
  .word 0x00000000
3:
  csrr a7, 0x7c0
  CHECK(s2, 2, 8)
  CHECK(s1, 7, 9)
  PASS
2: nop
   nop
fail_tval: FAIL(20)
fail_mem: FAIL(21)

  .align 2
trap_vector:
  csrr s2, mcause
  csrr s3, mtval
  addi s1, s1, 1
  csrr t5, mepc
  addi t5, t5, 4
  csrw mepc, t5
  mret

  .data
  .align 4
data: .word 0x11223344, 0x55667788
TOHOST
