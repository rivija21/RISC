#define TEST_START \
  .section .text.init, "ax"; \
  .globl _start; \
_start: \
  la t0, trap_vector; \
  csrw mtvec, t0; \
  j main

#define PASS \
  li t0, 1; \
  la t1, tohost; \
  sw t0, 0(t1); \
9: j 9b

#define FAIL(n) \
  li t0, ((n) << 1) | 1; \
  la t1, tohost; \
  sw t0, 0(t1); \
9: j 9b

#define CHECK(reg, val, n) \
  li t6, val; \
  beq reg, t6, 8f; \
  FAIL(n); \
8:

#define TOHOST \
  .section .tohost, "aw"; \
  .align 6; .globl tohost; tohost: .dword 0; \
  .align 6; .globl fromhost; fromhost: .dword 0

#define CLINT_MTIMECMP 0x02004000
#define CLINT_MTIME 0x0200BFF8
