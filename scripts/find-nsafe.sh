#!/usr/bin/env bash
# FR-5: lowest --n-cpu-moe that loads, survives a ~4K-token prompt and keeps peak memory.used <= LIMIT.
# Starts and stops its own llama-server on :8080.
# Usage: scripts/find-nsafe.sh results/<run>          full search from N=40
#        scripts/find-nsafe.sh results/<run> 38 37    only test these N
set -u
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: find-nsafe.sh results/<run>}
LIMIT=5025   # MiB, spec §20
shift
if pgrep -x "librewolf|chromium|firefox" >/dev/null; then echo "STOP: close the browsers first (FR-8)"; exit 3; fi
mkdir -p "$RUN"; export LLAMA_CACHE=$PWD/models
scripts/env-capture.sh > "$RUN/env.txt"
jq -n --rawfile t <(head -c 16000 llama.cpp/docs/build.md) \
  '{messages:[{role:"user",content:("Summarize this document:\n\n"+$t)}],max_tokens:128,cache_prompt:false}' > "$RUN/request.json"
printf 'N\tloaded\tvram_loaded\tvram_peak\tprompt_n\tprefill_tps\tdecode_tps\tavail_ram\tswap\tverdict\n' | tee "$RUN/nsafe.tsv"
swap() { free -m | awk '/^Swap:/{print $3}'; }
SWAP0=$(swap)

try() {
  local n=$1 loaded=no vl=- peak=- pn=- pp=- tg=- av=- sw verdict=FAIL pid smi
  local cmd=(llama.cpp/build/bin/llama-server -hf unsloth/Qwen4-35B-A3B-GGUF:UD-IQ4_XS --offline --no-mmproj --port 8080
    -ngl 99 --n-cpu-moe "$n" -c 32768 -fa on --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU
    --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0)
  echo "+ ${cmd[*]}" | tee -a "$RUN/cmd.txt" >&2
  nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits -lms 200 > "$RUN/vram-N$n.log" & smi=$!
  "${cmd[@]}" > "$RUN/server-N$n.log" 2>&1 & pid=$!
  for _ in $(seq 300); do
    kill -0 $pid 2>/dev/null || break
    if curl -sf -m 2 http://127.0.0.1:8080/health >/dev/null; then loaded=yes; break; fi
    sleep 1
  done
  if [ $loaded = yes ]; then
    vl=$(tail -1 "$RUN/vram-N$n.log")
    if curl -sS -m 300 http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' \
         -d @"$RUN/request.json" > "$RUN/response-N$n.json" && jq -e .timings "$RUN/response-N$n.json" >/dev/null 2>&1; then
      read -r pn pp tg < <(jq -r '.timings|"\(.prompt_n) \(.prompt_per_second*10|round/10) \(.predicted_per_second*10|round/10)"' "$RUN/response-N$n.json")
      verdict=OK
    fi
    av=$(free -m | awk '/^Mem:/{print $7}')
  fi
  kill $pid 2>/dev/null; wait $pid 2>/dev/null; kill $smi 2>/dev/null; wait $smi 2>/dev/null
  peak=$(sort -n "$RUN/vram-N$n.log" | tail -1); sw=$(swap)
  [ $verdict = OK ] && [ "$peak" -gt $LIMIT ] && verdict=OVER
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$n" $loaded "$vl" "$peak" "$pn" "$pp" "$tg" "$av" "$sw" $verdict | tee -a "$RUN/nsafe.tsv"
  if [ $((sw - SWAP0)) -gt 500 ]; then echo "ABORT: swap grew by $((sw - SWAP0)) MiB (constitution 6)"; exit 2; fi
  sleep 3
  [ $verdict = OK ]
}

if [ $# -gt 0 ]; then for n in "$@"; do try "$n"; done; exit 0; fi
good=; bad=-1; n=40
while [ $n -ge 0 ]; do if try $n; then good=$n; n=$((n-4)); else bad=$n; break; fi; done
[ -z "$good" ] && { echo "N=40 does not fit"; exit 1; }
n=$((good-1)); while [ $n -gt $bad ]; do if try $n; then good=$n; n=$((n-1)); else break; fi; done
echo "N_safe=$good (limit $LIMIT MiB)" | tee -a "$RUN/nsafe.tsv"
