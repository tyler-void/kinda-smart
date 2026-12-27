#!/usr/bin/env python3
"""Summarise a B-7 run: python3 -I scripts/analyze-b7.py results/<run>. Read-only.

Each kind's first request (k=0) is left out of every mean. ABBA arms are compared prompt by prompt with arm (a):
the gain is the mean over prompts of (arm / a - 1), each side averaged over its blocks, with a 95% t interval.
Rules (written before the run, ops notes "B-7 rules"): an arm changes the daily config only if the interval's lower end
is above 0 and its 10.7K-prompt read speed is no lower than (a)'s by more than the arm's own between-block spread.
"""
import json, math, re, statistics as st, sys
run = sys.argv[1]
rows = [json.loads(l) for l in open(f"{run}/requests.jsonl")]
longs = {r["block"]: r for r in map(json.loads, open(f"{run}/long.jsonl"))}
log = open(f"{run}/test.log").read()
import os
src = re.search(r"fits from (\S+): b \[([^\]]*)\] c \[([^\]]*)\] d \[([^\]]*)\]", log)  # ABBA-only run
fitdir = src[1] if src else run
fitlog = open(f"{fitdir}/test.log").read()
T975 = {1: 12.71, 2: 4.30, 3: 3.18, 4: 2.78, 5: 2.57, 6: 2.45, 7: 2.36, 8: 2.31, 9: 2.26, 10: 2.23}
kinds = list(dict.fromkeys(r["kind"] for r in rows))
blocks = list(dict.fromkeys(r["block"] for r in rows))
meas = lambda b: [r for r in rows if r["block"] == b and r["k"] > 0]

print("Fit probes (peak VRAM on the 10.7K prompt, limit 5025 MiB)")
if src: print(f"  (from {fitdir})")
for line in open(f"{fitdir}/fit.tsv"):
    n, s, loaded, peak, info = line.rstrip("\n").split("\t")
    print(f"  {n:24s} {'did not load' if loaded == '0' else 'crashed ' + peak if loaded == '2' else peak + ' MiB':>12s}  {info}")
for m in re.finditer(r"(FIT [bcd]: .*|PICK d: .*|n-max \d: .*)$", fitlog, re.M):
    print("  " + m[1])

print(f"\n{'block':10s} {'setting':24s}" + "".join(f"{k:>7s}" for k in kinds) + "    all  accept   10.7K read  peak VRAM  hit rate")
for b in blocks:
    m = meas(b); dn = sum(r["draft_n"] for r in m); da = sum(r["draft_n_accepted"] for r in m)
    line = re.search(rf"block {re.escape(b)} done, peak VRAM (\d+) MiB[^\n]*", log)
    hit = re.search(r"hit rate = ([0-9.]+)%", line[0]) if line else None
    done = (None, line[1], hit[1] if hit else None) if line else None
    print(f"{b:10s} {m[0]['setting']:24s}" + "".join(f"{st.mean(r['tps'] for r in m if r['kind'] == k):7.1f}" for k in kinds)
          + f" {st.mean(r['tps'] for r in m):6.1f}  {(f'{100*da/dn:5.1f}%') if dn else '    -'}  {longs[b]['prompt_tps']:8.0f} t/s  {done[1] if done else '?':>6s} MiB  {(done[2] + '%') if done and done[2] else '-':>7s}")
cut = [r for r in rows if r["k"] == 0]
print("first requests (k=0, left out): " + "  ".join(f"{r['block']}/{r['kind']} {r['tps']:.1f}" for r in cut))

abba = [b for b in blocks if re.match(r"\d+-[a-e]$", b)]
arm_of = lambda b: b.split("-")[1]
arms = list(dict.fromkeys(map(arm_of, abba)))
ref = "a" if "a" in arms else "e" if "e" in arms else None   # the reference arm: (a), or (e) in the e b b e follow-up
if ref:
    key = sorted({(r["kind"], r["k"]) for r in rows if r["k"] > 0})
    v = lambda a, kk: st.mean(r["tps"] for r in rows if r["block"] in abba and arm_of(r["block"]) == a and (r["kind"], r["k"]) == kk)
    read = lambda a: [longs[b]["prompt_tps"] for b in abba if arm_of(b) == a]
    spread = lambda a: max(read(a)) - min(read(a))
    pooled = lambda a: [st.mean(r["tps"] for r in meas(b)) for b in abba if arm_of(b) == a]
    print(f"\nArms against ({ref}), mirrored ABBA")
    for a in arms:
        print(f"  ({a}) pooled decode by block: {', '.join(f'{x:.2f}' for x in pooled(a))}  (spread {max(pooled(a)) - min(pooled(a)):.2f} tok/s);"
              f" 10.7K read by block: {', '.join(f'{x:.0f}' for x in read(a))} (spread {spread(a):.0f} tok/s)")
    for a in arms:
        if a == ref: continue
        g = [100 * (v(a, kk) / v(ref, kk) - 1) for kk in key]
        h = T975[min(len(g) - 1, 10)] * st.stdev(g) / math.sqrt(len(g)); lo = st.mean(g) - h
        rd = st.mean(read(a)) - st.mean(read(ref))
        ok_read = rd >= -spread(a)
        print(f"  ({a}) decode {st.mean(g):+5.1f}% (95% {lo:+.1f} to {st.mean(g)+h:+.1f}%), by kind: "
              + "  ".join(f"{k} {st.mean(100*(v(a,kk)/v(ref,kk)-1) for kk in key if kk[0]==k):+.1f}%" for k in kinds)
              + f" | 10.7K read {rd:+.0f} tok/s vs ({ref}), own spread {spread(a):.0f}"
              + f" | rule: {'PASS' if lo > 0 and ok_read else 'no change'}"
              + ("" if lo > 0 else " (interval not above 0)") + ("" if ok_read else " (read slower than its spread)"))

