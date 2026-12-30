#include <stdint.h>
#include <stdio.h>
void setStats(int);
#define N 1024
static int32_t a[N];
int main(void) {
  for (int i = 0; i < N; i++) a[i] = 3 * i + 1;
  uint32_t s = 7; int found = 0;
  setStats(1);
  for (int q = 0; q < 1500; q++) {
    s = s * 1103515245u + 12345u;
    int32_t key = (s >> 8) % (3 * N);
    int lo = 0, hi = N - 1;
    while (lo <= hi) {
      int mid = (lo + hi) >> 1;
      if (a[mid] == key) { found++; break; }
      if (a[mid] < key) lo = mid + 1; else hi = mid - 1;
    }
  }
  setStats(0);
  printf("bsearch found=%d\n", found);
  return found == 487 ? 0 : 1;
}
