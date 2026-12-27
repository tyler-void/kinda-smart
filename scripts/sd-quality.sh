#!/usr/bin/env bash
# Strata daily-readiness (S-D) item 2: do Strata's outputs track llama.cpp's on the same weights? Not a quality eval.
# The original UD-IQ4_XS files; the 12 short prompts of B-7 / B-10; temperature 0, thinking off, 128 tokens each.
#   S0 = Strata as fitted in B-10b (base-off profile, --spec 2, --vram-reserve-mib 1512), one request at a time
#   L  = llama.cpp 6a72ead, the daily config
# Each arm answers the 12 prompts twice (passes a and b) on one server start, so each engine is also compared with itself.
# Afterwards llama.cpp's tokenizer (from the running L server) counts the identical prefix in tokens; the comparison is
# scripts/compare-sd-quality.py. Usage: scripts/sd-quality.sh results/<run>
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: sd-quality.sh results/<run>}; URL=http://127.0.0.1:8080
LBIN=llama.cpp-6a72ead/build/bin/llama-server
MODEL=$(find models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/ -path '*UD-IQ4_XS/*-00001-of-00002.gguf' | head -1)
EPAT='engine/0\.1\.94-linux-x86_64-cuda-cuda13/strata --serve'
if pgrep -x 'llama-server|llama-bench' >/dev/null || pgrep -f "$EPAT" >/dev/null || ss -ltn | grep -q ':8080 '; then echo "STOP: a server is running"; exit 3; fi
[ -e "$RUN" ] && { echo "STOP: $RUN exists"; exit 3; }
mkdir -p "$RUN"; scripts/env-capture.sh > "$RUN/env.txt"
log() { echo "$(date -Is) $*" | tee -a "$RUN/test.log"; }
LFLAGS=(-m "$MODEL" --host 127.0.0.1 --port 8080 --no-ui -lv 4 -ngl 99 -c 32768 -fa on --lazy-mode on -ot per_layer_token_embd=CPU
  --load-mode mmap --moe-cache-mib 500 --moe-cache-cpu-share 0.98 -b 4096 -ub 4096 --n-cpu-moe 40)
PF=$RUN/profile-S0-r1512.json
jq '.args |= ( . as $a | [range(0; $a|length) as $i | select($a[$i] != "--vram-reserve-mib" and ($i == 0 or $a[$i-1] != "--vram-reserve-mib")) | $a[$i]]
      + ["--vram-reserve-mib", "1512"]) | .parallel = 1 | .port = 8080' models/strata/profiles/base-off.json > "$PF"
