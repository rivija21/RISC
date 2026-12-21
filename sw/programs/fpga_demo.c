// fpga_demo.c - image placed in the FPGA RAM by default (4 KiB build).
// A timer interrupt increments the 32-bit GPIO port forever.  On a board the
// low bits would drive LEDs; without a board the GPIO pins simply keep the
// whole CPU from being optimised away by Quartus.
#include "soc.h"

#define PERIOD 50000u                     // mtime ticks per GPIO step

uint32_t trap_handler(uint32_t mcause, uint32_t mepc, uint32_t mtval)
{
    (void)mtval;
    if (mcause == CAUSE_TIMER) {
        GPIO = GPIO + 1u;
        timer_set(read_mtime() + PERIOD);
    }
    return mepc;
}

int main(void)
{
    timer_set(read_mtime() + PERIOD);
    csr_set(mie, MIE_MTIE);
    csr_set(mstatus, MSTATUS_MIE);
    for (;;)
        __asm__ volatile ("wfi");          // sleep until the next interrupt
}
