# trap_test.S - self-checking test of CSRs, exceptions, MRET and the timer
#               interrupt (runs on all three cores).
#
# Each check that fails reports its test number through the EXIT register
# (same convention as riscv-tests: (n << 1) | 1).  All pass -> 1.
#
# The trap handler records mcause/mepc/mtval in memory and
#   * for an exception: resumes at mepc + 4 (skips the faulting instruction)
#   * for an interrupt: disables the timer and resumes at mepc

#define EXIT_ADDR 0x10000004
#define MTIMECMP  0x02004000
#define MTIME     0x0200BFF8

#define FAIL_IF_NE(n, a, b)  li gp, n; bne a, b, fail
#define EXPECT_TRAP(n, cause_val, epc_label)   \
        li gp, n;                               \
        lw t0, rec_cause; li t1, cause_val; bne t0, t1, fail; \
        lw t0, rec_epc;   la t1, epc_label; bne t0, t1, fail

        .section .text.init
        .globl _start
_start:
        la      sp, stack_top
        la      t0, handler
        csrw    mtvec, t0

# ---- 1. mtvec read back -----------------------------------------------------
        csrr    t1, mtvec
        FAIL_IF_NE(1, t0, t1)

# ---- 2. mscratch: CSRRW / CSRRS / CSRRC / immediate forms -------------------
        li      t0, 0x12345678
        csrw    mscratch, t0
        csrr    t1, mscratch
        FAIL_IF_NE(2, t0, t1)
        li      t2, 0x0000000F
        csrrs   t3, mscratch, t2        # t3 = old, mscratch |= 0xF
        FAIL_IF_NE(3, t3, t0)
        csrr    t1, mscratch
        li      t0, 0x1234567F
        FAIL_IF_NE(4, t0, t1)
        csrrci  t3, mscratch, 0x7       # clear low 3 bits
        csrr    t1, mscratch
        li      t0, 0x12345678
        FAIL_IF_NE(5, t0, t1)
        csrrwi  t3, mscratch, 21
        csrr    t1, mscratch
        li      t0, 21
        FAIL_IF_NE(6, t0, t1)

# ---- 7. misa says RV32 with the I extension ----------------------------------
        csrr    t0, misa
        srli    t1, t0, 30
        li      t2, 1
        FAIL_IF_NE(7, t1, t2)
        andi    t1, t0, 0x100
        li      t2, 0x100
        FAIL_IF_NE(8, t1, t2)

# ---- 9. minstret counts exactly the retired instructions ---------------------
        csrr    t0, minstret
        nop
        nop
        nop
        nop
        nop
        csrr    t1, minstret
        sub     t1, t1, t0
        li      t2, 6                   # 5 nops + the first csrr
        FAIL_IF_NE(9, t1, t2)

# ---- 10. cycle counter advances, cycle >= instret ------------------------------
        csrr    t0, cycle
        nop
        csrr    t1, cycle
        li      gp, 10
        bleu    t1, t0, fail
        csrr    t0, instret             # read-only alias must be readable
        csrr    t1, mcycle
        li      gp, 11
        bltu    t1, t0, fail

# ---- 12. ECALL: cause 11, mepc = address of ecall ----------------------------
        sw      zero, rec_cause, t0
e_ecall: ecall
        EXPECT_TRAP(12, 11, e_ecall)

# ---- 13. EBREAK: cause 3 -------------------------------------------------------
e_ebreak: ebreak
        EXPECT_TRAP(13, 3, e_ebreak)

# ---- 14. illegal instruction: cause 2, mtval = the instruction ---------------
e_ill:  .word   0xFFFFFFFF
        EXPECT_TRAP(14, 2, e_ill)
        lw      t0, rec_tval
        li      t1, 0xFFFFFFFF
        FAIL_IF_NE(15, t0, t1)

# ---- 16. write to a read-only CSR (cycle) is illegal ---------------------------
e_ro:   csrw    cycle, zero
        EXPECT_TRAP(16, 2, e_ro)

# ---- 17. unknown CSR is illegal -------------------------------------------------
e_unk:  csrr    t0, 0x7C0
        EXPECT_TRAP(17, 2, e_unk)

# ---- 18. misaligned load: cause 4, mtval = address, rd unchanged -------------
        la      s0, data_word
        li      s1, 0xABCD
e_lmis: lw      s1, 2(s0)
        EXPECT_TRAP(18, 4, e_lmis)
        lw      t0, rec_tval
        addi    t1, s0, 2
        FAIL_IF_NE(19, t0, t1)
        li      t0, 0xABCD
        FAIL_IF_NE(20, s1, t0)