# per drafter: where the fit landed, and what it cost (amendment 2026-12-26)
fits = {}
for m in re.finditer(r"FIT ([bcd]): ([^\n]*)", fitlog): fits[m[1]] = m[2].strip()
if src: fits = {a: v for a, v in zip("bcd", src.groups()[1:]) if v and v != "dropped"}
pick = re.search(r"PICK d: \[([^\]]*)\]", log)
if pick: fits["d"] = pick[1]
probes = {l.split("\t")[1]: l.rstrip("\n").split("\t") for l in open(f"{fitdir}/fit.tsv")}
def stage(sv):
    ub, cache, dr, nm, place, dub = sv.split(":")
    return "3 (draft on the CPU)" if place == "cpu" else "0 (draft ubatch 512)" if dub != "0" else f"1 (ub 4096)" if ub == "4096" else "2 (ub 2048)"
print("\nDrafters: fit and cost")
for a in "bcd":
    sv = fits.get(a, "")
    if not sv or sv.startswith("none"):
        print(f"  ({a}) no setting fitted: dropped"); continue
    ub, cache, dr, nm, place, dub = sv.split(":")
    fitkey = sv if a != "d" else next((k for k in probes if k.split(":")[:3] == sv.split(":")[:3] and k.split(":")[4:] == sv.split(":")[4:]), sv)
    info = probes.get(fitkey, ["", "", "", "?", "?"])
    rd = ""
    if ref and a in arms:
        rd = f" | 10.7K read {st.mean(read(a)):.0f} vs ({ref}) {st.mean(read(ref)):.0f} tok/s ({st.mean(read(a)) - st.mean(read(ref)):+.0f})"
    print(f"  ({a}) {dr} n-max {nm}: stage {stage(sv)}, ub {ub}, cache {cache} MiB, draft ubatch {dub if dub != '0' else ub + ' (the target' + chr(39) + 's)'}, "
          f"fit peak {info[3]} MiB | {info[4].split(' | ')[1] if ' | ' in info[4] else info[4]}{rd}")

# swap per block and the warm-up hypothesis (amendment 2026-12-27): wrong if a measured block after the warm-up grows swap > 500 MiB
pat = r"swap (\d+) -> (\d+) MiB \(([+-]\d+)\), swap-in (\d+) MiB, swap-out (\d+) MiB, MemFree min (\d+) MiB"
warm = re.search(r"warm-up done \(not measured\), peak VRAM (\d+) MiB \| " + pat, log)
rows_s = [(m[1], m.groups()[1:]) for m in re.finditer(r"block (\S+) done, [^\n]*\| " + pat, log)]
if warm or rows_s:
    print("\nSwap per block: start -> end (growth), swap-in, swap-out, lowest MemFree (MiB)")
    if warm:
        print(f"  {'warm-up':10s} {warm[2]:>5s} -> {warm[3]:>5s} ({warm[4]:>5s})  in {warm[5]:>5s}  out {warm[6]:>5s}  MemFree min {warm[7]}")
    for b, g in rows_s:
        print(f"  {b:10s} {g[0]:>5s} -> {g[1]:>5s} ({g[2]:>5s})  in {g[3]:>5s}  out {g[4]:>5s}  MemFree min {g[5]}")
    big = [b for b, g in rows_s if int(g[2]) > 500]
    harm = re.search(r"ABORT [^\n]*", log)
    if not rows_s:
        print("Hypothesis: not tested (no measured block finished)")
    else:
        print("Hypothesis (one warm-up batch, then it levels off): " + (f"WRONG: swap grew > 500 MiB in {', '.join(big)}" if big
              else f"holds in this run: no measured block grew swap by more than 500 MiB (largest {max(int(g[2]) for _, g in rows_s):+d})"))
    if harm:
        print("Stopped: " + harm[0])
