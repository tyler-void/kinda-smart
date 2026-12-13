#!/usr/bin/env bash
# AC-3 (spec §32): keep the original model working for MINUTES, to heat the machine like real use. Not measured.
# Usage: scripts/ac3-load.sh results/<run> <minutes>     (results kept only as a record of the load)
set -u
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: ac3-load.sh results/<run> <minutes>}; MIN=${2:?minutes}
if pgrep -x 'llama-server|llama-bench' >/dev/null; then echo "STOP: a llama.cpp process is running"; exit 3; fi
MODEL=$(ls models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/*/UD-IQ4_XS/*-00001-of-00002.gguf) || exit 1
mkdir -p "$RUN"; end=$(( $(date +%s) + MIN*60 ))
echo "$(date -Is) load for $MIN min" >> "$RUN/load.log"
while [ "$(date +%s)" -lt "$end" ]; do
  llama.cpp/build/bin/llama-bench -m "$MODEL" -ngl 99 -ncmoe 40 -fa on -lm mmap -lzm on -ot per_layer_token_embd=CPU \
    -d 0,4096 -p 512 -n 128 -r 3 -o jsonl >> "$RUN/load.jsonl" 2>> "$RUN/load.err" || { echo "$(date -Is) llama-bench failed" >> "$RUN/load.log"; exit 1; }
  echo "$(date -Is) pass done, package $(( $(cat /sys/class/hwmon/hwmon*/temp1_input 2>/dev/null | sort -n | tail -1) / 1000 )) C" >> "$RUN/load.log"
done
echo "$(date -Is) load done" >> "$RUN/load.log"
