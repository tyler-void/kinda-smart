#!/usr/bin/env bash
# Spec §37 open point: does peak VRAM stay <= 5025 MiB when one conversation grows to ~30K tokens on the daily config?
# Original weights (D-006) on 6a72ead with the daily flags. One conversation, ~3K tokens of fixed text added per turn,
# 256-token replies, cache_prompt on (as a real chat). Per turn: context, speeds, peak VRAM (200 ms), RssAnon, swap.
# Speeds come from repeated reference text: they are not benchmark numbers.
# Usage: scripts/long-chat-test.sh results/<run>
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: long-chat-test.sh results/<run>}; LIMIT=5025; MAXCTX=31000; URL=http://127.0.0.1:8080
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
SWAP0=$(swap); log "text: $TEXT (sha256 $(sha256sum < "$TEXT" | cut -c1-16)), 11,000 bytes per turn | swap at start: $SWAP0 MiB | scripts $(git rev-parse --short HEAD)"
printf 'turn\tcontext_tokens\tnew_prompt_tokens\tprefill_tps\tdecode_tps\tpeak_vram_mib\trss_anon_mib\tswap_mib\n' | tee "$RUN/turns.tsv"
MSG="$RUN/messages.json"; echo '[]' > "$MSG"; ctx=0; t=0
while :; do
  t=$((t+1)); chunk=$(tail -c +$(( (t-1)*11000 + 1 )) "$TEXT" | head -c 11000)
  [ -n "$chunk" ] || { log "text exhausted"; break; }
  [ $(( ctx + 3200 + 256 )) -gt $MAXCTX ] && { log "next turn would pass ~$MAXCTX tokens: stopping at $ctx"; break; }
  jq --arg c "$chunk" '. + [{role:"user",content:("Here is part of a document.\n\n"+$c+"\n\nSummarise this part in two sentences.")}]' "$MSG" > "$MSG.tmp" && mv "$MSG.tmp" "$MSG"
  nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits -lms 200 > "$RUN/vram-$t.log" & vs=$!
  jq -n --slurpfile m "$MSG" '{messages:$m[0],max_tokens:256,ignore_eos:true,temperature:0,cache_prompt:true,chat_template_kwargs:{enable_thinking:false}}' |
    curl -fsS -m 600 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @- > "$RUN/reply-$t.json" || { log "ABORT: turn $t failed"; exit 1; }
  sleep 1; kill $vs; wait $vs 2>/dev/null; vs=
  peak=$(sort -n "$RUN/vram-$t.log" | tail -1); anon=$(awk '/^RssAnon/{printf "%d", $2/1024}' /proc/$srv/status); sw=$(swap)
  read -r pn cn pps dps < <(jq -r '.timings|"\(.prompt_n) \(.cache_n // 0) \(.prompt_per_second) \(.predicted_per_second)"' "$RUN/reply-$t.json")
  ctx=$(( pn + cn + $(jq -r '.timings.predicted_n' "$RUN/reply-$t.json") ))
  jq --slurpfile r "$RUN/reply-$t.json" '. + [{role:"assistant",content:$r[0].choices[0].message.content}]' "$MSG" > "$MSG.tmp" && mv "$MSG.tmp" "$MSG"
  printf '%d\t%d\t%d\t%.0f\t%.1f\t%d\t%d\t%d\n' $t $ctx $pn $pps $dps $peak $anon $sw | tee -a "$RUN/turns.tsv"
  [ "$peak" -gt $LIMIT ] && { log "FLAG: turn $t peaked at $peak MiB, over $LIMIT: stopping"; break; }
  [ $(( sw - SWAP0 )) -gt 500 ] && { log "ABORT: swap grew by $(( sw - SWAP0 )) MiB"; break; }
  sleep 5
done
grep -E 'does not match expectation' "$RUN/server.log" | sed 's/^[0-9.]* //' | sort | uniq -c | tee -a "$RUN/test.log"
kill -INT $srv; wait $srv 2>/dev/null; trap - EXIT
grep -E 'llama_moe_cache: ubatch <= 8' "$RUN/server.log" | sed 's/^[0-9.]* //' | tee -a "$RUN/test.log"
awk -F'\t' 'NR>1{if($6>m)m=$6; c=$2} END{printf "max context %d tokens, peak VRAM %d MiB (limit 5025)\n", c, m}' "$RUN/turns.tsv" | tee -a "$RUN/test.log"
log "LONG CHAT DONE"
