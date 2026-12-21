// riscv_test.h - minimal bare-metal test environment for the official
// riscv-tests (isa/rv32ui, isa/rv32um) on the rv32_edu SoCs.
// PASS/FAIL are reported through the EXIT register at 0x1000_0004:
//   1 = pass, (TESTNUM << 1) | 1 = fail in test case TESTNUM.
#ifndef _ENV_RV32_EDU_H
#define _ENV_RV32_EDU_H

#define RVTEST_RV32U .macro init; .endm
#define RVTEST_RV64U RVTEST_RV32U
#define RVTEST_RV32M .macro init; .endm
#define RVTEST_RV64M RVTEST_RV32M

#define TESTNUM gp

#define RVTEST_CODE_BEGIN        \
        .section .text.init;     \
        .align  2;               \
        .globl _start;           \
_start:                          \
        la   t0, trap_vector;    \
        csrw mtvec, t0;          \
        li   TESTNUM, 0;         \
        j    test_start;         \
        .align 2;                \
trap_vector:                     \
        /* unexpected trap: fail with code 1000 + mcause */ \
        csrr a0, mcause;         \
        addi a0, a0, 1000;       \
        slli a0, a0, 1;          \
        ori  a0, a0, 1;          \
        li   t0, 0x10000004;     \
        sw   a0, 0(t0);          \
1:      j 1b;                    \
test_start:                      \
        init;

#define RVTEST_CODE_END          \
        unimp

#define RVTEST_PASS              \
        fence;                   \
        li   a0, 1;              \
        li   t0, 0x10000004;     \
        sw   a0, 0(t0);          \
1:      j 1b;

#define RVTEST_FAIL              \
        fence;                   \
        slli a0, TESTNUM, 1;     \
        ori  a0, a0, 1;          \
        li   t0, 0x10000004;     \
        sw   a0, 0(t0);          \
1:      j 1b;

#define EXTRA_DATA
#define RVTEST_DATA_BEGIN EXTRA_DATA .align 4; .global begin_signature; begin_signature:
#define RVTEST_DATA_END   .align 4; .global end_signature; end_signature:

#endif
