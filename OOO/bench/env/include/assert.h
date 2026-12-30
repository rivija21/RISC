#ifndef BENCH_ASSERT_H
#define BENCH_ASSERT_H
void exit(int code);
#define assert(x) do { if (!(x)) exit(3); } while (0)
#endif
