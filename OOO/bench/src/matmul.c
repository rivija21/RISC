#include <stdint.h>
#include <stdio.h>
void setStats(int);
#define D 24
static int32_t A[D][D], B[D][D], C[D][D];
int main(void) {
  for (int i = 0; i < D; i++)
    for (int j = 0; j < D; j++) { A[i][j] = i + 2 * j - 7; B[i][j] = 3 * i - j + 1; }
  setStats(1);
  for (int i = 0; i < D; i++)
    for (int j = 0; j < D; j++) {
      int32_t acc = 0;
      for (int k = 0; k < D; k++) acc += A[i][k] * B[k][j];
      C[i][j] = acc;
    }
  setStats(0);
  uint32_t chk = 0;
  for (int i = 0; i < D; i++) for (int j = 0; j < D; j++) chk = chk * 31u + (uint32_t)C[i][j];
  printf("matmul chk=%08x\n", chk);
  return chk == 0x8fef4180u ? 0 : 1;
}
