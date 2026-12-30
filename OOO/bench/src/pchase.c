#include <stdint.h>
#include <stdio.h>
void setStats(int);
#define N 2048
typedef struct node { struct node* next; uint32_t val; } node_t;
static node_t nodes[N];
static uint32_t perm[N];
int main(void) {
  uint32_t s = 12345;
  for (int i = 0; i < N; i++) perm[i] = i;
  for (int i = N - 1; i > 0; i--) {
    s = s * 1103515245u + 12345u;
    uint32_t j = (s >> 8) % (i + 1), t = perm[i]; perm[i] = perm[j]; perm[j] = t;
  }
  for (int i = 0; i < N; i++) { nodes[perm[i]].next = &nodes[perm[(i + 1) % N]]; nodes[i].val = i; }
  setStats(1);
  node_t* p = &nodes[perm[0]];
  uint32_t sum = 0;
  for (int k = 0; k < 4 * N; k++) { sum += p->val; p = p->next; }
  setStats(0);
  printf("pchase sum=%u\n", sum);
  return sum == 4u * (N * (N - 1) / 2) ? 0 : 1;
}
