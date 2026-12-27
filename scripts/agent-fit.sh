#!/usr/bin/env bash
# Coding-agent trial, server fit (Tyler, 2026-12-27): llama.cpp 6a72ead's daily config with -c 65536 -ctk q8_0 -ctv q8_0,
# original weights (D-006). The MoE cache steps down from 500 MiB by 100 MiB until both spec §39 tiers pass with the ~28K
# prompt: steady peak after loaded <= 5,025 MiB and loading spike <= 5,725 MiB (VRAM every 200 ms, split where /health
# first answers). On the first setting that passes: one tool-call smoke request on /v1/chat/completions.
# Usage: scripts/agent-fit.sh results/<run>
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: agent-fit.sh results/<run>}; URL=http://127.0.0.1:8080; LIMIT=5025; SPIKE_LIMIT=5725
LBIN=llama.cpp-6a72ead/build/bin/llama-server
MODEL=$(find models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/ -path '*UD-IQ4_XS/*-00001-of-00002.gguf' | head -1)
if pgrep -x 'llama-server|llama-bench' >/dev/null || pgrep -f 'strata --serve' >/dev/null || ss -ltn | grep -q ':8080 '; then echo "STOP: a server is running"; exit 3; fi
[ -e "$RUN" ] && { echo "STOP: $RUN exists"; exit 3; }
mkdir -p "$RUN"; scripts/env-capture.sh > "$RUN/env.txt"
log() { echo "$(date -Is) $*" | tee -a "$RUN/test.log"; }
LONG28=$RUN/long28-prompt.txt; head -c 95065 llama.cpp/tools/server/README.md > "$LONG28"     # results/2026-12-26-oneshot28k
SAMPLING='temperature:1.0,top_p:0.95,top_k:20,min_p:0.0,cache_prompt:false,chat_template_kwargs:{enable_thinking:true}'
flags() {  # cache MiB
  echo -m "$MODEL" --host 127.0.0.1 --port 8080 --no-ui -lv 4 -ngl 99 -c 65536 -ctk q8_0 -ctv q8_0 -fa on --lazy-mode on \
    -ot per_layer_token_embd=CPU --load-mode mmap --moe-cache-mib "$1" --moe-cache-cpu-share 0.98 -b 4096 -ub 4096 \
    --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0 --n-cpu-moe 40
}
trap '[ -n "${SRV:-}" ] && kill -INT $SRV 2>/dev/null; kill ${VS:-} 2>/dev/null; wait 2>/dev/null' EXIT
log "agent fit | weights $(basename "$MODEL") | llama.cpp $(git -C llama.cpp-6a72ead rev-parse --short HEAD) | scripts $(git rev-parse --short HEAD) | -c 65536 -ctk q8_0 -ctv q8_0"
FIT=
for c in 500 400 300 200 100 0; do
  n=fit-c$c; read -ra F <<< "$(flags $c)"
  echo "$n	$LBIN ${F[*]}" >> "$RUN/cmd.txt"
  # a crash leaves no core dump and no gdb backtrace (record 01MATS3PTN53W4M4QMRZBRZ70Y)
  ( ulimit -c 0; GGML_NO_BACKTRACE=1 exec "$LBIN" "${F[@]}" ) > "$RUN/server-$n.log" 2>&1 & SRV=$!
  nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits -lms 200 > "$RUN/vram-$n.log" & VS=$!
  ok=0; for _ in $(seq 300); do curl -sf -m 2 $URL/health >/dev/null && { ok=1; break; }; kill -0 $SRV 2>/dev/null || break; sleep 1; done
  K=$(wc -l < "$RUN/vram-$n.log"); answered=0
  if [ $ok = 1 ]; then
    jq -n --rawfile p "$LONG28" "{messages:[{role:\"user\",content:(\"Summarise this text.\\n\\n\"+\$p)}],max_tokens:64,seed:1,$SAMPLING}" |
      curl -fsS -m 1200 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @- > "$RUN/long-$n.json" &&
    jq -n "{messages:[{role:\"user\",content:\"Explain how a bicycle stays upright.\"}],max_tokens:128,seed:1,$SAMPLING}" |
      curl -fsS -m 600 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @- > /dev/null && answered=1
  fi
  read -r SPIKE STEADY < <(awk -v k="$K" 'NR<=k{if($1>a)a=$1} NR>k{if($1>b)b=$1} END{print a+0, b+0}' "$RUN/vram-$n.log")
  kv=$(grep -hoE 'llama_kv_cache: size = +[0-9.]+ MiB \( *[0-9]+ cells[^)]*\), K \([a-z0-9_]+\): +[0-9.]+ MiB, V \([a-z0-9_]+\): +[0-9.]+ MiB' "$RUN/server-$n.log" | tr '\n' ';')
  pn=$(jq -r '.timings.prompt_n // "?"' "$RUN/long-$n.json" 2>/dev/null); ps=$(jq -r '.timings.prompt_per_second // "?"' "$RUN/long-$n.json" 2>/dev/null)
  if [ $answered = 1 ] && [ "$STEADY" -le $LIMIT ] && [ "$SPIKE" -le $SPIKE_LIMIT ]; then v=fits; else v="no fit$([ $answered = 1 ] || echo ' (a request failed or it did not start)')"; fi
  log "probe $n: cache $c MiB, loading spike $SPIKE MiB (cap $SPIKE_LIMIT), steady $STEADY MiB (limit $LIMIT), 28K prompt $pn tokens at $ps tok/s -> $v | KV: $kv"
  if [ "$v" = fits ]; then
    FIT=$c
    # tool-call smoke: one tool offered, a question that needs it
    jq -n '{messages:[{role:"user",content:"What is the weather in Hanoi right now? Use the tool."}],
            tools:[{type:"function",function:{name:"get_weather",description:"Current weather for a city",
                    parameters:{type:"object",properties:{city:{type:"string"}},required:["city"]}}}],
            tool_choice:"auto",max_tokens:512,seed:1,temperature:0.6,chat_template_kwargs:{enable_thinking:true}}' |
      curl -sS -m 600 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @- > "$RUN/toolcall.json"
    log "tool-call smoke: finish $(jq -r '.choices[0].finish_reason' "$RUN/toolcall.json"), tool_calls $(jq -c '[.choices[0].message.tool_calls[]? | {name:.function.name, arguments:.function.arguments}]' "$RUN/toolcall.json")"
  fi
  kill -INT $SRV; for _ in $(seq 60); do kill -0 $SRV 2>/dev/null || break; sleep 1; done; kill -0 $SRV 2>/dev/null && kill -TERM $SRV; wait $SRV 2>/dev/null; SRV=
  kill $VS 2>/dev/null; wait $VS 2>/dev/null; VS=
  [ -n "$FIT" ] && break; sleep 10
done
log "AGENT FIT DONE: $([ -n "$FIT" ] && echo "--moe-cache-mib $FIT" || echo "no cache setting fits")"
