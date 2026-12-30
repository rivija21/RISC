#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>

volatile uint64_t tohost __attribute__((section(".tohost"), aligned(64)));
volatile uint64_t fromhost __attribute__((section(".tohost"), aligned(64)));

#define CONSOLE (*(volatile uint8_t*)0x10000000u)
#define read_csr(r) ({ unsigned long __v; asm volatile("csrr %0, " #r : "=r"(__v)); __v; })

void __attribute__((noreturn)) exit(int code) {
  tohost = ((uint64_t)(uint32_t)code << 1) | 1;
  for (;;) {}
}
void abort(void) { exit(134); }

int putchar(int c) { CONSOLE = (uint8_t)c; return c; }
int puts(const char* s) { while (*s) putchar(*s++); putchar('\n'); return 0; }
void printstr(const char* s) { while (*s) putchar(*s++); }

static void print_num(unsigned long long v, int base, int width, int zero, int neg, int upper) {
  char buf[24]; int n = 0;
  const char* dig = upper ? "0123456789ABCDEF" : "0123456789abcdef";
  do { buf[n++] = dig[v % base]; v /= base; } while (v);
  if (neg) buf[n++] = '-';
  while (n < width) { putchar(zero ? '0' : ' '); width--; }
  while (n) putchar(buf[--n]);
}

int printf(const char* f, ...) {
  va_list ap; va_start(ap, f);
  for (; *f; f++) {
    if (*f != '%') { putchar(*f); continue; }
    f++;
    int zero = 0, width = 0, lng = 0;
    if (*f == '0') { zero = 1; f++; }
    while (*f >= '0' && *f <= '9') width = width * 10 + (*f++ - '0');
    while (*f == 'l') { lng++; f++; }
    switch (*f) {
      case 'd': case 'i': {
        long long v = lng > 1 ? va_arg(ap, long long) : lng ? va_arg(ap, long) : va_arg(ap, int);
        print_num(v < 0 ? -(unsigned long long)v : (unsigned long long)v, 10, width, zero, v < 0, 0);
        break;
      }
      case 'u': print_num(lng > 1 ? va_arg(ap, unsigned long long) : lng ? va_arg(ap, unsigned long) : va_arg(ap, unsigned), 10, width, zero, 0, 0); break;
      case 'x': case 'X': print_num(lng > 1 ? va_arg(ap, unsigned long long) : lng ? va_arg(ap, unsigned long) : va_arg(ap, unsigned), 16, width, zero, 0, *f == 'X'); break;
      case 'p': printstr("0x"); print_num((uintptr_t)va_arg(ap, void*), 16, 8, 1, 0, 0); break;
      case 's': { const char* s = va_arg(ap, const char*); printstr(s ? s : "(null)"); break; }
      case 'c': putchar(va_arg(ap, int)); break;
      case '%': putchar('%'); break;
      default: putchar('%'); putchar(*f);
    }
  }
  va_end(ap);
  return 0;
}

void* memcpy(void* d, const void* s, size_t n) {
  uint8_t* dp = d; const uint8_t* sp = s;
  if ((((uintptr_t)d | (uintptr_t)s | n) & 3) == 0) {
    uint32_t* dw = d; const uint32_t* sw = s;
    for (size_t i = 0; i < n / 4; i++) dw[i] = sw[i];
  } else {
    for (size_t i = 0; i < n; i++) dp[i] = sp[i];
  }
  return d;
}
void* memset(void* d, int c, size_t n) { uint8_t* p = d; while (n--) *p++ = (uint8_t)c; return d; }
int memcmp(const void* a, const void* b, size_t n) {
  const uint8_t *x = a, *y = b;
  for (; n; n--, x++, y++) if (*x != *y) return *x - *y;
  return 0;
}
size_t strlen(const char* s) { size_t n = 0; while (s[n]) n++; return n; }
int strcmp(const char* a, const char* b) { while (*a && *a == *b) { a++; b++; } return (uint8_t)*a - (uint8_t)*b; }
char* strcpy(char* d, const char* s) { char* r = d; while ((*d++ = *s++)) {} return r; }

static unsigned long c0, i0;
void setStats(int enable) {
  unsigned long c = read_csr(mcycle), i = read_csr(minstret);
  if (enable) { c0 = c; i0 = i; return; }
  printf("mcycle = %lu\nminstret = %lu\n", c - c0, i - i0);
}

uintptr_t handle_trap(uintptr_t cause, uintptr_t epc, uintptr_t tval) {
  printf("unexpected trap: mcause=%x mepc=%x mtval=%x\n", cause, epc, tval);
  exit(1337);
}

int main(int argc, char** argv);
void __attribute__((noreturn)) _init(void) { exit(main(0, 0)); }
