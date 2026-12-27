#!/usr/bin/env python3
"""Coding-agent trial: python3 -I scripts/analyze-agent.py results/<run>. Read-only.
Per harness and task, from llama-server's log slice: requests (turns as the server saw them), the first request's full
prompt (task.n_tokens: the harness's own overhead plus the task), prompt tokens computed, tokens generated, decode speed
(generated tokens / eval time), and any overflow. From the harness: its own step and token counts where it reports them,
compactions, the final answer, the check and the connection log.
"""
import glob, json, os, re, sys
run = sys.argv[1]
NEW = re.compile(r"task (\d+) \| new prompt, n_ctx_slot = (\d+), n_keep = \d+, task\.n_tokens = (\d+)")
PE = re.compile(r"task (\d+) \| prompt eval time = +([\d.]+) ms / +(\d+) tokens")
EV = re.compile(r"task (\d+) \| +eval time = +([\d.]+) ms / +(\d+) tokens")
OVER = re.compile(r"exceed|context size|truncated = 1|failed to find free space", re.I)
rows = [l.rstrip("\n").split("\t") for l in open(f"{run}/runs.tsv")] if os.path.exists(f"{run}/runs.tsv") else []
print(f"{'harness':9s} {'task':14s} {'check':6s} {'wall s':>7s} {'reqs':>5s} {'1st prompt':>10s} {'max prompt':>10s} {'computed':>9s} {'generated':>9s} {'decode t/s':>10s} {'compact':>7s} {'overflow':>8s} {'net':>4s}")
for h, t, rc, crc, ms in rows:
    d = f"{run}/{h}-{t}"
    sl = open(f"{d}/server-slice.log", errors="replace").read()
    reqs = {}
    for m in NEW.finditer(sl): reqs.setdefault(m[1], {})["n"] = int(m[3])
    for m in PE.finditer(sl): reqs.setdefault(m[1], {}).update(pms=float(m[2]), p=int(m[3]))
    for m in EV.finditer(sl): reqs.setdefault(m[1], {}).update(ems=float(m[2]), g=int(m[3]))
    r = [v for v in reqs.values() if "n" in v]
    gen = sum(v.get("g", 0) for v in r); ems = sum(v.get("ems", 0) for v in r)
    over = len([l for l in sl.splitlines() if OVER.search(l)])
    out = open(f"{d}/harness.out", errors="replace").read() if os.path.exists(f"{d}/harness.out") else ""
    if h == "opencode":
        ev = [json.loads(l) for l in out.splitlines() if l.startswith("{")]
        compact = sum(1 for e in ev if "compact" in json.dumps(e.get("type", "")) + json.dumps(e.get("part", {}).get("type", "")))
    else:
        tr = " ".join(open(p, errors="replace").read() for p in glob.glob(f"models/agent-trial/runs/{os.path.basename(run)}/{h}-{t}/state/claude/projects/*/*.jsonl"))
        compact = len(re.findall(r'"compact_boundary"|"isCompactSummary":\s*true', tr))
    net = sum(1 for _ in open(f"{d}/conn.log")) if os.path.exists(f"{d}/conn.log") else 0
    print(f"{h:9s} {t:14s} {'ok' if crc == '0' else 'FAIL':6s} {int(ms)/1000:7.0f} {len(r):5d} {r[0]['n'] if r else 0:10d} {max((v['n'] for v in r), default=0):10d} "
          f"{sum(v.get('p', 0) for v in r):9d} {gen:9d} {(gen / ems * 1000) if ems else 0:10.1f} {compact:7d} {over:8d} {net:4d}")
