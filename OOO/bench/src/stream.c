#include <stdint.h>
#include <stdio.h>
void setStats(int);
#define N 2048
static int32_t a[N], b[N], c[N];
int main(void) {
  for (int i = 0; i < N; i++) { b[i] = i; c[i] = N - i; }
  setStats(1);
  for (int r = 0; r < 4; r++)
    for (int i = 0; i < N; i++) a[i] = b[i] + 3 * c[i] + r;
  setStats(0);
  int64_t sum = 0;
  for (int i = 0; i < N; i++) sum += a[i];
  printf("stream sum=%ld\n", (long)sum);
  return sum == (int64_t)N * (N - 1) / 2 + 3LL * N * (N + 1) / 2 + 3LL * N ? 0 : 1;
}
