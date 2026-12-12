#!/usr/bin/env bash
# FR-6 as amended in spec §21: one llama-bench call per N, safest first. Writes only results/<run>/.
# Usage: scripts/sweep.sh results/<run>
set -u
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: sweep.sh results/<run>}
if pgrep -x 'librewolf|chromium|firefox|Telegram|telegram-deskto' >/dev/null; then echo "STOP: close the browsers and Telegram first (FR-8)"; exit 3; fi
[ -e "$RUN/bench.jsonl" ] && { echo "STOP: $RUN already has results"; exit 3; }
MODEL=$(ls models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/*/UD-IQ4_XS/*-00001-of-00002.gguf) || exit 1
mkdir -p "$RUN"
swap() { free -m | awk '/^Swap:/{print $3}'; }
SWAP0=$(swap); echo "swap baseline: $SWAP0 MiB" | tee "$RUN/sweep.log"
scripts/env-capture.sh > "$RUN/env.txt"
bench=; sampler=
trap 'kill $bench $sampler 2>/dev/null' EXIT
trap 'exit 130' INT TERM

for N in 40 39 38 37; do
  cmd=(llama.cpp/build/bin/llama-bench -m "$MODEL" -ngl 99 -ncmoe "$N" -fa on -lm mmap -lzm on
    -ot per_layer_token_embd=CPU -d 0,4096,16384 -p 512 -n 128 -r 3 --delay 30 -o jsonl)
  echo "${cmd[*]} >> $RUN/bench.jsonl" | tee -a "$RUN/cmd.txt"
  echo "$(date -Is) N=$N start" | tee -a "$RUN/sweep.log"
  "${cmd[@]}" >> "$RUN/bench.jsonl" 2> "$RUN/bench-N$N.err" & bench=$!
  scripts/sample.sh "$RUN" $bench "N$N" & sampler=$!
  while kill -0 $bench 2>/dev/null; do
    grown=$(( $(swap) - SWAP0 ))
    if [ $grown -gt 500 ]; then echo "ABORT N=$N: swap grew by $grown MiB" | tee -a "$RUN/sweep.log"; exit 2; fi
    sleep 2
  done
  wait $bench; rc=$?; wait $sampler
  echo "$(date -Is) N=$N exit=$rc rows=$(wc -l < "$RUN/bench.jsonl") swap=$(swap)" | tee -a "$RUN/sweep.log"
  [ $rc -eq 0 ] || { tail -5 "$RUN/bench-N$N.err"; exit 1; }
done
echo "SWEEP DONE $(date -Is)" | tee -a "$RUN/sweep.log"
