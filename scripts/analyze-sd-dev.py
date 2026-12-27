#!/usr/bin/env python3
"""Dev-mode test: python3 -I scripts/analyze-sd-dev.py results/<run>. Read-only.

Applies the winner rule written in the ops notes before the run ("Dev-mode test rules"): S0 wins only if
(1) the guard never tripped in its block, (2) MemAvailable stayed >= 4,096 MiB, (3) swap-in stayed low (at most 512 MiB
over the block and no second above 50 MiB/s), (4) the dev loop's median step time, per step (test, lint), is within 10%
of the L block's, and (5) its pooled decode (each kind's first request left out) is higher than L's. A failed gate
before S0 means S0 loses by default. Otherwise L wins. One block each: about fit and harm, not a precise speed figure.
"""
import csv, json, os, re, statistics as st, sys
run = sys.argv[1]
log = open(f"{run}/test.log").read()
win = {}
for m in re.finditer(r"block (\S+) window (start|end)_ms=(\d+)", log):
    win.setdefault(m[1], {})[m[2]] = int(m[3])
dev = list(csv.DictReader(open(f"{run}/devloop.csv"))) if os.path.exists(f"{run}/devloop.csv") else []
rows = [json.loads(l) for l in open(f"{run}/requests.jsonl")] if os.path.exists(f"{run}/requests.jsonl") else []
longs = [json.loads(l) for l in open(f"{run}/long.jsonl")] if os.path.exists(f"{run}/long.jsonl") else []

def steps(b, kind):
    w = win.get(b, {})
    if "start" not in w or "end" not in w:
        return []
    return [int(r["ms"]) for r in dev if r["step"] == kind and int(r["start_ms"]) >= w["start"]
            and int(r["start_ms"]) + int(r["ms"]) <= w["end"]]

def mem(b):
    f = f"{run}/mem-{b}.csv"
    if not os.path.exists(f):
        return None
    r = list(csv.DictReader(open(f)))
    return {"avail_min": min(int(x["avail_mib"]) for x in r), "swapin_total": sum(int(x["swapin_mib"]) for x in r),
            "swapin_peak": max(int(x["swapin_mib"]) for x in r), "swap_start": int(r[0]["swap_mib"]), "swap_end": int(r[-1]["swap_mib"])}

def decode(b):
    m = [r["tps"] for r in rows if r["block"] == b and r["k"] > 0]
    return st.mean(m) if m else None

blocks = list(win)
print("Dev-mode test" + (" | gate before S0: " + re.search(r"(GATE FAILED[^\n]*|gate passed[^\n]*)", log)[1] if re.search(r"GATE FAILED|gate passed", log) else ""))
for g in re.finditer(r"gate before [^\n]*", log):
    print("  " + g[0])
print(f"\n{'block':6s} {'decode':>7s} {'10.7K read':>10s} {'28K read':>9s} {'MemAvail min':>12s} {'swap-in tot/peak':>17s} {'swap':>13s} {'test med (n)':>13s} {'lint med (n)':>13s}")
res = {}
for b in blocks:
    d = decode(b); mm = mem(b) or {}
    t, l = steps(b, "test"), steps(b, "lint")
    lr = lambda p: next((x["prompt_tps"] for x in longs if x["block"] == b and x["prompt"] == p), None)
    res[b] = dict(decode=d, mem=mm, test=st.median(t) if t else None, lint=st.median(l) if l else None)
    f = lambda v, fmt: (fmt % v) if v is not None else "-"
    print(f"{b:6s} {f(d,'%7.2f')} {f(lr('10K'),'%10.0f')} {f(lr('28K'),'%9.0f')} {f(mm.get('avail_min'),'%12d')} "
          f"{(str(mm.get('swapin_total'))+'/'+str(mm.get('swapin_peak'))) if mm else '-':>17s} "
          f"{(str(mm.get('swap_start'))+'->'+str(mm.get('swap_end'))) if mm else '-':>13s} "
          f"{(f(res[b]['test'],'%d')+' ms ('+str(len(t))+')'):>13s} {(f(res[b]['lint'],'%d')+' ms ('+str(len(l))+')'):>13s}")
fails = [r for r in dev if r["exit"] != "0"]
print(f"\ndev loop: {len(dev)} steps, {len(fails)} with a non-zero exit" + (": " + ", ".join(f"{r['step']} exit {r['exit']}" for r in fails[:5]) if fails else ""))
s0 = next((b for b in blocks if b.endswith("-S0")), None); lb = next((b for b in blocks if b.endswith("-L")), None)
print("\nWinner rule (ops notes, written before the run)")
if re.search(r"GATE FAILED", log) or not s0:
    print("  S0 was not started (gate) or has no block: S0 loses by default. Winner: L"); sys.exit(0)
S, Lr = res[s0], res.get(lb, {})
harm = os.path.exists(f"{run}/harm-{s0}") or re.search(rf"block {re.escape(s0)} ended early", log)
checks = [
    ("guard never tripped", not harm),
    ("MemAvailable >= 4,096 MiB", S["mem"].get("avail_min", 0) >= 4096),
    ("swap-in <= 512 MiB total, no second > 50 MiB/s", S["mem"].get("swapin_total", 1e9) <= 512 and S["mem"].get("swapin_peak", 1e9) <= 50),
    ("dev loop test median within 10% of L's", S["test"] is not None and Lr.get("test") and S["test"] <= 1.10 * Lr["test"]),
    ("dev loop lint median within 10% of L's", S["lint"] is not None and Lr.get("lint") and S["lint"] <= 1.10 * Lr["lint"]),
    ("decode higher than L's", S["decode"] is not None and Lr.get("decode") and S["decode"] > Lr["decode"]),
]
for name, ok in checks:
    print(f"  {'PASS' if ok else 'FAIL'}  {name}")
print("  Winner: " + ("S0" if all(ok for _, ok in checks) else "L") + " (one block each: fit and harm, not a precise speed figure)")
