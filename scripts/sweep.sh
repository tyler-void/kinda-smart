#!/usr/bin/env bash
# FR-6c (spec §23): one llama-bench call ("block") per entry in ORDER. Writes only results/<run>/.
# ABBA order keeps N apart from warm-up, heat and cache effects. Usage: scripts/sweep.sh results/<run>
# Smaller runs, e.g. timing one depth: ORDER=37 DEPTHS=32768 scripts/sweep.sh results/<run>
set -u
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: sweep.sh results/<run>}
ORDER=${ORDER:-40 37 37 40}; DEPTHS=${DEPTHS:-0,4096,16384,32768}; REPS=${REPS:-5}
LIMIT=5025   # MiB of memory.used, spec §20: flagged, not aborted
if pgrep -x 'librewolf|chromium|firefox|Telegram|telegram-deskto' >/dev/null; then echo "STOP: close the browsers and Telegram first (FR-8)"; exit 3; fi
if pgrep -x 'llama-server|llama-bench' >/dev/null; then echo "STOP: a llama.cpp process is using the GPU; stop it first"; exit 3; fi
[ -e "$RUN/sweep.log" ] && { echo "STOP: $RUN already has results"; exit 3; }
MODEL=$(ls models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/*/UD-IQ4_XS/*-00001-of-00002.gguf) || exit 1
mkdir -p "$RUN"
log() { echo "$(date -Is) $*" | tee -a "$RUN/sweep.log"; }
swap() { free -m | awk '/^Swap:/{print $3}'; }
SWAP0=$(swap); log "order: $ORDER | depths: $DEPTHS | reps: $REPS | scripts: $(git rev-parse --short HEAD) | swap baseline: $SWAP0 MiB"
[ -e "$RUN/env.txt" ] || scripts/env-capture.sh > "$RUN/env.txt"   # ac3-block.sh writes its own
bench=; sampler=
trap 'kill $bench $sampler 2>/dev/null' EXIT
trap 'exit 130' INT TERM

i=0
for N in $ORDER; do
  i=$((i+1)); B="$i-N$N"; flagged=
  cmd=(llama.cpp/build/bin/llama-bench -m "$MODEL" -ngl 99 -ncmoe "$N" -fa on -lm mmap -lzm on
    -ot per_layer_token_embd=CPU -d "$DEPTHS" -p 512 -n 128 -r "$REPS" --delay 30 -o jsonl)
  echo "${cmd[*]} > $RUN/bench-$B.jsonl" | tee -a "$RUN/cmd.txt"
  log "block $B start"
  BLOCK_SWAP0=$(swap); log "block $B swap at start: $BLOCK_SWAP0 MiB"
  "${cmd[@]}" > "$RUN/bench-$B.jsonl" 2> "$RUN/bench-$B.err" & bench=$!
  scripts/sample.sh "$RUN" $bench "$B" & sampler=$!
  while kill -0 $bench 2>/dev/null; do
    now=$(swap)
    if [ $(( now - BLOCK_SWAP0 )) -gt 500 ]; then log "ABORT block $B: swap grew by $(( now - BLOCK_SWAP0 )) MiB since the block began ($BLOCK_SWAP0 -> $now MiB)"; exit 2; fi
    if [ $(( now - SWAP0 )) -gt 1500 ]; then log "ABORT block $B: swap is $(( now - SWAP0 )) MiB above the test start ($SWAP0 -> $now MiB)"; exit 2; fi
    vram=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits)
    if [ -z "$flagged" ] && [ "$vram" -gt $LIMIT ]; then log "FLAG block $B: VRAM $vram MiB is over $LIMIT (cell $(( $(wc -l < "$RUN/bench-$B.jsonl") + 1 )) of the block)"; flagged=1; fi
    sleep 2
  done
  wait $bench; rc=$?; wait $sampler
  log "block $B exit=$rc cells=$(wc -l < "$RUN/bench-$B.jsonl") swap=$(swap)"
  [ $rc -eq 0 ] || { tail -5 "$RUN/bench-$B.err"; exit 1; }
done
log "SWEEP DONE"
