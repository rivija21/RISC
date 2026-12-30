#include <stdint.h>
#include <stdio.h>
void setStats(int);
#define N 12000
static uint8_t comp[N];
int main(void) {
  setStats(1);
  int count = 0;
  for (int i = 2; i < N; i++) {
    if (comp[i]) continue;
    count++;
    for (int j = 2 * i; j < N; j += i) comp[j] = 1;
  }
  setStats(0);
  printf("primes below %d: %d\n", N, count);
  return count == 1438 ? 0 : 1;
}
