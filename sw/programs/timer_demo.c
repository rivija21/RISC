// timer_demo.c - timer interrupts, the mechanism behind OS time slicing (s6)
// The handler runs every PERIOD mtime ticks, counts, drives the GPIO port and
// re-arms the timer.  main() keeps computing in between: it is interrupted
// and resumed transparently.  Also demonstrates ECALL (a "system call").
#include "soc.h"

#define PERIOD 20000u                   // mtime ticks between interrupts
#define TICKS  10u

static volatile uint32_t ticks;
static volatile uint32_t syscalls;

uint32_t trap_handler(uint32_t mcause, uint32_t mepc, uint32_t mtval)
{
    (void)mtval;
    if (mcause == CAUSE_TIMER) {
        ticks++;
        GPIO = ticks;                           // e.g. LEDs on a board
        timer_set(read_mtime() + PERIOD);       // next time slice
        return mepc;                            // resume the interrupted code
    }
    if (mcause == 11u) {                        // ECALL from M-mode
        syscalls++;
        return mepc + 4;                        // continue after the ecall
    }
    puts_("unexpected trap "); put_hex(mcause); putch('\n');
    exit(2);
}

int main(void)
{
    puts_("timer demo: waiting for "); put_dec(TICKS); puts_(" timer interrupts\n");

    timer_set(read_mtime() + PERIOD);
    csr_set(mie, MIE_MTIE);                     // enable the timer interrupt
    csr_set(mstatus, MSTATUS_MIE);              // global interrupt enable

    uint32_t work = 0, last = 0, seen = 0;
    while (ticks < TICKS) {
        work++;                                 // "user" computation
        if (ticks != last) {
            last = ticks;
            seen++;
            puts_("  tick "); put_dec(last); puts_("  work="); put_dec(work); putch('\n');
            __asm__ volatile ("ecall");         // a system call
        }
    }
    csr_clear(mstatus, MSTATUS_MIE);
    puts_("syscalls handled: "); put_dec(syscalls); putch('\n');
    return (syscalls == seen && seen > 0 && GPIO == ticks) ? 0 : 1;
}
