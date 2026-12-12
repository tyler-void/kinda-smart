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


def t975(v):
    """97.5% quantile of Student's t with v degrees of freedom (Simpson + bisection, no SciPy needed)."""
    c = math.gamma((v + 1) / 2) / (math.sqrt(v * math.pi) * math.gamma(v / 2))
    f = lambda x: c * (1 + x * x / v) ** (-(v + 1) / 2)
    def cdf(t, n=2000):
        h = t / n
        return .5 + h / 3 * (f(0) + f(t) + sum((4 if i % 2 else 2) * f(i * h) for i in range(1, n)))
    a, b = 0, 700
    for _ in range(60):
        m = (a + b) / 2
        a, b = (m, b) if cdf(m) < .975 else (a, m)
    return a


def welch(x, y):
    """Difference of means y - x with its 95% Welch interval."""
    (mx, vx), (my, vy) = ((sum(v) / len(v), sum((a - sum(v) / len(v)) ** 2 for a in v) / (len(v) - 1) / len(v)) for v in (x, y))
    h = t975((vx + vy) ** 2 / (vx ** 2 / (len(x) - 1) + vy ** 2 / (len(y) - 1))) * math.sqrt(vx + vy)
    return my - mx, my - mx - h, my - mx + h, mx


hi, lo = max(c[0] for c in cells), min(c[0] for c in cells)
print(f"\nN={hi} -> N={lo}: difference of means with a 95% Welch interval (spec section 23)")
for k in ("tg128", "pp512"):
    for d in sorted({c[1] for c in cells}):
        diff, a, b, base = welch(cells[hi, d, k][0]["samples_ts"], cells[lo, d, k][0]["samples_ts"])
        print(f"{k} d={d:5d}: {diff:+5.1f} tok/s, 95% CI {a:+.1f} to {b:+.1f} ({100*a/base:+.1f}% to {100*b/base:+.1f}%)  "
              f"{'differs from 0' if a * b > 0 else 'not distinguishable from 0'}")
