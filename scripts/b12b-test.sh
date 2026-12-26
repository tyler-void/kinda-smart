#!/usr/bin/env bash
# Spec §36 B-12, second run, after the first run (results/2026-12-26-b12) showed:
#   - --moe-cache-fit found no room with -ngl 99 and its default margin  -> (c') retried with -lm mmap given,
#     no -ngl, and --fit-target 800 (FR-5's margin)
#   - -ub 4096 peaked at 5396 MiB, over the 5025 limit             -> (d') cache shrunk in 100 MiB steps until it fits
#   - -lm none pinned ~16.6 GiB (the n-gram table stayed lazy) and swap grew 741 MiB in 40 s -> (e) dropped
# Arms, mirrored ABBA: (a) old daily, (b) new daily, (c') fit line, (d') new -ub 4096 with the fitted cache.
# Usage: scripts/b12b-test.sh results/<prefix>
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
P=${1:?usage: b12b-test.sh results/<prefix>}; LIMIT=5025
if pgrep -x 'librewolf|chromium|firefox|Telegram|telegram-deskto' >/dev/null; then echo "STOP: close the browsers and Telegram first"; exit 3; fi
if pgrep -x 'llama-server|llama-bench' >/dev/null || ss -ltn | grep -q ':8080 '; then echo "STOP: a llama.cpp server is running"; exit 3; fi
[ -e "$P" ] && { echo "STOP: $P exists"; exit 3; }
MODEL=$(ls models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/*/UD-IQ4_XS/*-00001-of-00002.gguf) || exit 1
NEW=llama.cpp-6a72ead/build/bin/llama-server
Q=$P-probe; mkdir -p "$Q"; say() { echo "$(date -Is) $*" | tee -a "$Q/b12b.log"; }
LONG=$P-long-prompt.txt; head -c 40000 llama.cpp/docs/build.md > "$LONG"
probe() {  # name, args...: start, one 10K prompt and one short reply, stop; prints peak VRAM
  local n=$1; shift
  "$NEW" -m "$MODEL" --host 127.0.0.1 --port 8080 --no-ui -lv 4 -c 32768 -fa on --lazy-mode on -ot per_layer_token_embd=CPU "$@" > "$Q/server-$n.log" 2>&1 & local srv=$!
  scripts/sample.sh "$Q" $srv "$n" & local smp=$!
  for _ in $(seq 240); do curl -sf -m 2 http://127.0.0.1:8080/health >/dev/null && break; kill -0 $srv 2>/dev/null || break; sleep 1; done
  if curl -sf -m 2 http://127.0.0.1:8080/health >/dev/null; then
    jq -n --rawfile p "$LONG" '{messages:[{role:"user",content:("Summarise this text.\n\n"+$p)}],max_tokens:64,temperature:0,cache_prompt:false,chat_template_kwargs:{enable_thinking:false}}' | curl -fsS -m 300 http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' -d @- >/dev/null
    curl -fsS -m 120 http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' -d '{"messages":[{"role":"user","content":"Explain how a bicycle stays upright."}],"max_tokens":128,"temperature":0,"cache_prompt":false,"chat_template_kwargs":{"enable_thinking":false}}' >/dev/null
  fi
  kill -INT $srv 2>/dev/null; wait $srv; wait $smp
  awk -F, 'NR>1&&$3>m{m=$3} END{print m+0}' "$Q/sample-$n.csv"
}
say "RAM available: $(awk '/^MemAvailable/{printf "%d", $2/1048576}' /proc/meminfo) GiB | old $(git -C llama.cpp rev-parse --short HEAD) | new $(git -C llama.cpp-6a72ead rev-parse --short HEAD) | scripts $(git rev-parse --short HEAD)"

# (c') fit, retried
peak=$(probe fit --load-mode mmap --moe-cache-fit --moe-cache-cpu-share 0.98 --fit-target 800)
grep -E 'moe_cache_fit' "$Q/server-fit.log" | tee -a "$Q/b12b.log"
FIT=$(grep -oE 'same as: .*$' "$Q/server-fit.log" | head -1 | sed 's/^same as: //')
ARM_C=; [ -n "$FIT" ] && ARM_C="raw:0:0:$(printf %s "--load-mode mmap $FIT" | tr ' ' '+'):new"
say "(c') fit: ${FIT:-no command line, skipped}; probe peak VRAM $peak MiB"
[ -n "$FIT" ] && [ "$peak" -gt $LIMIT ] && { say "(c') over $LIMIT MiB: skipped"; ARM_C=; }
sleep 20
# (d') ub 4096: largest cache that keeps peak VRAM <= LIMIT
CACHE=900
while :; do
  peak=$(probe "ub4096-c$CACHE" --n-cpu-moe 40 --load-mode mmap -ngl 99 --moe-cache-mib $CACHE --moe-cache-cpu-share 0.98 -b 4096 -ub 4096)
  say "(d') ub 4096 with cache $CACHE MiB: peak VRAM $peak MiB"
  [ "$peak" -le $LIMIT ] && break
  CACHE=$((CACHE-100)); [ $CACHE -ge 300 ] || { say "(d') no cache size fits: skipped"; CACHE=; break; }
  sleep 10
done
ARM_D=; [ -n "$CACHE" ] && ARM_D="40:$CACHE:0.98:-b+4096+-ub+4096:new"
sleep 30
A=40:900:0.98:-b+2048+-ub+2048:old; B=40:900:0.98:-b+2048+-ub+2048:new
FWD=("$A" "$B" ${ARM_C:+"$ARM_C"} ${ARM_D:+"$ARM_D"})
ARMS=("${FWD[@]}"); for ((j=${#FWD[@]}-1; j>=0; j--)); do ARMS+=("${FWD[j]}"); done
say "order: ${ARMS[*]}"
REST=5 ARM_REST=30 LONG="$LONG" scripts/moe-cache-test.sh "$P" "${ARMS[@]}" || { say "ABORT in the arms"; exit 1; }
rm -f "$LONG"
python3 -I scripts/analyze-moe-cache.py "$P" "old-N40-c900-s0.98-xb2048ub2048" > "$P/summary.txt"
say "B12B DONE"
