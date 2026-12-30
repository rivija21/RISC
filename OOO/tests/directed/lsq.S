#include "env.h"
TEST_START

  .text
main:
  la s0, data
  li a0, 0x8899aabb
  sw a0, 0(s0)
  lbu a1, 0(s0)
  CHECK(a1, 0xbb, 1)
  lbu a1, 3(s0)
  CHECK(a1, 0x88, 2)
  lh a1, 2(s0)
  CHECK(a1, 0xffff8899, 3)
  lw a1, 0(s0)
  CHECK(a1, 0x8899aabb, 4)
  # partial overlap forces replay
  li a2, 0x11
  sb a2, 1(s0)
  lw a1, 0(s0)
  CHECK(a1, 0x889911bb, 5)
  li a2, 0x22
  sb a2, 4(s0)
  li a2, 0x33
  sb a2, 5(s0)
  lhu a1, 4(s0)
  CHECK(a1, 0x3322, 6)
  # slow div delays store address so load runs ahead
  li s1, 20
1:
  li t0, 8
  li t1, 1
  div t2, t0, t1
  add t3, s0, t2
  sw s1, 0(t3)
  lw a3, 8(s0)
  bne a3, s1, bad
  addi s1, s1, -1
  bnez s1, 1b
  li a4, 1
  sw a4, 12(s0)
  li a4, 2
  sw a4, 12(s0)
  li a4, 3
  sw a4, 12(s0)
  lw a5, 12(s0)
  CHECK(a5, 3, 7)
  PASS
bad: FAIL(9)

  .align 2
trap_vector:
  FAIL(10)

  .data
  .align 4
data: .space 64
TOHOST
