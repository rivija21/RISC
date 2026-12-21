// hello.c - first program: console output and the performance counters (s1)
#include "soc.h"

int main(void)
{
    uint32_t c0 = csr_read(mcycle), i0 = csr_read(minstret);

    puts_("Hello from the rv32_edu core!\n");
    puts_("misa    = 0x"); put_hex(csr_read(misa)); putch('\n');

    // a small loop so the counters have something to measure
    volatile uint32_t sum = 0;
    for (uint32_t k = 1; k <= 100; k++) sum += k;
    puts_("sum 1..100 = "); put_dec(sum); putch('\n');

    uint32_t cyc = csr_read(mcycle) - c0, ins = csr_read(minstret) - i0;
    puts_("cycles  = "); put_dec(cyc); putch('\n');
    puts_("instret = "); put_dec(ins); putch('\n');
    puts_("CPI     = "); put_fix2(cyc, ins); putch('\n');
    return (sum == 5050) ? 0 : 1;
}
