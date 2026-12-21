// memtest.c - data-cache stress test (s5)
// Works on an 8 KiB region (8x the 1 KiB D-cache) so that lines are evicted
// and dirty lines are written back.  Mixes byte, halfword and word stores,
// then reads everything back with different access sizes.  Also walks with a
// stride equal to the cache "way size" so every access maps to the same set
// (conflict misses + LRU replacement).
#include "soc.h"

#define REGION_WORDS 2048                  // 8 KiB
static uint32_t region[REGION_WORDS];

static uint32_t pattern(uint32_t i) { return (i * 0x9E3779B1u) ^ (i << 7) ^ 0xA5A5A5A5u; }

int main(void)
{
    int errors = 0;
    uint32_t m0 = DC_MISS, w0 = DC_WB;

    // 1. word writes, forward
    for (uint32_t i = 0; i < REGION_WORDS; i++) region[i] = pattern(i);
    // 2. overwrite every 3rd word with halfword stores, backward
    volatile uint16_t *h = (volatile uint16_t *)region;
    for (int i = REGION_WORDS - 1; i >= 0; i -= 3) {
        uint32_t v = ~pattern((uint32_t)i);
        h[2 * i]     = (uint16_t)v;
        h[2 * i + 1] = (uint16_t)(v >> 16);
    }
    // 3. overwrite every 5th word with byte stores
    volatile uint8_t *b = (volatile uint8_t *)region;
    for (uint32_t i = 0; i < REGION_WORDS; i += 5) {
        uint32_t v = pattern(i) + 0x01010101u;
        for (int k = 0; k < 4; k++) b[4 * i + k] = (uint8_t)(v >> (8 * k));
    }
    // 4. verify with word reads
    for (uint32_t i = 0; i < REGION_WORDS; i++) {
        uint32_t exp = pattern(i);
        if (i % 3 == (uint32_t)(REGION_WORDS - 1) % 3) exp = ~pattern(i);
        if (i % 5 == 0) exp = pattern(i) + 0x01010101u;
        if (region[i] != exp) errors++;
    }
    // 5. same-set stride walk: 512-byte stride = SETS * LINE_BYTES of the D$
    for (int rep = 0; rep < 4; rep++)
        for (uint32_t i = 0; i < REGION_WORDS; i += 128) region[i] += 1;
    for (uint32_t i = 0; i < REGION_WORDS; i += 128) {
        uint32_t exp = pattern(i);
        if (i % 3 == (uint32_t)(REGION_WORDS - 1) % 3) exp = ~pattern(i);
        if (i % 5 == 0) exp = pattern(i) + 0x01010101u;
        if (region[i] != exp + 4) errors++;
    }
    // 6. signed/unsigned sub-word loads
    region[0] = 0x80FF7F01u;
    volatile int8_t   *sb = (volatile int8_t *)region;
    volatile int16_t  *sh = (volatile int16_t *)region;
    if (sb[0] != 1 || sb[1] != 127 || sb[2] != -1 || sb[3] != -128) errors++;
    if (b[3] != 0x80 || sh[1] != (int16_t)0x80FF || h[0] != 0x7F01) errors++;

    puts_("memtest: errors="); put_dec((uint32_t)errors);
    puts_(" D$ misses="); put_dec(DC_MISS - m0);
    puts_(" writebacks="); put_dec(DC_WB - w0); putch('\n');
    return errors;
}
