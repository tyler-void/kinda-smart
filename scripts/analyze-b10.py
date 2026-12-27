#!/usr/bin/env python3
"""Summarise a B-10 or B-10b run: python3 -I scripts/analyze-b10.py results/<run>. Read-only.

Each kind's first request (k=0) is left out of every mean. Strata arms are compared prompt by prompt with L (llama.cpp's
daily config): the gain is the mean over prompts of (arm / L - 1), each side averaged over its blocks, with a 95% t interval.
Rule (B-7's, ops notes "B-10 rules"): an arm wins only if the interval's lower end is above 0 and its 10.7K-prompt read
speed is no lower than L's by more than the arm's own between-block spread. The 28K prompt is reported, not ruled on.
"""
import json, math, re, statistics as st, sys
run = sys.argv[1]
import os
rd = lambda f: [json.loads(l) for l in open(f"{run}/{f}")] if os.path.exists(f"{run}/{f}") else []   # a run stopped in the fit has none
rows, longs = rd("requests.jsonl"), rd("long.jsonl")
log = open(f"{run}/test.log").read()
T975 = {1: 12.71, 2: 4.30, 3: 3.18, 4: 2.78, 5: 2.57, 6: 2.45, 7: 2.36, 8: 2.31, 9: 2.26, 10: 2.23}
kinds = list(dict.fromkeys(r["kind"] for r in rows))
blocks = list(dict.fromkeys(r["block"] for r in rows))
arm_of = lambda b: b.split("-", 1)[1]
arms = list(dict.fromkeys(map(arm_of, blocks)))
meas = lambda b: [r for r in rows if r["block"] == b and r["k"] > 0]
lread = lambda b, p: next((x["prompt_tps"] for x in longs if x["block"] == b and x["prompt"] == p), float("nan"))

print("Fit (VRAM over the 10.7K and 28K prompts and a short reply; B-10: whole peak <= 5025 MiB; "
      "B-10b: steady peak after loaded <= 5025 and loading spike <= 5725 MiB)")
for line in (open(f"{run}/fit.tsv") if os.path.exists(f"{run}/fit.tsv") else []):   # a run with no fit phase has none
    f = line.rstrip("\n").split("\t")
    if len(f) == 5:   # B-10: name arm reserve ok peak
        n, arm, r, ok, peak = f
        print(f"  {arm:3s} --vram-reserve-mib {r:>5s}: {('peak ' + peak + ' MiB') if ok == '1' else 'failed (peak ' + peak + ')'}")
    else:             # B-10b: name arm reserve ok spike steady verdict extra
        n, arm, r, ok, spike, steady, verdict, extra = (f + [""] * 8)[:8]
        print(f"  {arm:3s} reserve {r:>5s}{(' ' + extra) if extra else '':14s}: spike {spike:>5s}, steady {steady:>5s} MiB -> {verdict}")
for m in re.finditer(r"(FIT [LS]\d?: [^\n]*|NO-CAPTURE [^\n]*|engine process: [^\n]*|process \([^\n]*|route line: [^\n]*|ABORT[^\n]*|B10b DONE[^\n]*)", log):
    print("  " + m[1])

if not rows:
    m = re.search(r"ABORT [^\n]*", log); print("\nNo blocks ran." + (" Stopped: " + m[0] if m else "")); sys.exit(0)
print(f"\n{'block':7s}" + "".join(f"{k:>7s}" for k in kinds) + "    all  accept  10.7K read  28K read  peak VRAM")
for b in blocks:
    m = meas(b); dn = sum(r["draft_n"] for r in m); da = sum(r["draft_n_accepted"] for r in m)
    line = re.search(rf"block {re.escape(b)} done, peak VRAM (\d+) MiB", log)
    two = re.search(rf"block {re.escape(b)} done, [^\n]*loading spike (\d+), steady (\d+)", log)
    print(f"{b:7s}" + "".join(f"{st.mean(r['tps'] for r in m if r['kind'] == k):7.1f}" for k in kinds)
          + f" {st.mean(r['tps'] for r in m):6.1f}  {(f'{100*da/dn:5.1f}%') if dn else '    -'}  {lread(b, '10K'):7.0f} t/s {lread(b, '28K'):6.0f} t/s  {line[1] if line else '?':>6s} MiB" + (f" (spike {two[1]}, steady {two[2]})" if two else ""))