PROMPTS=$RUN/prompts.tsv
cat > "$PROMPTS" <<'EOF'
en	0	Explain how a bicycle stays upright.
en	1	Describe how coffee is roasted, from green beans to the cup.
en	2	Explain what a hash map is to a beginner, with an everyday example.
en	3	Why do leaves change colour in autumn? Explain the chemistry simply.
vi	0	Giải thích vì sao bầu trời có màu xanh.
vi	1	Viết một đoạn văn ngắn về Hà Nội vào mùa thu.
vi	2	Giải thích cách hoạt động của tủ lạnh cho học sinh cấp hai.
vi	3	Kể một câu chuyện ngắn về một con mèo đi lạc trong thành phố.
code	0	Write a Python function that checks whether a string is a palindrome, with two tests.
code	1	Write a Python function that merges two sorted lists, with tests.
code	2	Write a bash script that finds the ten largest files in a folder.
code	3	Write a JavaScript function that debounces another function, and explain it.
EOF
trap '[ -n "${SRV:-}" ] && kill -INT $SRV 2>/dev/null; kill ${VS:-} 2>/dev/null; wait 2>/dev/null' EXIT
# a crash leaves no core dump and no gdb backtrace (record 01MATS3PTN53W4M4QMRZBRZ70Y)
start() {  # arm
  if [ "$1" = L ]; then
    ( ulimit -c 0; GGML_NO_BACKTRACE=1 exec "$LBIN" "${LFLAGS[@]}" ) > "$RUN/server-L.log" 2>&1 & SRV=$!
  else
    ( ulimit -c 0; exec scripts/strata-env.sh strata serve --profile "$PF" --host 127.0.0.1 --port 8080 --parallel 1 --offline ) > "$RUN/server-S0.log" 2>&1 & SRV=$!
  fi
  nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits -lms 200 > "$RUN/vram-$1.log" & VS=$!
  local i; for i in $(seq 600); do
    if [ "$1" = L ]; then curl -sf -m 2 $URL/health >/dev/null && return 0
    else [ "$(curl -sf -m 2 $URL/health | jq -r '.loaded // false' 2>/dev/null)" = true ] && return 0; fi
    kill -0 $SRV 2>/dev/null || return 1; sleep 1
  done; return 1
}
stop() { kill -INT $SRV 2>/dev/null; local i; for i in $(seq 60); do kill -0 $SRV 2>/dev/null || break; sleep 1; done
  kill -0 $SRV 2>/dev/null && kill -TERM $SRV; wait $SRV 2>/dev/null; SRV=; sleep 3; kill $VS 2>/dev/null; wait $VS 2>/dev/null
  log "$1 stopped, peak VRAM $(sort -n "$RUN/vram-$1.log" | tail -1) MiB"; }
pass() {  # arm pass
  local kind k p
  while IFS=$'\t' read -r kind k p; do
    jq -n --arg p "$p" '{messages:[{role:"user",content:$p}],max_tokens:128,temperature:0,seed:1,cache_prompt:false,
        chat_template_kwargs:{enable_thinking:false}}' |
      curl -fsS -m 600 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @- |
      jq -c --arg arm "$1" --arg pass "$2" --arg kind "$kind" --argjson k "$k" \
        '{arm:$arm,pass:$pass,kind:$kind,k:$k,content:.choices[0].message.content,reasoning:(.choices[0].message.reasoning_content // ""),
          n:.usage.completion_tokens,finish:.choices[0].finish_reason}' >> "$RUN/outputs.jsonl" \
      || { log "ABORT: $1 pass $2 $kind $k failed"; exit 1; }
  done < "$PROMPTS"
  log "$1 pass $2 done"
}
log "S-D quality spot check | weights $(basename "$MODEL") | llama.cpp $(git -C llama.cpp-6a72ead rev-parse --short HEAD) | $(scripts/strata-env.sh strata --version 2>&1 | head -1 | sed "s#$PWD/#<project>/#g") | scripts $(git rev-parse --short HEAD)"
start S0 || { log "ABORT: S0 did not start"; exit 1; }; log "S0 loaded"; pass S0 a; pass S0 b; stop S0
SLOG=models/strata/xdg/data/strata/install/strata-qwen4-35b-a3b-ud-iq4_xs.log
grep -h 'ADAPT_FETCH' "$SLOG" | tail -1 | cut -c1-400 | sed "s#$PWD/#<project>/#g" | while IFS= read -r l; do log "S0 switches: $l"; done
sleep 10
start L || { log "ABORT: L did not start"; exit 1; }; log "L loaded"; pass L a; pass L b
# token ids of every output, from llama.cpp's tokenizer (the same GGUF vocabulary Strata reads)
while IFS= read -r line; do
  jq -n --argjson o "$line" '{content:$o.content}' | curl -fsS -m 60 $URL/tokenize -H 'Content-Type: application/json' -d @- |
    jq -c --argjson o "$line" '$o + {tokens:.tokens}' >> "$RUN/tokens.jsonl"
done < "$RUN/outputs.jsonl"
stop L
python3 -I scripts/compare-sd-quality.py "$RUN" | tee "$RUN/analysis.txt"
log "SD QUALITY DONE"
