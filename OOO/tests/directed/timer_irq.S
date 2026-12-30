#include "env.h"
TEST_START

  .text
main:
  li s1, 0
  li t0, CLINT_MTIME
  lw t1, 0(t0)
  addi t1, t1, 150
  li t0, CLINT_MTIMECMP
  sw t1, 0(t0)
  sw zero, 4(t0)
  li t0, 0x80
  csrw mie, t0
  csrsi mstatus, 0x8
  li a0, 0
  li a1, 1
  li a2, 3000
  la a3, buf
loop:
  add a0, a0, a1
  sw a0, 0(a3)
  lw a4, 0(a3)
  bne a4, a0, bad
  addi a1, a1, 1
  ble a1, a2, loop
  csrci mstatus, 0x8
  li t6, 4501500
  bne a0, t6, bad
  li t6, 3
  blt s1, t6, bad
  PASS
bad: FAIL(1)

  .align 2
trap_vector:
  csrr t5, mcause
  bgez t5, bad
  addi s1, s1, 1
  li t5, CLINT_MTIME
  lw t4, 0(t5)
  addi t4, t4, 400
  li t5, CLINT_MTIMECMP
  sw t4, 0(t5)
  mret

  .data
  .align 4
buf: .word 0
TOHOST
