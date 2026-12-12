#!/usr/bin/env python3
"""Summarise a sweep run: python3 -I scripts/analyze-sweep.py results/<run>. Read-only.

A block is one llama-bench call. With 5 or more runs per cell, run 1 is shown as "first call" and left out of
every mean (spec §23). A sample counts as active when llama-bench used more than one full core.
"""
import calendar, csv, glob, json, math, os, re, statistics as st, sys, time
run, LIMIT = sys.argv[1], 5025


def rows(path):
    out = [json.loads(l) for l in open(path)]
    for r in out:
        r["t"] = calendar.timegm(time.strptime(r["test_time"], "%Y-%m-%dT%H:%M:%SZ"))
        r["kind"] = "tg128" if r["n_gen"] else "pp512"
    return out


def samples(path):
    out, prev = [], None
    for x in csv.DictReader(open(path)):
        try: x = {k: (v if k == "gpu_timestamp" else float(v)) for k, v in x.items()}
        except (TypeError, ValueError): continue
        x["busy"] = bool(prev) and (x["pid_cpu_ticks"] - prev["pid_cpu_ticks"]) / max(1, x["epoch"] - prev["epoch"]) > 100
        out.append(x); prev = x
    return out


# (block name, N, rows, samples), in the order they ran. The second form is S-4's layout: one file, one block per N.
blocks = [(m[1], int(m[2]), rows(f), samples(f"{run}/sample-{m[1]}.csv")) for f in glob.glob(f"{run}/bench-*-N*.jsonl")
          for m in [re.search(r"bench-(\d+-N(\d+))\.jsonl$", f)]]
blocks.sort(key=lambda b: int(b[0].split("-")[0]))
if not blocks:
    allrows = rows(f"{run}/bench.jsonl")
    for n in dict.fromkeys(r["n_cpu_moe"] for r in allrows):
        blocks.append((f"N{n}", n, [r for r in allrows if r["n_cpu_moe"] == n], samples(f"{run}/sample-N{n}.csv")))

cells = {}   # (N, depth, kind) -> [(block, runs used)]
print("block   depth  test   first  mean ± sd (runs used)  all runs                                 VRAM  CPU C  core-avg MHz  GPU %  GPU C  throttle ms  total s")
for name, n, rs, s in blocks:
    for i, r in enumerate(rs):
        end = rs[i + 1]["t"] if i + 1 < len(rs) else s[-1]["epoch"] + 1
        w = [x for x in s if r["t"] <= x["epoch"] < end]; a = [x for x in w if x["busy"]]
        v = r["samples_ts"]; drop = len(v) >= 5; used = v[1:] if drop else v
        cells.setdefault((n, r["n_depth"], r["kind"]), []).append((name, used))
        med = lambda k: f"{st.median(x[k] for x in a):.0f}" if a and k in a[0] else "-"
        thr = f"{w[-1]['cpu_throttle_ms'] - w[0]['cpu_throttle_ms']:.0f}" if w and "cpu_throttle_ms" in w[0] else "-"
        vram = max((x["vram_mib"] for x in w), default=0)
        print(f"{name:6s} {r['n_depth']:6d}  {r['kind']}  {f'{v[0]:5.1f}' if drop else '    -'}  {st.mean(used):6.1f} ± {st.stdev(used):4.1f} ({len(used)})      "
              f"{' '.join(f'{x:6.1f}' for x in v):40s} {vram:5.0f}  {max((x['cpu_pkg_c'] for x in w), default=0):5.0f}  {med('cpu_avg_mhz'):>12s}  {med('gpu_util_pct'):>5s}  "
              f"{max((x['gpu_temp_c'] for x in w), default=0):5.0f}  {thr:>11s}  {end - r['t']:7.0f}{f'  OVER {LIMIT} MiB' if vram > LIMIT else ''}")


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
    vx, vy = st.variance(x) / len(x), st.variance(y) / len(y)
    h = t975((vx + vy) ** 2 / (vx ** 2 / (len(x) - 1) + vy ** 2 / (len(y) - 1))) * math.sqrt(vx + vy)
    d = st.mean(y) - st.mean(x)
    return d, d - h, d + h, st.mean(x)


ns = sorted({c[0] for c in cells}, reverse=True)
if len(ns) > 1:
    hi, lo = ns[0], ns[-1]
    print(f"\nN={hi} -> N={lo}: difference of means, 95% Welch interval (spec §23). \"Between blocks\" is the smallest and largest")
    print("difference between single blocks: if it is much wider than the interval, the blocks disagree and the interval is too narrow.")
    for k in ("tg128", "pp512"):
        for d in sorted({c[1] for c in cells}):
            x, y = cells.get((hi, d, k)), cells.get((lo, d, k))
            if not x or not y: continue
            diff, a, b, base = welch([v for _, u in x for v in u], [v for _, u in y for v in u])
            pairs = [st.mean(v) - st.mean(u) for _, u in x for _, v in y]
            print(f"{k} d={d:5d}: {diff:+5.1f} tok/s, 95% CI {a:+.1f} to {b:+.1f} ({100*a/base:+.1f}% to {100*b/base:+.1f}%)  "
                  f"{'differs from 0' if a * b > 0 else 'not distinguishable from 0'}" + (f"; between blocks {min(pairs):+.1f} to {max(pairs):+.1f}" if len(pairs) > 1 else ""))
