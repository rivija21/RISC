// bench.c - three small kernels with CPI and cache statistics (s1, s5)
//   1. bubble sort of 256 words          (branches, loads/stores)
//   2. 16x16 integer matrix multiply     (multiplies; nested loops)
//   3. CRC-32 over 2 KiB                 (shifts, xor, byte loads)
// Each kernel is self-checked.  Build for rv32im (MC, PIPE) or rv32i (SC:
// the compiler then calls software multiply routines from libgcc, which shows
// how much work a hardware multiplier saves).
#include "soc.h"

#define N_SORT 256
#define N_MAT  16
#define N_CRC  2048

static int32_t  arr[N_SORT];
static int32_t  A[N_MAT][N_MAT], B[N_MAT][N_MAT], C[N_MAT][N_MAT];
static uint8_t  buf[N_CRC];

static uint32_t lcg = 12345;
static uint32_t rnd(void) { lcg = lcg * 1103515245u + 12345u; return lcg >> 8; }

typedef struct { uint32_t cyc, ins, ich, icm, dch, dcm, dwb; } snap_t;
static void snap(snap_t *s)
{
    s->cyc = csr_read(mcycle);  s->ins = csr_read(minstret);
    s->ich = IC_HIT; s->icm = IC_MISS; s->dch = DC_HIT; s->dcm = DC_MISS; s->dwb = DC_WB;
}
static void report(const char *name, snap_t *a, snap_t *b)
{
    uint32_t cyc = b->cyc - a->cyc, ins = b->ins - a->ins;
    puts_(name);
    puts_(": cycles="); put_dec(cyc);
    puts_(" instr=");   put_dec(ins);
    puts_(" CPI=");     put_fix2(cyc, ins);
    uint32_t icm = b->icm - a->icm, ich = b->ich - a->ich;
    uint32_t dcm = b->dcm - a->dcm, dch = b->dch - a->dch;
    if (ich + icm + dch + dcm) {                        // only if caches exist
        puts_(" I$miss="); put_dec(icm); puts_("/"); put_dec(ich + icm);
        puts_(" D$miss="); put_dec(dcm); puts_("/"); put_dec(dch + dcm);
        puts_(" wb=");     put_dec(b->dwb - a->dwb);
    }
    putch('\n');
}

static uint32_t crc32(const uint8_t *p, uint32_t n)
{
    uint32_t crc = 0xFFFFFFFFu;
    for (uint32_t i = 0; i < n; i++) {
        crc ^= p[i];
        for (int k = 0; k < 8; k++)
            crc = (crc >> 1) ^ (0xEDB88320u & (0u - (crc & 1u)));
    }
    return ~crc;
}

int main(void)
{
    snap_t s0, s1;
    int errors = 0;

    // ---- 1. bubble sort ----
    for (int i = 0; i < N_SORT; i++) arr[i] = (int32_t)(rnd() & 0xFFFF) - 0x8000;
    snap(&s0);
    for (int i = 0; i < N_SORT - 1; i++)
        for (int j = 0; j < N_SORT - 1 - i; j++)
            if (arr[j] > arr[j + 1]) { int32_t t = arr[j]; arr[j] = arr[j + 1]; arr[j + 1] = t; }
    snap(&s1);
    report("sort  ", &s0, &s1);
    for (int i = 0; i < N_SORT - 1; i++) if (arr[i] > arr[i + 1]) errors++;

    // ---- 2. matrix multiply ----
    for (int i = 0; i < N_MAT; i++)
        for (int j = 0; j < N_MAT; j++) { A[i][j] = (int32_t)(rnd() % 201) - 100; B[i][j] = (int32_t)(rnd() % 201) - 100; }
    snap(&s0);
    for (int i = 0; i < N_MAT; i++)
        for (int j = 0; j < N_MAT; j++) {
            int32_t acc = 0;
            for (int k = 0; k < N_MAT; k++) acc += A[i][k] * B[k][j];
            C[i][j] = acc;
        }
    snap(&s1);
    report("matmul", &s0, &s1);
    // check: sum of C equals (column sums of A) . (row sums of B)
    int32_t sc = 0, chk = 0;
    for (int i = 0; i < N_MAT; i++) for (int j = 0; j < N_MAT; j++) sc += C[i][j];
    for (int k = 0; k < N_MAT; k++) {
        int32_t ca = 0, rb = 0;
        for (int i = 0; i < N_MAT; i++) ca += A[i][k];
        for (int j = 0; j < N_MAT; j++) rb += B[k][j];
        chk += ca * rb;
    }
    if (sc != chk) errors++;

    // ---- 3. CRC-32 ----
    for (int i = 0; i < N_CRC; i++) buf[i] = (uint8_t)i;
    snap(&s0);
    uint32_t crc = crc32(buf, N_CRC);
    snap(&s1);
    report("crc32 ", &s0, &s1);
    puts_("crc32 = 0x"); put_hex(crc); putch('\n');
    if (crc != 0x9f5edd58u) errors++;     // = Python zlib.crc32(bytes(i & 255 for i in range(2048)))

    puts_(errors ? "bench: FAILED\n" : "bench: all results correct\n");
    return errors;
}
