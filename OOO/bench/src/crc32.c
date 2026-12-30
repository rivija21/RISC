#include <stdint.h>
#include <stdio.h>
void setStats(int);
static uint8_t buf[1024];
int main(void) {
  uint32_t s = 1;
  for (int i = 0; i < 1024; i++) { s = s * 1664525u + 1013904223u; buf[i] = s >> 24; }
  setStats(1);
  uint32_t crc = 0xFFFFFFFFu;
  for (int i = 0; i < 1024; i++) {
    crc ^= buf[i];
    for (int b = 0; b < 8; b++)
      crc = (crc & 1) ? (crc >> 1) ^ 0xEDB88320u : crc >> 1;
  }
  crc = ~crc;
  setStats(0);
  printf("crc32=%08x\n", crc);
  return crc == 0x9095e70cu ? 0 : 1;
}
