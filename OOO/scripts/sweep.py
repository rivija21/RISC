#!/usr/bin/env python3
import argparse
import concurrent.futures as cf
import csv
import glob
import math
import os
import subprocess

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODEL = os.path.join(ROOT, "build", "model")
FIELDS = ["bench", "width", "rob", "iq", "bp", "load_lat", "insns", "cycles", "ipc", "mispredicts",
          "replays", "retiring", "badspec", "frontend", "backend"]


def run(elf, width, rob, bp, load_lat):
    # scale queues with ROB size
    q = max(4, rob // 2)
    lsq = max(4, rob // 4)
    cmd = [MODEL, elf, "--csv", "--width", str(width), "--rob", str(rob), "--iq", str(q), "--lq", str(lsq),
           "--sq", str(lsq), "--alu", str(max(2, width)), "--bp", bp, "--load-lat", str(load_lat)]
    out = subprocess.run(cmd, capture_output=True, text=True).stdout.strip()
    return dict(zip(FIELDS, out.split(",")))


def geomean(xs):
    return math.exp(sum(math.log(x) for x in xs) / len(xs))


def table(rows, key_row, key_col, title):
    rk = sorted({r[key_row] for r in rows}, key=lambda v: (len(v), v))
    ck = sorted({r[key_col] for r in rows}, key=lambda v: int(v))
    print(f"\n{title}  (geomean IPC over benchmarks)")
    print(f"{key_row:>14s} " + " ".join(f"{key_col}={c:>4s}" for c in ck))
    for k in rk:
        cells = []
        for c in ck:
            xs = [float(r["ipc"]) for r in rows if r[key_row] == k and r[key_col] == c]
            cells.append(f"{geomean(xs):9.3f}" if xs else " " * 9)
        print(f"{k:>14s} " + " ".join(cells))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bench", default="")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    a = ap.parse_args()
    benches = sorted(glob.glob(os.path.join(ROOT, "build", "bench", "*"))) or \
              sorted(glob.glob(os.path.join(ROOT, "prebuilt", "bench", "*")))
    if a.bench:
        keep = set(a.bench.split(","))
        benches = [b for b in benches if os.path.basename(b) in keep]
    outdir = os.path.join(ROOT, "build", "sweep")
    os.makedirs(outdir, exist_ok=True)

    jobs = []
    for b in benches:
        for w in (1, 2, 4):
            for rob in (8, 16, 32, 64, 128, 256):
                for bp in ("gshare", "perfect"):
                    jobs.append(("window", (b, w, rob, bp, 0)))
        for lat in (0, 10, 40):
            for rob in (16, 32, 64, 128, 256):
                jobs.append(("latency", (b, 2, rob, "gshare", lat)))
    res = {"window": [], "latency": []}
    with cf.ThreadPoolExecutor(a.j) as ex:
        futs = {ex.submit(run, *args): kind for kind, args in jobs}
        for f in cf.as_completed(futs):
            res[futs[f]].append(f.result())
    for kind, rows in res.items():
        with open(os.path.join(outdir, f"{kind}.csv"), "w", newline="") as fh:
            w = csv.DictWriter(fh, fieldnames=FIELDS)
            w.writeheader()
            w.writerows(sorted(rows, key=lambda r: (r["bench"], int(r["width"]), int(r["rob"]), r["bp"], int(r["load_lat"]))))

    for bp in ("gshare", "perfect"):
        rows = [dict(r, cfg=f"w{r['width']}-{bp}") for r in res["window"] if r["bp"] == bp]
        table(rows, "cfg", "rob", f"IPC vs ROB size, {bp} prediction")
    rows = [dict(r, cfg=f"+{r['load_lat']} cyc") for r in res["latency"]]
    table(rows, "cfg", "rob", "IPC vs ROB size, width 2, extra load latency")
    print(f"\nCSV written to {outdir}")


if __name__ == "__main__":
    main()
