#!/usr/bin/env bash
# Spec §33 finishing test. Part 1: CPU shares 0.98, 1.0, 0.95 (mixed order) at N=40 with a 1200 MiB cache.
# Winner, fixed before running: highest mean decode over the measured requests; a lower share within 1% of it wins.
# Part 2: the winner against N=37 without a cache, arms 40c / 37 / 37 / 40c. Same pauses everywhere.
# Usage: scripts/moe-cache-finish.sh results/<prefix>   -> <prefix>-1 and <prefix>-2
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
P=${1:?usage: moe-cache-finish.sh results/<prefix>}
export REST=5 ARM_REST=30 LONG=$P-long-prompt.txt
mkdir -p "$(dirname "$P")"
# ~10K tokens of fixed text: llama.cpp's build guide (MIT), same bytes on every run; only its sha256 is kept
head -c 40000 llama.cpp/docs/build.md > "$LONG"
scripts/moe-cache-test.sh "$P-1" 40:1200:0.98 40:1200:1.0 40:1200:0.95 || exit 1
best=$(python3 -I - "$P-1" <<'PY'
import json, statistics as st, sys
v = {}
for r in map(json.loads, open(sys.argv[1] + "/requests.jsonl")):
    if r["k"] > 0: v.setdefault(float(r["arm"].rsplit("-s", 1)[1]), []).append(r["tps"])
m = {s: st.mean(x) for s, x in v.items()}; top = max(m.values())
print(min(s for s in m if m[s] >= 0.99 * top))
PY
) || exit 1
echo "$(date -Is) winner: share $best (rule: highest mean decode; a lower share within 1% wins)" | tee "$P-winner.txt"
scripts/moe-cache-test.sh "$P-2" "40:1200:$best" 37:0:0 37:0:0 "40:1200:$best" || exit 1
rm -f "$LONG"
echo "$(date -Is) FINISH DONE"