print("first requests (k=0, left out): " + "  ".join(f"{r['block']}/{r['kind']} {r['tps']:.1f}" for r in rows if r["k"] == 0))

if "L" in arms:
    key = sorted({(r["kind"], r["k"]) for r in rows if r["k"] > 0})
    v = lambda a, kk: st.mean(r["tps"] for r in rows if arm_of(r["block"]) == a and (r["kind"], r["k"]) == kk)
    read = lambda a, p="10K": [lread(b, p) for b in blocks if arm_of(b) == a]
    spread = lambda a: max(read(a)) - min(read(a))
    pooled = lambda a: [st.mean(r["tps"] for r in meas(b)) for b in blocks if arm_of(b) == a]
    def against(a, ref):
        g = [100 * (v(a, kk) / v(ref, kk) - 1) for kk in key]
        h = T975[min(len(g) - 1, 10)] * st.stdev(g) / math.sqrt(len(g)); lo = st.mean(g) - h
        rd = st.mean(read(a)) - st.mean(read(ref)); ok_read = rd >= -spread(a)
        rd28 = st.mean(read(a, "28K")) - st.mean(read(ref, "28K"))
        print(f"  {a:3s} vs {ref:3s} decode {st.mean(g):+5.1f}% (95% {lo:+.1f} to {st.mean(g)+h:+.1f}%), by kind: "
              + "  ".join(f"{k} {st.mean(100*(v(a,kk)/v(ref,kk)-1) for kk in key if kk[0]==k):+.1f}%" for k in kinds)
              + f" | 10.7K read {rd:+.0f} tok/s (own spread {spread(a):.0f}), 28K read {rd28:+.0f}"
              + f" | rule: {'PASS' if lo > 0 and ok_read else 'no change'}"
              + ("" if lo > 0 else " (interval not above 0)") + ("" if ok_read else " (read slower than its spread)"))
    print("\nPooled decode, 10.7K and 28K read by block")
    for a in arms:
        print(f"  {a:3s} pooled decode by block: {', '.join(f'{x:.2f}' for x in pooled(a))}; 10.7K read: {', '.join(f'{x:.0f}' for x in read(a))}; 28K read: {', '.join(f'{x:.0f}' for x in read(a, '28K'))}")
    print("\nEvery arm against L (llama.cpp daily config, no drafter), B-7's rule")
    for a in arms:
        if a != "L": against(a, "L")
    if "Lk" in arms and "S0" in arms:
        print("\nS0 against Lk (both with prompt-lookup drafting only: the engines at the same kind of drafting)")
        against("S0", "Lk")
    acc = lambda xs: (f"{100*sum(x['draft_n_accepted'] for x in xs)/sum(x['draft_n'] for x in xs):5.1f}% of {sum(x['draft_n'] for x in xs)}"
                      if sum(x["draft_n"] for x in xs) else "no drafts")
    print("\nDraft acceptance (measured requests; long prompts: their 64-token replies)")
    for a in [x for x in arms if x != "L"]:
        ms = [r for b in blocks if arm_of(b) == a for r in meas(b)]
        ls = [x for x in longs if arm_of(x["block"]) == a and "draft_n" in x]
        print(f"  {a:3s} " + "  ".join(f"{k} {acc([r for r in ms if r['kind'] == k])}" for k in kinds)
              + "  |  " + "  ".join(f"{p} {acc([x for x in ls if x['prompt'] == p])}" for p in ("10K", "28K")))

pat = r"swap (\d+) -> (\d+) MiB \(([+-]\d+)\), swap-in (\d+) MiB, swap-out (\d+) MiB, MemFree min (\d+) MiB"
print("\nSwap per block: start -> end (growth), swap-in, swap-out, lowest MemFree (MiB)")
for m in re.finditer(r"(block (\S+) done|warm-up done)[^\n]*\| " + pat, log):
    print(f"  {m[2] or 'warm-up':8s} {m[3]:>5s} -> {m[4]:>5s} ({m[5]:>5s})  in {m[6]:>5s}  out {m[7]:>5s}  MemFree min {m[8]}")
harm = re.search(r"ABORT [^\n]*", log)
if harm: print("Stopped: " + harm[0])