# ---- 21. misaligned store: cause 6, memory unchanged ---------------------------
        li      t2, 0x5555
e_smis: sh      t2, 1(s0)
        EXPECT_TRAP(21, 6, e_smis)
        lw      t0, 0(s0)
        li      t1, 0x11223344
        FAIL_IF_NE(22, t0, t1)

# ---- 23. jump to a misaligned target: cause 0, rd not written ----------------
        la      t0, jmp_target
        addi    t0, t0, 2
        li      ra, 0x777
e_jmis: jalr    ra, 0(t0)
        EXPECT_TRAP(23, 0, e_jmis)
        li      t1, 0x777
        FAIL_IF_NE(24, ra, t1)

# ---- 25. taken branch to a misaligned target is impossible in RV32I
#          (offsets are multiples of 2, and targets of 2 mod 4 need the C
#          extension); skip.  Load byte/half at odd addresses must work: ----
        lbu     t0, 1(s0)
        li      t1, 0x33
        FAIL_IF_NE(25, t0, t1)
        lh      t0, 2(s0)
        li      t1, 0x1122
        FAIL_IF_NE(26, t0, t1)

# ---- 27. MRET restores MIE from MPIE ---------------------------------------------
        li      t0, 0x8                 # MIE = 1 (no interrupt source enabled)
        csrs    mstatus, t0
e_ec2:  ecall                           # handler checks MIE = 0, MPIE = 1
        EXPECT_TRAP(27, 11, e_ec2)
        lw      t0, rec_mstatus
        andi    t0, t0, 0x88
        li      t1, 0x80
        FAIL_IF_NE(28, t0, t1)          # in the handler: MPIE = 1, MIE = 0
        csrr    t0, mstatus
        andi    t0, t0, 0x8
        li      t1, 0x8
        FAIL_IF_NE(29, t0, t1)          # after MRET: MIE = 1 again
        csrci   mstatus, 0x8

# ---- 30. machine timer interrupt ---------------------------------------------------
        sw      zero, irq_count, t0
        li      t0, MTIME
        lw      t1, 0(t0)               # mtime (low word)
        addi    t1, t1, 200             # fire in 200 ticks
        li      t0, MTIMECMP
        li      t2, 0
        sw      t2, 4(t0)               # mtimecmp high = 0
        sw      t1, 0(t0)               # mtimecmp low
        li      t0, 0x80                # mie.MTIE
        csrs    mie, t0
        csrsi   mstatus, 0x8            # global enable
        li      t3, 100000              # timeout
wait_irq:
        lw      t0, irq_count
        bnez    t0, got_irq
        addi    t3, t3, -1
        bnez    t3, wait_irq
        li      gp, 30
        j       fail
got_irq:
        csrci   mstatus, 0x8
        li      gp, 31
        lw      t0, rec_cause
        li      t1, 0x80000007
        bne     t0, t1, fail
        wfi                             # legal, executes as a NOP
        fence

# ---- all passed -----------------------------------------------------------------
pass:   li      a0, 1
        li      t0, EXIT_ADDR
        sw      a0, 0(t0)
1:      j       1b

fail:   slli    a0, gp, 1
        ori     a0, a0, 1
        li      t0, EXIT_ADDR
        sw      a0, 0(t0)
2:      j       2b

jmp_target:
        nop
        nop

# ---- trap handler -------------------------------------------------------------------
        .align  2
handler:
        csrw    mscratch, t0            # free one register
        csrr    t0, mcause
        sw      t0, rec_cause, t6
        csrr    t0, mepc
        sw      t0, rec_epc, t6
        csrr    t0, mtval
        sw      t0, rec_tval, t6
        csrr    t0, mstatus
        sw      t0, rec_mstatus, t6
        csrr    t0, mcause
        bltz    t0, h_irq               # bit 31 set -> interrupt
        csrr    t0, mepc                # exception: skip the instruction
        addi    t0, t0, 4
        csrw    mepc, t0
        csrr    t0, mscratch
        mret
h_irq:
        li      t0, MTIMECMP            # silence the timer
        li      t6, -1
        sw      t6, 4(t0)
        sw      t6, 0(t0)
        lw      t0, irq_count
        addi    t0, t0, 1
        sw      t0, irq_count, t6
        csrr    t0, mscratch
        mret

        .data
        .align  4
data_word:   .word 0x11223344
rec_cause:   .word 0
rec_epc:     .word 0
rec_tval:    .word 0
rec_mstatus: .word 0
irq_count:   .word 0
        .align  4
        .space  256
stack_top:
