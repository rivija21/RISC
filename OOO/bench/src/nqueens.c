#include <stdint.h>
#include <stdio.h>
void setStats(int);
static int solve(int n, int row, uint32_t cols, uint32_t d1, uint32_t d2) {
  if (row == n) return 1;
  int cnt = 0;
  uint32_t avail = ~(cols | d1 | d2) & ((1u << n) - 1);
  while (avail) {
    uint32_t bit = avail & -avail;
    avail ^= bit;
    cnt += solve(n, row + 1, cols | bit, (d1 | bit) << 1, (d2 | bit) >> 1);
  }
  return cnt;
}
int main(void) {
  setStats(1);
  int r = solve(7, 0, 0, 0, 0);
  setStats(0);
  printf("7-queens solutions: %d\n", r);
  return r == 40 ? 0 : 1;
}
