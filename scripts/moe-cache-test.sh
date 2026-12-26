#!/usr/bin/env bash
# Spec §32: decode speed with the MoE expert cache, through llama-server (llama-bench has no such flag).
# Each arm is N:CACHE_MIB:CPU_SHARE[:EXTRA[:BUILD]] and gets its own server start. EXTRA: server flags joined by +, e.g. -ub+2048+-b+2048.
# BUILD: old (llama.cpp/, default) or new (llama.cpp-6a72ead/). N=raw: EXTRA is the whole set of cache, placement and load flags. Writes only results/<run>/.
# Usage: scripts/moe-cache-test.sh results/<run> [arm ...]
#   REST=<s>      pause after every request (default 0); ARM_REST=<s> pause between arms (default 15)
#   LONG=<file>   after the short requests, one prompt read from <file> (prefill check), written to long.jsonl
#   default: the share grid, with a run without cache first and last to show drift
#   final comparison: scripts/moe-cache-test.sh results/<run> 40:1200:<best> 37:0:0 37:0:0 40:1200:<best>
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: moe-cache-test.sh results/<run> [N:CACHE:SHARE ...]}; shift
ARMS=("$@"); [ ${#ARMS[@]} -gt 0 ] || ARMS=(40:0:0 40:1200:0 40:1200:0.5 40:1200:0.8 40:1200:0.95 40:0:0)
LIMIT=5025; URL=http://127.0.0.1:8080; REST=${REST:-0}; ARM_REST=${ARM_REST:-15}; LONG=${LONG:-}
if pgrep -x 'librewolf|chromium|firefox|Telegram|telegram-deskto' >/dev/null; then echo "STOP: close the browsers and Telegram first (FR-8)"; exit 3; fi
if pgrep -x 'llama-server|llama-bench' >/dev/null; then echo "STOP: a llama.cpp process is using the GPU; stop it first"; exit 3; fi
if ss -ltn | grep -q ':8080 '; then echo "STOP: port 8080 is in use (a chat server?)"; exit 3; fi
[ -e "$RUN/test.log" ] && { echo "STOP: $RUN already has results"; exit 3; }
MODEL=$(ls models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/*/UD-IQ4_XS/*-00001-of-00002.gguf) || exit 1
mkdir -p "$RUN"; cp scripts/moe-cache-prompts.json "$RUN/prompts.json"
log() { echo "$(date -Is) $*" | tee -a "$RUN/test.log"; }
swap() { free -m | awk '/^Swap:/{print $3}'; }
SWAP0=$(swap); log "arms: ${ARMS[*]} | rest: ${REST}s per request, ${ARM_REST}s per arm | long prompt: ${LONG:-none}${LONG:+ (sha256 $(sha256sum < "$LONG" | cut -c1-16))} | scripts: $(git rev-parse --short HEAD) | swap baseline: $SWAP0 MiB"
scripts/env-capture.sh > "$RUN/env.txt"; grep -E 'FileHugePages|FilePmdMapped' /proc/meminfo >> "$RUN/env.txt"
server=; sampler=
trap 'kill $server $sampler 2>/dev/null' EXIT
trap 'exit 130' INT TERM

i=0
for arm in "${ARMS[@]}"; do
  IFS=: read -r N CACHE SHARE EXTRA BUILD <<< "$arm"; i=$((i+1)); BUILD=${BUILD:-old}
  BIN=llama.cpp/build/bin; [ "$BUILD" = new ] && BIN=llama.cpp-6a72ead/build/bin
  B="$i-$BUILD-N$N-c$CACHE-s$SHARE${EXTRA:+-x$(printf %s "${EXTRA//[^a-z0-9]/}" | cut -c1-40)}"
  cmd=("$BIN/llama-server" -m "$MODEL" --host 127.0.0.1 --port 8080 --no-ui -lv 4 -ngl 99 -c 32768 -fa on --lazy-mode on -ot per_layer_token_embd=CPU)
  if [ "$N" != raw ]; then
    cmd+=(--n-cpu-moe "$N"); [[ "${EXTRA:-}" == *-lm+* ]] || cmd+=(--load-mode mmap)
    [ "$CACHE" -gt 0 ] && cmd+=(--moe-cache-mib "$CACHE" --moe-cache-cpu-share "$SHARE")
  fi
  [ -n "${EXTRA:-}" ] && cmd+=(${EXTRA//+/ })
  echo "${cmd[*]}" | tee -a "$RUN/cmd.txt"; log "arm $B start"
  ARM_SWAP0=$(swap); log "arm $B swap at start: $ARM_SWAP0 MiB"
  "${cmd[@]}" > "$RUN/server-$B.log" 2>&1 & server=$!
  scripts/sample.sh "$RUN" $server "$B" & sampler=$!
  for _ in $(seq 180); do curl -sf -m 2 $URL/health >/dev/null && break; kill -0 $server 2>/dev/null || break; sleep 1; done
  curl -sf -m 2 $URL/health >/dev/null || { log "ABORT arm $B: the server did not start"; tail -5 "$RUN/server-$B.log"; exit 1; }
  # five different prompts per kind: a repeated greedy prompt would replay the same expert routing
  while IFS=$'\t' read -r kind k prompt; do
    jq -n --arg p "$prompt" '{messages:[{role:"user",content:$p}],max_tokens:256,ignore_eos:true,temperature:0,cache_prompt:false,chat_template_kwargs:{enable_thinking:false}}' |
      curl -fsS -m 180 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @- |
      jq -c --arg arm "$B" --arg kind "$kind" --argjson k "$k" '{arm:$arm,kind:$kind,k:$k,n:.timings.predicted_n,tps:.timings.predicted_per_second,prompt_n:.timings.prompt_n,prompt_tps:.timings.prompt_per_second}' >> "$RUN/requests.jsonl" \
      || { log "ABORT arm $B: request $kind $k failed"; exit 1; }
    now=$(swap)
    [ $(( now - ARM_SWAP0 )) -gt 500 ] && { log "ABORT arm $B: swap grew by $(( now - ARM_SWAP0 )) MiB since the arm began ($ARM_SWAP0 -> $now MiB)"; exit 2; }
    [ $(( now - SWAP0 )) -gt 1500 ] && { log "ABORT arm $B: swap is $(( now - SWAP0 )) MiB above the test start ($SWAP0 -> $now MiB)"; exit 2; }
    sleep "$REST"
  done < <(jq -r 'to_entries[]|.key as $l|.value|to_entries[]|[$l,.key,.value]|@tsv' "$RUN/prompts.json")
  if [ -n "$LONG" ]; then
    jq -n --rawfile p "$LONG" '{messages:[{role:"user",content:("Summarise this text in three sentences.\n\n"+$p)}],max_tokens:64,temperature:0,cache_prompt:false,chat_template_kwargs:{enable_thinking:false}}' |
      curl -fsS -m 300 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @- |
      jq -c --arg arm "$B" '{arm:$arm,prompt_n:.timings.prompt_n,prompt_tps:.timings.prompt_per_second,n:.timings.predicted_n,tps:.timings.predicted_per_second}' >> "$RUN/long.jsonl" \
      || { log "ABORT arm $B: long prompt failed"; exit 1; }
  fi
  kill -INT $server; wait $server; wait $sampler
  peak=$(awk -F, 'NR>1&&$3>m{m=$3} END{print m+0}' "$RUN/sample-$B.csv")
  ingraph=$(grep -q "look up and fill the cache within the graph" "$RUN/server-$B.log" && echo "in-graph lookup: yes" || echo "in-graph lookup: no")
  pss=$(awk -F, 'NR==1{for(i=1;i<=NF;i++)if($i=="pss_kib")c=i} NR>1&&c&&$c>m{m=$c} END{printf "%.1f", m/1048576}' "$RUN/sample-$B.csv")
  log "arm $B done, $ingraph, peak PSS $pss GiB, peak VRAM $peak MiB$([ "$peak" -gt $LIMIT ] && echo " FLAG over $LIMIT"), $(grep -oE 'ubatch <= 8: .*hit rate = [0-9.]+%' "$RUN/server-$B.log" | tail -1)"
  sleep "$ARM_REST"
done
server=; log "TEST DONE"
