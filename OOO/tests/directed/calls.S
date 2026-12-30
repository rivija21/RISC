#include "env.h"
TEST_START

  .text
main:
  li sp, 0x80400000
  li a0, 14
  call fib
  CHECK(a0, 377, 1)
  li s1, 0
  li s2, 0
2:
  andi t0, s2, 3
  slli t0, t0, 2
  la t1, table
  add t1, t1, t0
  lw t1, 0(t1)
  jalr ra, 0(t1)
  addi s2, s2, 1
  li t2, 40
  blt s2, t2, 2b
  CHECK(s1, 100, 2)
  PASS

# depth 14 exceeds the 8-entry RAS
fib:
  li t0, 2
  blt a0, t0, 1f
  addi sp, sp, -12
  sw ra, 8(sp)
  sw a0, 4(sp)
  addi a0, a0, -1
  call fib
  sw a0, 0(sp)
  lw a0, 4(sp)
  addi a0, a0, -2
  call fib
  lw t1, 0(sp)
  add a0, a0, t1
  lw ra, 8(sp)
  addi sp, sp, 12
1: ret

f1: addi s1, s1, 1
    ret
f2: addi s1, s1, 2
    ret
f3: addi s1, s1, 3
    ret
f4: addi s1, s1, 4
    ret

  .align 2
trap_vector:
  FAIL(10)

  .data
  .align 4
table: .word f1, f2, f3, f4
TOHOST
