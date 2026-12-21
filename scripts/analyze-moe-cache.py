#!/usr/bin/env python3
"""Summarise an MoE cache test: python3 -I scripts/analyze-moe-cache.py results/<run> [reference setting]. Read-only.

The first request of each kind is left out of every mean (it fills the cache with that kind's experts).
Arms are compared prompt by prompt with the arms of the reference setting, as a mean with a 95% t interval over prompts.
"""
import json, math, re, statistics as st, sys
run = sys.argv[1]; rows = [json.loads(l) for l in open(f"{run}/requests.jsonl")]
T975 = {1: 12.71, 2: 4.30, 3: 3.18, 4: 2.78, 5: 2.57, 6: 2.45, 7: 2.36, 8: 2.31, 9: 2.26, 10: 2.23, 11: 2.20, 12: 2.18, 13: 2.16, 14: 2.14}
arms = list(dict.fromkeys(r["arm"] for r in rows)); kinds = list(dict.fromkeys(r["kind"] for r in rows))
val = {(r["arm"], r["kind"], r["k"]): r["tps"] for r in rows if r["k"] > 0}
log = open(f"{run}/test.log").read()
print(f"{'arm':22s}" + "".join(f"{k:>8s}" for k in kinds) + "     all   first requests       hit rate  peak VRAM")
for a in arms:
    m = [st.mean(v for (x, k, _), v in val.items() if x == a and k == kind) for kind in kinds]
    done = re.search(rf"arm {re.escape(a)} done, (?:.*?)peak VRAM (\d+) MiB( FLAG)?.*?(?:hit rate = ([0-9.]+)%)?$", log, re.M)
    print(f"{a:22s}" + "".join(f"{x:8.1f}" for x in m) + f"{st.mean(v for (x, _, _), v in val.items() if x == a):8.1f}   "
          + " ".join(f"{r['tps']:5.1f}" for r in rows if r["arm"] == a and r["k"] == 0)
          + f"   {(done[3] + '%') if done and done[3] else '-':>8s}  {done[1] if done else '?':>6s}{' OVER' if done and done[2] else ''}")
setting = lambda a: a.split("-", 1)[1]
settings = list(dict.fromkeys(map(setting, arms)))
ref = sys.argv[2] if len(sys.argv) > 2 else next((s for s in settings if "-c0-" in s), settings[0])
if ref and len(settings) > 1:
    mean = lambda s, k, i: st.mean(val[a, k, i] for a in arms if setting(a) == s)
    print(f"\nGain over {ref} (mean of its {sum(setting(a) == ref for a in arms)} arms), same prompts; the bar is N=37's +3.5 to +4.1% (spec §31)")
    for s in settings:
        if s == ref: continue
        g = [100 * (mean(s, k, i) / mean(ref, k, i) - 1) for k in kinds for i in sorted({i for _, kk, i in val if kk == k})]
        h = T975[min(len(g) - 1, 14)] * st.stdev(g) / math.sqrt(len(g))
        print(f"{s:18s} {st.mean(g):+5.1f}%  (95% {st.mean(g)-h:+.1f} to {st.mean(g)+h:+.1f}%)  by kind: "
              + "  ".join(f"{k} {st.mean(100*(mean(s,k,i)/mean(ref,k,i)-1) for i in sorted({i for _,kk,i in val if kk==k})):+.1f}%" for k in kinds))
import os
if os.path.exists(f"{run}/long.jsonl"):
    print("\nLong prompt (prefill check, one per arm)")
    for r in map(json.loads, open(f"{run}/long.jsonl")):
        print(f"{r['arm']:22s} {r['prompt_n']:6d} tokens read at {r['prompt_tps']:6.1f} tok/s")
same = [a for a in arms if setting(a) == ref]
if len(same) > 1:
    d = [100 * (val[same[-1], k, i] / val[same[0], k, i] - 1) for (a, k, i) in val if a == same[0]]
    print(f"drift: last {ref} arm against the first: {st.mean(d):+.1f}%")
# spread between blocks of the same setting: the gain must be larger than this to count (round 2 rule)
for s_ in settings:
    xs = [a for a in arms if setting(a) == s_]
    if len(xs) > 1:
        print(f"between-block spread {s_}: {max(abs(st.mean(v for (x,_,_),v in val.items() if x==a) - st.mean(v for (x,_,_),v in val.items() if x==b)) for a in xs for b in xs):.2f} tok/s")
