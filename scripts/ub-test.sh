#!/usr/bin/env bash
# Round 2, exp 1 (B-8): does a larger ubatch speed up prompt reading? Original model only.
# Part 1, llama-bench (no cache flag there): N=40, -b 2048, -ub per block, prompts 2048 and 8192, r=5.
# Part 2, server: best ub with the chat's cache (1200, 0.98), shrunk by 100 MiB until peak VRAM <= 5025, vs the
# current chat config, ABBA. Usage: scripts/ub-test.sh results/<prefix>  -> <prefix>-bench, -probe, -server
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
P=${1:?usage: ub-test.sh results/<prefix>}; LIMIT=5025
if pgrep -x 'librewolf|chromium|firefox|Telegram|telegram-deskto' >/dev/null; then echo "STOP: close the browsers and Telegram first"; exit 3; fi
if pgrep -x 'llama-server|llama-bench' >/dev/null; then echo "STOP: a llama.cpp process is running"; exit 3; fi
if ss -ltn | grep -q ':8080 '; then echo "STOP: port 8080 is in use (a chat server?)"; exit 3; fi
[ -e "$P-bench" ] && { echo "STOP: $P-bench exists"; exit 3; }
MODEL=$(ls models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/*/UD-IQ4_XS/*-00001-of-00002.gguf) || exit 1
R=$P-bench; mkdir -p "$R"; scripts/env-capture.sh > "$R/env.txt"
log() { echo "$(date -Is) $*" | tee -a "$R/test.log"; }
sampler=; trap 'kill $sampler 2>/dev/null' EXIT; trap 'exit 130' INT TERM
log "ub order: 512 2048 1024 1024 2048 512 | scripts: $(git rev-parse --short HEAD)"
i=0
for UB in 512 2048 1024 1024 2048 512; do
  i=$((i+1)); B="$i-ub$UB"
  cmd=(llama.cpp/build/bin/llama-bench -m "$MODEL" -ngl 99 -ncmoe 40 -fa on -lm mmap -lzm on -ot per_layer_token_embd=CPU
    -b 2048 -ub "$UB" -p 2048,8192 -n 0 -r 5 --delay 30 -o jsonl)
  echo "${cmd[*]} > $R/bench-$B.jsonl" >> "$R/cmd.txt"; log "block $B start"
  "${cmd[@]}" > "$R/bench-$B.jsonl" 2> "$R/bench-$B.err" & bench=$!
  scripts/sample.sh "$R" $bench "$B" & sampler=$!
  wait $bench || { log "ABORT block $B"; tail -5 "$R/bench-$B.err"; exit 1; }; wait $sampler
  peak=$(awk -F, 'NR>1&&$3>m{m=$3} END{print m+0}' "$R/sample-$B.csv")
  log "block $B done, peak VRAM $peak MiB (no cache)"
done
best=$(python3 -I - "$R" <<'PY' | tee "$R/summary.txt" | tail -1
import json, glob, re, statistics as st, sys
R = sys.argv[1]; data = {}; peak = {}
for f in sorted(glob.glob(R + "/bench-*.jsonl")):
    ub = int(re.search(r"ub(\d+)", f)[1]); b = re.search(r"bench-(\d+)", f)[1]
    for r in map(json.loads, open(f)):
        data.setdefault((ub, r["n_prompt"]), []).append((b, r["samples_ts"][0], st.mean(r["samples_ts"][1:])))
for line in open(R + "/test.log"):
    m = re.search(r"block \d+-ub(\d+) done, peak VRAM (\d+)", line)
    if m: peak[int(m[1])] = max(peak.get(int(m[1]), 0), int(m[2]))
print("ub    prompt  first runs   block means (runs 2-5)   mean   spread   peak VRAM, no cache")
for (ub, n), v in sorted(data.items()):
    ms = [m for _, _, m in v]
    print(f"{ub:5d} {n:6d}  " + " ".join(f"{f:6.1f}" for _, f, _ in v) + "   " + " ".join(f"{m:6.1f}" for m in ms) + f"   {st.mean(ms):6.1f}  {max(ms)-min(ms):5.1f}   {peak.get(ub,0)}")
ubs = sorted({u for u, _ in data}); ns = sorted({n for _, n in data})
rel = {u: st.mean(st.mean(m for *_, m in data[u, n]) / st.mean(m for *_, m in data[512, n]) for n in ns) for u in ubs}
print("relative to ub 512, mean over both prompts: " + "  ".join(f"{u}: {100*(rel[u]-1):+.1f}%" for u in ubs))
top = max(rel.values()); print(min(u for u in ubs if rel[u] >= top - 0.01))
PY
) || exit 1
log "best ub: $best (rule: highest mean prefill over both prompts; a smaller ub within 1% wins)"
[ "$best" = 512 ] && { log "best ub is the default 512: no server comparison"; exit 0; }
LONG=$P-long-prompt.txt; head -c 40000 llama.cpp/docs/build.md > "$LONG"
# probe: peak VRAM of the server with the chat's cache and this ub, after a 10K prompt and a short reply
CACHE=1200; Q=$P-probe; mkdir -p "$Q"
while :; do
  cmd=(llama.cpp/build/bin/llama-server -m "$MODEL" --host 127.0.0.1 --port 8080 --no-ui -ngl 99 --n-cpu-moe 40 -c 32768 -fa on
    --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU --moe-cache-mib $CACHE --moe-cache-cpu-share 0.98 -b 2048 -ub "$best")
  echo "${cmd[*]}" >> "$Q/cmd.txt"; "${cmd[@]}" > "$Q/server-c$CACHE.log" 2>&1 & srv=$!
  scripts/sample.sh "$Q" $srv "c$CACHE" & sampler=$!
  for _ in $(seq 180); do curl -sf -m 2 http://127.0.0.1:8080/health >/dev/null && break; sleep 1; done
  for body in "$(jq -n --rawfile p "$LONG" '{messages:[{role:"user",content:("Summarise this text.\n\n"+$p)}],max_tokens:64,temperature:0,cache_prompt:false,chat_template_kwargs:{enable_thinking:false}}')" \
              '{"messages":[{"role":"user","content":"Explain how a bicycle stays upright."}],"max_tokens":128,"temperature":0,"cache_prompt":false,"chat_template_kwargs":{"enable_thinking":false}}'; do
    curl -fsS -m 300 http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' -d "$body" > /dev/null || { kill -INT $srv; log "ABORT: probe request failed"; exit 1; }
  done
  kill -INT $srv; wait $srv; wait $sampler
  peak=$(awk -F, 'NR>1&&$3>m{m=$3} END{print m+0}' "$Q/sample-c$CACHE.csv")
  log "probe: ub $best with cache $CACHE MiB: peak VRAM $peak MiB"
  [ "$peak" -le $LIMIT ] && break
  CACHE=$((CACHE-100)); [ $CACHE -ge 500 ] || { log "ABORT: no cache size of 500 MiB or more fits with ub $best"; exit 1; }
  sleep 10
done
echo "$best $CACHE" > "$P-choice.txt"; log "server arms: current 40:1200:0.98 vs 40:$CACHE:0.98 with ub $best"
REST=5 ARM_REST=30 LONG="$LONG" scripts/moe-cache-test.sh "$P-server" 40:1200:0.98 "40:$CACHE:0.98:-b+$((best>2048?best:2048))+-ub+$best" \
  "40:$CACHE:0.98:-b+$((best>2048?best:2048))+-ub+$best" 40:1200:0.98 || exit 1
python3 -I scripts/analyze-moe-cache.py "$P-server" N40-c1200-s0.98 > "$P-server/summary.txt"; rm -f "$LONG"
log "UB TEST DONE"
