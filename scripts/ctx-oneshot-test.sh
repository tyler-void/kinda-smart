#!/usr/bin/env bash
# One fresh ~28K-token prompt in a single message on the daily config (original weights, 6a72ead): the case the
# growing-conversation check did not cover. Peak VRAM every 200 ms, compute-buffer warnings with their sizes,
# RssAnon and swap. Stops: VRAM over 5025 MiB is flagged; swap +500 MiB since the start aborts.
# Usage: scripts/ctx-oneshot-test.sh results/<run> [target tokens, default 28000]
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: ctx-oneshot-test.sh results/<run> [tokens]}; TARGET=${2:-28000}; LIMIT=5025; URL=http://127.0.0.1:8080
if pgrep -x 'librewolf|chromium|firefox|Telegram|telegram-deskto|btop' >/dev/null; then echo "STOP: close the browsers, Telegram and btop first"; exit 3; fi
if pgrep -x 'llama-server|llama-bench' >/dev/null || ss -ltn | grep -q ':8080 '; then echo "STOP: a llama.cpp server is running"; exit 3; fi
[ -e "$RUN" ] && { echo "STOP: $RUN exists"; exit 3; }
MODEL=$(ls models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/*/UD-IQ4_XS/*-00001-of-00002.gguf) || exit 1
TEXT=llama.cpp/tools/server/README.md
mkdir -p "$RUN"; scripts/env-capture.sh > "$RUN/env.txt"
swap() { free -m | awk '/^Swap:/{print $3}'; }
log() { echo "$(date -Is) $*" | tee -a "$RUN/test.log"; }
cmd=(llama.cpp-6a72ead/build/bin/llama-server -m "$MODEL" --host 127.0.0.1 --port 8080 --no-ui -lv 4 -ngl 99 -c 32768 -fa on
  --lazy-mode on -ot per_layer_token_embd=CPU --n-cpu-moe 40 --load-mode mmap --moe-cache-mib 500 --moe-cache-cpu-share 0.98 -b 4096 -ub 4096)
echo "${cmd[*]}" > "$RUN/cmd.txt"
"${cmd[@]}" > "$RUN/server.log" 2>&1 & srv=$!
vs=; trap 'kill $vs 2>/dev/null; kill -INT $srv 2>/dev/null; wait $srv 2>/dev/null' EXIT
for _ in $(seq 240); do curl -sf -m 2 $URL/health >/dev/null && break; kill -0 $srv 2>/dev/null || break; sleep 1; done
curl -sf -m 2 $URL/health >/dev/null || { log "ABORT: the server did not start"; exit 1; }
# size the text to TARGET tokens with the server's own tokenizer
bytes=$(( TARGET * 33 / 10 ))
for _ in 1 2 3 4 5; do
  n=$(head -c $bytes "$TEXT" | jq -Rs '{content:.}' | curl -fsS -m 60 $URL/tokenize -H 'Content-Type: application/json' -d @- | jq '.tokens|length')
  [ $(( n - TARGET )) -le 150 ] && [ $(( TARGET - n )) -le 150 ] && break
  bytes=$(( bytes * TARGET / n ))
done
SWAP0=$(swap); log "text: first $bytes bytes of $TEXT (sha256 of file $(sha256sum < "$TEXT" | cut -c1-16)) = $n tokens | swap at start: $SWAP0 MiB | VRAM at idle: $(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits) MiB | scripts $(git rev-parse --short HEAD)"
nvidia-smi --query-gpu=timestamp,memory.used --format=csv,noheader,nounits -lms 200 > "$RUN/vram.log" & vs=$!
( while kill -0 $srv 2>/dev/null; do echo "$(date +%s) $(awk '/^RssAnon/{print $2}' /proc/$srv/status 2>/dev/null) $(swap)"; sleep 1; done ) > "$RUN/mem.log" & mw=$!
head -c $bytes "$TEXT" | jq -Rs '{messages:[{role:"user",content:("Here is a document.\n\n"+.+"\n\nSummarise it in three sentences.")}],max_tokens:256,temperature:0,cache_prompt:false,chat_template_kwargs:{enable_thinking:false}}' |
  curl -fsS -m 900 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @- > "$RUN/reply.json" || log "request failed"
sleep 1; kill $vs $mw 2>/dev/null; wait $vs 2>/dev/null; vs=
peak=$(awk -F', ' '$2>m{m=$2} END{print m+0}' "$RUN/vram.log"); anon=$(awk '$2>m{m=$2} END{printf "%d", m/1024}' "$RUN/mem.log"); sw=$(awk '$3>m{m=$3} END{print m+0}' "$RUN/mem.log")
jq -r '.timings|"prompt \(.prompt_n) tokens at \(.prompt_per_second|floor) tok/s, reply \(.predicted_n) tokens at \(.predicted_per_second*10|floor/10) tok/s"' "$RUN/reply.json" 2>/dev/null | tee -a "$RUN/test.log"
log "peak VRAM $peak MiB (limit $LIMIT)$([ "$peak" -gt $LIMIT ] && echo ' FLAG over the limit') | peak RssAnon $anon MiB | peak swap $sw MiB ($(( sw - SWAP0 )) MiB above the start)"
[ $(( sw - SWAP0 )) -gt 500 ] && log "FLAG: swap grew by more than 500 MiB"
kill -INT $srv; wait $srv 2>/dev/null; trap - EXIT
grep -E 'does not match expectation|compute buffer size' "$RUN/server.log" | sed 's/^[0-9.]* //' | sort | uniq -c | tee -a "$RUN/test.log"
log "ONESHOT DONE"
