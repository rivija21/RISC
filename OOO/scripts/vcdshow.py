#!/usr/bin/env python3
import sys
from vcdvcd import VCDVCD

def main():
    if len(sys.argv) < 5:
        print("usage: vcdshow.py wave.vcd FROM TO sig1 sig2 ...")
        sys.exit(2)
    path, c0, c1, pats = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4:]
    v = VCDVCD(path, store_tvs=True)
    sigs = []
    for p in pats:
        hits = sorted((n for n in v.signals if p in n), key=len)
        if not hits: print(f"no signal matches {p}"); sys.exit(1)
        sigs.append(hits[0])
    short = [s.split('.')[-1] for s in sigs]
    print("cycle  " + "  ".join(f"{n:>12}" for n in short))
    for c in range(c0, c1 + 1):
        row = []
        for s in sigs:
            val = v[s][2 * c] # value after rising edge
            try: row.append(f"{int(val, 2):>12x}")
            except ValueError: row.append(f"{val:>12}")
        print(f"{c:5d}  " + "  ".join(row))

if __name__ == "__main__":
    main()
