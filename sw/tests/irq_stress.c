// irq_stress.c - precise-interrupt stress test
// A timer interrupt fires every ~PERIOD ticks while the main program runs
// kernels that exercise every hazard: multiply/divide in EX, loads that miss
// the D-cache, taken branches, CSR accesses.  The handler also clobbers all
// caller-saved registers (restored by crt0).  If any interrupt were imprecise
// (an instruction lost, executed twice, or a register corrupted), the
// self-checks below would fail.
#include "soc.h"

#define PERIOD 2500u    // must exceed the handler time on the slowest core, or the
                         // timer re-fires at MRET and main() never progresses (livelock)
static volatile uint32_t ticks;
static uint32_t big[1024];                      // 4 KiB > D-cache size

uint32_t trap_handler(uint32_t mcause, uint32_t mepc, uint32_t mtval)
{
    (void)mtval;
    if (mcause != CAUSE_TIMER) { puts_("bad trap\n"); exit(3); }
    ticks++;
    timer_set(read_mtime() + PERIOD + (ticks & 31)); // vary the phase
    return mepc;
}

static uint32_t isqrt(uint32_t x)               // uses divide in a loop
{
    if (x < 2) return x;
    uint32_t r = x / 2, prev;
    do { prev = r; r = (r + x / r) / 2; } while (r < prev);
    return prev;
}

int main(void)
{
    int errors = 0;
    timer_set(read_mtime() + PERIOD);
    csr_set(mie, MIE_MTIE);
    csr_set(mstatus, MSTATUS_MIE);

    for (int pass = 0; pass < 3; pass++) {
        // 1. multiply / divide identities
        uint32_t s = 0x1234567u + (uint32_t)pass;
        for (int i = 0; i < 300; i++) {
            s = s * 1664525u + 1013904223u;
            uint32_t a = s | 1u, b = (s >> 7) | 1u;
            uint32_t q = a / b, r = a % b;
            if (q * b + r != a || r >= b) errors++;
            int32_t sa = (int32_t)a, sb = (int32_t)(b >> 3) | 1;
            if ((sa / sb) * sb + (sa % sb) != sa) errors++;
            uint64_t p = (uint64_t)a * b;
            if ((uint32_t)p != a * b) errors++;
        }
        // 2. integer square roots
        for (uint32_t v = 1; v < 2000; v += 7) {
            uint32_t r = isqrt(v * v + v);
            if (r != v) errors++;
        }
        // 3. memory: fill / accumulate / verify with D-cache misses
        for (int i = 0; i < 1024; i++) big[i] = (uint32_t)i * 2654435761u;
        uint32_t acc = 0, acc2 = 0;
        for (int i = 1023; i >= 0; i -= 3) acc += big[i];
        for (int i = 1023; i >= 0; i -= 3) acc2 += (uint32_t)i * 2654435761u;
        if (acc != acc2) errors++;
    }
    csr_clear(mstatus, MSTATUS_MIE);
    puts_("irq_stress: interrupts="); put_dec(ticks);
    puts_(" errors="); put_dec((uint32_t)errors); putch('\n');
    return (errors == 0 && ticks > 20) ? 0 : 1;
}
