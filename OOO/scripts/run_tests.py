#!/usr/bin/env python3
import argparse
import concurrent.futures as cf
import glob
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CROSS = os.environ.get("CROSS", "riscv64-unknown-elf-")
ASM_FLAGS = ["-march=rv32im_zicsr_zifencei", "-mabi=ilp32", "-static", "-mcmodel=medany",
             "-nostdlib", "-nostartfiles", "-Wl,--no-warn-rwx-segments",
             "-I" + os.path.join(ROOT, "tests/directed"), "-T" + os.path.join(ROOT, "bench/env/link.ld")]


def collect(kind):
    out = []
    for group, pat in (("isa", "tests/isa/*"), ("directed", "tests/directed/*"), ("bench", "bench/*")):
        if kind and kind != group:
            continue
        files = sorted(glob.glob(os.path.join(ROOT, "build", pat)))
        if not files:
            files = sorted(glob.glob(os.path.join(ROOT, "prebuilt", pat)))
        out += [(group, f) for f in files if os.path.isfile(f) and not f.endswith((".S", ".dump"))]
    return out


def run_one(runner, path, timeout=600):
    exe = os.path.join(ROOT, "build", runner)
    try:
        p = subprocess.run([exe, "--quiet", path], capture_output=True, text=True, timeout=timeout)
        ok = p.returncode == 0
        first = (p.stdout.strip().splitlines() or ["(no output)"])
        return ok, " ".join(first[:3])
    except subprocess.TimeoutExpired:
        return False, "harness timeout"


def random_one(runner, seed, blocks):
    d = os.path.join(ROOT, "build", "tests", "random")
    os.makedirs(d, exist_ok=True)
    src, elf = os.path.join(d, f"r{seed}.S"), os.path.join(d, f"r{seed}")
    gen = [sys.executable, os.path.join(ROOT, "tests/random/randgen.py"), str(seed), "-n", str(blocks)]
    if seed % 2 == 0:
        gen.append("--irq")
    with open(src, "w") as f:
        subprocess.run(gen, stdout=f, check=True)
    c = subprocess.run([CROSS + "gcc"] + ASM_FLAGS + [src, "-o", elf], capture_output=True, text=True)
    if c.returncode != 0:
        return False, "assembler error: " + c.stderr.strip().splitlines()[0]
    ok, msg = run_one(runner, elf)
    # keep failing seeds for debugging
    if ok:
        os.remove(src); os.remove(elf)
    return ok, msg


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--runner", choices=["iss", "sim"], default="sim")
    ap.add_argument("--only", choices=["isa", "directed", "bench"])
    ap.add_argument("--random", type=int, default=0, help="number of random programs")
    ap.add_argument("--seed0", type=int, default=1)
    ap.add_argument("--blocks", type=int, default=400)
    ap.add_argument("-j", type=int, default=os.cpu_count() or 2)
    a = ap.parse_args()

    tests = collect(a.only)
    jobs = {}
    fails = []
    with cf.ThreadPoolExecutor(a.j) as ex:
        for g, t in tests:
            jobs[ex.submit(run_one, a.runner, t)] = (g, os.path.relpath(t, ROOT))
        for s in range(a.seed0, a.seed0 + a.random):
            jobs[ex.submit(random_one, a.runner, s, a.blocks)] = ("random", f"seed {s}")
        counts = {}
        for fut in cf.as_completed(jobs):
            g, name = jobs[fut]
            ok, msg = fut.result()
            c = counts.setdefault(g, [0, 0])
            c[0 if ok else 1] += 1
            if not ok:
                fails.append((g, name, msg))
                print(f"FAIL {g:8s} {name}\n     {msg}", flush=True)
    print()
    print(f"{'group':10s} {'pass':>6s} {'fail':>6s}")
    for g in ("isa", "directed", "bench", "random"):
        if g in counts:
            print(f"{g:10s} {counts[g][0]:6d} {counts[g][1]:6d}")
    print("ALL PASSED" if not fails else f"{len(fails)} FAILED")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
