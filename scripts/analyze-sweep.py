#!/usr/bin/env python3
"""Summarise a sweep run: python3 -I scripts/analyze-sweep.py results/<run>. Read-only.
A sample counts as active when llama-bench used more than one full core since the previous sample."""
import csv, json, math, sys, calendar, time
run = sys.argv[1]
rows = [json.loads(l) for l in open(f"{run}/bench.jsonl")]
for r in rows:
    r["t"] = calendar.timegm(time.strptime(r["test_time"], "%Y-%m-%dT%H:%M:%SZ"))
    r["kind"] = "tg128" if r["n_gen"] else "pp512"
cells = {}
for n in sorted({r["n_cpu_moe"] for r in rows}, reverse=True):
    mine = [r for r in rows if r["n_cpu_moe"] == n]
    s, prev = [], None
    for x in csv.DictReader(open(f"{run}/sample-N{n}.csv")):
        try: x = {k: (v if k == "gpu_timestamp" else float(v)) for k, v in x.items()}
        except (TypeError, ValueError): continue
        x["busy"] = bool(prev) and (x["pid_cpu_ticks"] - prev["pid_cpu_ticks"]) / max(1, x["epoch"] - prev["epoch"]) > 100
        s.append(x); prev = x
    for i, r in enumerate(mine):
        end = mine[i + 1]["t"] if i + 1 < len(mine) else 9e18
        w = [x for x in s if r["t"] <= x["epoch"] < end]
        a = [x for x in w if x["busy"]]
        cells[n, r["n_depth"], r["kind"]] = (r, w, a)
print("N   depth  test   mean ± sd        runs                  VRAM  CPU C   core-avg MHz  max-core MHz  slowest core  GPU C  GPU MHz  busy s")
for (n, d, k), (r, w, a) in cells.items():
    f = lambda key, fn: round(fn(x[key] for x in a)) if a else "-"
    print(f"{n} {d:6d}  {k}  {r['avg_ts']:6.1f} ± {r['stddev_ts']:4.1f}  {' '.join(f'{v:6.1f}' for v in r['samples_ts'])}  "
          f"{round(max(x['vram_mib'] for x in w)):5d}  {f('cpu_pkg_c',min)}-{f('cpu_pkg_c',max)}  {f('cpu_avg_mhz',min)}-{f('cpu_avg_mhz',max)}  "
          f"{f('cpu_max_mhz',min)}-{f('cpu_max_mhz',max)}  {f('cpu_min_mhz',min)}  {f('gpu_temp_c',max)}  {f('gpu_sm_mhz',min)}-{f('gpu_sm_mhz',max)}  {len(a)}")
hi, lo = max(c[0] for c in cells), min(c[0] for c in cells)
print(f"\nN={hi} vs N={lo}: difference against combined sd = sqrt(sd1^2 + sd2^2); last column drops run 1 of each cell")
for k in ("tg128", "pp512"):
    for d in sorted({c[1] for c in cells}):
        x, y = cells[hi, d, k][0], cells[lo, d, k][0]
        diff, sd = y["avg_ts"] - x["avg_ts"], math.hypot(x["stddev_ts"], y["stddev_ts"])
        m = lambda r: sum(r["samples_ts"][1:]) / (len(r["samples_ts"]) - 1)
        print(f"{k} d={d:5d}: {diff:+5.1f} tok/s ({100*diff/x['avg_ts']:+.1f}%)  combined sd {sd:4.1f}  {'LARGER' if abs(diff) > sd else 'not larger'}   runs 2-3: {m(y)-m(x):+.1f} ({100*(m(y)/m(x)-1):+.1f}%)")
