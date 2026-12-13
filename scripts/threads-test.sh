#!/usr/bin/env bash
# Round 2, exp 2: server decode with the chat's cache (1200, 0.98) at -t 8, 4, 12, 6. Original model only.
# Best: highest mean decode; it must beat -t 8 by more than 1%, else 8 stays. Then best vs 8, ABBA.
# Usage: scripts/threads-test.sh results/<prefix>   -> <prefix>-grid, -abba
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
P=${1:?usage: threads-test.sh results/<prefix>}
export REST=5 ARM_REST=30 LONG=
scripts/moe-cache-test.sh "$P-grid" 40:1200:0.98:-t+8 40:1200:0.98:-t+4 40:1200:0.98:-t+12 40:1200:0.98:-t+6 || exit 1
python3 -I scripts/analyze-moe-cache.py "$P-grid" N40-c1200-s0.98-xt8 > "$P-grid/summary.txt"
best=$(python3 -I - "$P-grid" <<'PY'
import json, statistics as st, sys, re
v = {}
for r in map(json.loads, open(sys.argv[1] + "/requests.jsonl")):
    if r["k"] > 0: v.setdefault(int(re.search(r"xt(\d+)", r["arm"])[1]), []).append(r["tps"])
m = {t: st.mean(x) for t, x in v.items()}; b = max(m, key=m.get)
print(b if m[b] > 1.01 * m[8] else 8)
PY
) || exit 1
echo "$(date -Is) best threads: $best (rule: highest mean decode, must beat -t 8 by more than 1%)" | tee "$P-choice.txt"
[ "$best" = 8 ] && { echo "$(date -Is) -t 8 stays: no ABBA"; exit 0; }
scripts/moe-cache-test.sh "$P-abba" 40:1200:0.98:-t+8 "40:1200:0.98:-t+$best" "40:1200:0.98:-t+$best" 40:1200:0.98:-t+8 || exit 1
python3 -I scripts/analyze-moe-cache.py "$P-abba" N40-c1200-s0.98-xt8 > "$P-abba/summary.txt"
echo "$(date -Is) THREADS TEST DONE"
