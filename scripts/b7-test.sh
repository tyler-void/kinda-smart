#!/usr/bin/env bash
# Spec §36 B-7: a drafter on the B-12 winner. The rules were written before the run, in the ops notes
# ("B-7 rules"): fit order, DFlash2 n-max pick, arms, mirrored ABBA, decision rule.
# Original weights (D-006), llama.cpp 6a72ead, the daily flags, chat.sh sampling with thinking on.
#   Phase 1, fit: per drafter arm, the first setting whose peak VRAM on the 10.7K prompt is <= 5025 MiB:
#            (0) ub 4096 with a 512 draft ubatch, cache 500 -> 0 in 100 MiB steps (amendment 2026-12-26);
#            (1) ub 4096, cache 500 -> 0; (2) ub 2048, cache 900 -> 0; (3) the draft on the CPU (-devd none), cache 500 -> 0.
#   Phase 2, DFlash2 n-max: one block each at 3, 5, 7 with the fitted setting; the highest pooled decode goes on.
#   Phase 3, mirrored ABBA: a b c d d c b a.
# Usage: scripts/b7-test.sh results/<run>
#   DRY=1        print the plan and the command lines, start nothing
#   FIT_FROM=results/<run>  ABBA only (amendment 2026-12-27): take the fitted settings from that run's test.log, skip the
#                fit and n-max phases; one unmeasured warm-up first. Guard on harm, not growth (see monitor()).
#   ORDER="e b b e"  block order (default "a b c d d c b a"); arm e = the daily config with cache 0 and no drafter
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: b7-test.sh results/<run>}; LIMIT=5025; URL=http://127.0.0.1:8080; DRY=${DRY:-0}; FIT_FROM=${FIT_FROM:-}
ORDER=${ORDER:-a b c d d c b a}
BIN=llama.cpp-6a72ead/build/bin/llama-server; DRAFT=models/dflash2/Qwen4-35B-A3B-DFlash2-Q8_0.gguf
MODEL=$(find models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/ -path '*UD-IQ4_XS/*-00001-of-00002.gguf' | head -1)
[ -n "$MODEL" ] && [ -f "$DRAFT" ] || { echo "STOP: model or draft missing"; exit 3; }
if [ "$DRY" != 1 ]; then
  if pgrep -x 'librewolf|chromium|firefox|Telegram|telegram-deskto|btop' >/dev/null; then echo "STOP: close the browsers, Telegram and btop first"; exit 3; fi
  if pgrep -x 'llama-server|llama-bench' >/dev/null || ss -ltn | grep -q ':8080 '; then echo "STOP: a llama.cpp server is running"; exit 3; fi
  [ -e "$RUN" ] && { echo "STOP: $RUN exists"; exit 3; }
  mkdir -p "$RUN"; scripts/env-capture.sh > "$RUN/env.txt"
  scripts/preflight.sh "$RUN" || { echo "STOP: preflight failed, see $RUN/preflight.txt"; exit 4; }
else RUN=$(mktemp -d); fi
log() { echo "$(date -Is) $*" | tee -a "$RUN/test.log"; }
swap() { free -m | awk '/^Swap:/{print $3}'; }
LONG=$RUN/long-prompt.txt; head -c 40000 llama.cpp/docs/build.md > "$LONG"   # the B-12 10.7K prompt
PROMPTS=$RUN/prompts.tsv   # kind, k, text; k=0 is each kind's warm-up and is left out of every mean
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
SAMPLING='temperature:1.0,top_p:0.95,top_k:20,min_p:0.0,cache_prompt:false,chat_template_kwargs:{enable_thinking:true}'

# a setting: ub:cache:drafter:nmax:place:dub   drafter none|mtp|dflash2, place gpu|cpu, dub = draft ubatch (0 = the target's)
flags() {
  local ub cache dr nm place dub; IFS=: read -r ub cache dr nm place dub <<< "$1"
  F=(-m "$MODEL" --host 127.0.0.1 --port 8080 --no-ui -lv 4 -ngl 99 -c 32768 -fa on --lazy-mode on -ot per_layer_token_embd=CPU
     --load-mode mmap --moe-cache-mib "$cache" --moe-cache-cpu-share 0.98 -b "$ub" -ub "$ub" --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0)
  case $dr in
    none) F+=(--n-cpu-moe 40) ;;
    mtp) F+=(--n-cpu-moe 41 --spec-type draft-mtp --spec-draft-n-max "$nm") ;;
    dflash2) F+=(--n-cpu-moe 40 -md "$DRAFT" --spec-type draft-dflash2 --spec-draft-n-max "$nm") ;;
  esac
  [ "$dr" != none ] && [ "$place" = cpu ] && F+=(-devd none)
  [ "$dr" != none ] && [ "${dub:-0}" != 0 ] && F+=(--spec-draft-n-ubatch "$dub")
  return 0
}
SWAP0=$(swap)
start() {  # name setting: starts the server and the samplers; returns 1 if it did not come up
  local n=$1; flags "$2"; echo "$n	${F[*]}" >> "$RUN/cmd.txt"
  # no core dump and no gdb backtrace if it crashes (record 01MATS3PTN53W4M4QMRZBRZ70Y)
  ( ulimit -c 0; GGML_NO_BACKTRACE=1 exec "$BIN" "${F[@]}" ) > "$RUN/server-$n.log" 2>&1 & SRV=$!
  scripts/sample.sh "$RUN" $SRV "$n" & SMP=$!
  monitor "$n" $SRV & MON=$!
  nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits -lms 200 > "$RUN/vram-$n.log" & VS=$!
  for _ in $(seq 240); do curl -sf -m 2 $URL/health >/dev/null && return 0; kill -0 $SRV 2>/dev/null || break; sleep 1; done
  return 1
}
stop() {  # name: stops the server, prints peak VRAM (200 ms) and the drafter lines of its log
  local n=$1; kill -INT $SRV 2>/dev/null; wait $SRV 2>/dev/null; kill $VS 2>/dev/null; wait $VS 2>/dev/null; wait $SMP 2>/dev/null; wait $MON 2>/dev/null; SRV=
  MEMSUM=$(awk -F, 'NR>1{i+=$2; o+=$3; if(NR==2||$5<f)f=$5; e=$6} NR==2{s=$6} END{printf "swap %d -> %d MiB (%+d), swap-in %d MiB, swap-out %d MiB, MemFree min %d MiB", s, e, e-s, i, o, f}' "$RUN/mem-$n.csv")
  PEAK=$(sort -n "$RUN/vram-$n.log" | tail -1); PEAK=${PEAK:-0}
  INFO="sharing: $(grep -q 'not sharing them' "$RUN/server-$n.log" && echo 'not shared (MoE cache borrows)' || echo 'no line') | compute buffers: $(grep -oE '(CUDA0|CPU|CUDA_Host) compute buffer size = +[0-9.]+ MiB' "$RUN/server-$n.log" | sed -E 's/ compute buffer size = +/ /' | tr '\n' ',' | sed 's/,$//') | $(grep -oE 'allocating [0-9.]+ MiB on device 0: cudaMalloc failed: out of memory' "$RUN/server-$n.log" | head -1)"
}
trap '[ -n "${SRV:-}" ] && kill -INT $SRV 2>/dev/null; kill ${VS:-} 2>/dev/null; wait 2>/dev/null' EXIT
# Guard on harm, not growth (amendment 2026-12-27): every second, while the server runs. Stops the server and leaves
# $RUN/harm on sustained swap-in above 50 MiB/s for 10 s, MemAvailable below 4 GiB, or swap used above 4 GiB.
# Logs per second: swap-in and swap-out MiB (pswpin / pswpout, 4 KiB pages), MemAvailable, MemFree, swap used.
monitor() {
  local n=$1 pid=$2 pi0 po0 pi po av fr sw in out hi=0 why t=0
  read -r pi0 po0 < <(awk '/^pswpin /{i=$2} /^pswpout /{o=$2} END{print i, o}' /proc/vmstat)
  echo "t,swapin_mib,swapout_mib,avail_mib,free_mib,swap_mib" > "$RUN/mem-$n.csv"
  echo "0,0,0,$(awk '/^MemAvailable/{a=$2} /^MemFree/{f=$2} END{printf "%d,%d", a/1024, f/1024}' /proc/meminfo),$(swap)" >> "$RUN/mem-$n.csv"
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1; t=$((t+1))
    read -r pi po < <(awk '/^pswpin /{i=$2} /^pswpout /{o=$2} END{print i, o}' /proc/vmstat)
    read -r av fr < <(awk '/^MemAvailable/{a=$2} /^MemFree/{f=$2} END{printf "%d %d", a/1024, f/1024}' /proc/meminfo)
    sw=$(swap); in=$(( (pi - pi0) * 4 / 1024 )); out=$(( (po - po0) * 4 / 1024 )); pi0=$pi; po0=$po
    echo "$t,$in,$out,$av,$fr,$sw" >> "$RUN/mem-$n.csv"
    if [ "$in" -gt 50 ]; then hi=$((hi + 1)); else hi=0; fi
    why=
    [ $hi -ge 10 ] && why="swap-in above 50 MiB/s for 10 s"
    [ "$av" -lt 4096 ] && why="MemAvailable $av MiB, below 4 GiB"
    [ "$sw" -gt 4096 ] && why="swap used $sw MiB, above 4 GiB"
    if [ -n "$why" ]; then
      echo "$n: $why" > "$RUN/harm"; kill -INT "$pid" 2>/dev/null
      for _ in $(seq 20); do kill -0 "$pid" 2>/dev/null || return; sleep 1; done; kill -TERM "$pid" 2>/dev/null; return
    fi
  done
}
guard() {  # stops the test if the monitor found harm
  [ -f "$RUN/harm" ] && { log "ABORT $1: $(cat "$RUN/harm")"; exit 2; }
  return 0
}
long_req() { jq -n --rawfile p "$LONG" "{messages:[{role:\"user\",content:(\"Summarise this text.\\n\\n\"+\$p)}],max_tokens:64,seed:1,$SAMPLING}" |
  curl -fsS -m 600 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @-; }

probe() {  # name setting: 10.7K prompt and one short reply; sets PEAK (0 if it did not load)
  # LOADED: 0 did not load, 1 both requests answered, 2 loaded but a request failed (counts as not fitting)
  local n=$1 ok=1; BSWAP0=$(swap)
  if start "$n" "$2"; then
    long_req > /dev/null || { log "probe $n: long prompt failed"; ok=0; }
    jq -n "{messages:[{role:\"user\",content:\"Explain how a bicycle stays upright.\"}],max_tokens:128,seed:1,$SAMPLING}" |
      curl -fsS -m 300 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @- > /dev/null || { log "probe $n: short reply failed"; ok=0; }
    guard "probe $n"; stop "$n"; LOADED=$([ $ok = 1 ] && echo 1 || echo 2)
  else stop "$n"; PEAK=0; LOADED=0; fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$n" "$2" "$LOADED" "$PEAK" "$INFO" >> "$RUN/fit.tsv"
  log "probe $n [$2]: $(case $LOADED in 1) echo "peak VRAM $PEAK MiB$([ "$PEAK" -gt $LIMIT ] && echo ' (over)')";; 2) echo "a request failed, peak VRAM $PEAK MiB";; *) echo 'did not load';; esac) | $INFO"
  sleep 10
}
fit() {  # arm drafter nmax: prints the first setting that fits, or nothing
  local arm=$1 dr=$2 nm=$3 c s
  for c in 500 400 300 200 100 0; do s=4096:$c:$dr:$nm:gpu:512; probe "fit-$arm-s0-dub512-c$c" "$s"; [ $LOADED = 1 ] && [ "$PEAK" -le $LIMIT ] && { FIT=$s; return; }; done
  for c in 500 400 300 200 100 0; do s=4096:$c:$dr:$nm:gpu:0; probe "fit-$arm-ub4096-c$c" "$s"; [ $LOADED = 1 ] && [ "$PEAK" -le $LIMIT ] && { FIT=$s; return; }; done
  for c in 900 800 700 600 500 400 300 200 100 0; do s=2048:$c:$dr:$nm:gpu:0; probe "fit-$arm-ub2048-c$c" "$s"; [ $LOADED = 1 ] && [ "$PEAK" -le $LIMIT ] && { FIT=$s; return; }; done
  for c in 500 400 300 200 100 0; do s=4096:$c:$dr:$nm:cpu:0; probe "fit-$arm-cpu-c$c" "$s"; [ $LOADED = 1 ] && [ "$PEAK" -le $LIMIT ] && { FIT=$s; return; }; done
  FIT=
}
block() {  # label arm setting: one measured block
  local n=$1 arm=$2 s=$3 kind k p
  BSWAP0=$(swap); log "block $n ($arm) start [$s] | swap at start $BSWAP0 MiB"
  start "$n" "$s" || { stop "$n"; log "ABORT block $n: the server did not start | $INFO"; exit 1; }
  while IFS=$'\t' read -r kind k p; do
    jq -n --arg p "$p" --argjson seed $(( 1000 + k )) "{messages:[{role:\"user\",content:\$p}],max_tokens:384,seed:\$seed,$SAMPLING}" |
      curl -fsS -m 600 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @- |
      jq -c --arg b "$n" --arg arm "$arm" --arg s "$s" --arg kind "$kind" --argjson k "$k" \
        '{block:$b,arm:$arm,setting:$s,kind:$kind,k:$k,n:.timings.predicted_n,tps:.timings.predicted_per_second,prompt_n:.timings.prompt_n,draft_n:(.timings.draft_n // 0),draft_n_accepted:(.timings.draft_n_accepted // 0),finish:.choices[0].finish_reason}' >> "$RUN/requests.jsonl" \
      || { guard "block $n"; log "ABORT block $n: request $kind $k failed"; exit 1; }
    guard "block $n"
  done < "$PROMPTS"
  long_req | jq -c --arg b "$n" --arg arm "$arm" '{block:$b,arm:$arm,prompt_n:.timings.prompt_n,prompt_tps:.timings.prompt_per_second}' >> "$RUN/long.jsonl" \
    || { guard "block $n"; log "ABORT block $n: long prompt failed"; exit 1; }
  guard "block $n"; stop "$n"
  log "block $n done, peak VRAM $PEAK MiB$([ "$PEAK" -gt $LIMIT ] && echo " FLAG over $LIMIT"), $(grep -oE 'ubatch <= 8: .*hit rate = [0-9.]+%' "$RUN/server-$n.log" | tail -1) | $INFO | $MEMSUM"
  sleep 15
}

fitted() {  # arm: the setting the earlier run fitted (empty if it dropped the arm)
  grep -oE "FIT $1: [0-9]+:[0-9]+:[a-z0-9]+:[0-9]+:(gpu|cpu):[0-9]+" "$FIT_FROM/test.log" | tail -1 | sed "s/^FIT $1: //"
}
if [ -n "$FIT_FROM" ] && ! [ -f "$FIT_FROM/test.log" ]; then echo "STOP: $FIT_FROM/test.log not found"; exit 3; fi
if [ "$DRY" = 1 ]; then
  [ -n "$FIT_FROM" ] && echo "fits from $FIT_FROM: b [$(fitted b)] c [$(fitted c)] d [$(fitted d)]"; echo "order: $ORDER"
  for s in 4096:500:none:0:gpu:0 4096:300:mtp:2:gpu:512 2048:900:mtp:3:gpu:0 4096:500:dflash2:7:cpu:0; do flags "$s"; echo "[$s] $BIN ${F[*]}"; done
  echo "prompts: $(wc -l < "$PROMPTS"), long prompt $(wc -c < "$LONG") bytes"; rm -rf "$RUN"; exit 0
fi
log "B-7 | model $(basename "$MODEL") | draft $(sha256sum < "$DRAFT" | cut -c1-16) | build $(git -C llama.cpp-6a72ead rev-parse --short HEAD) | scripts $(git rev-parse --short HEAD) | uptime $(awk '{printf "%d", $1/60}' /proc/uptime) min | RAM available $(awk '/^MemAvailable/{printf "%d", $2/1024}' /proc/meminfo) MiB | swap $SWAP0 MiB"
A=4096:500:none:0:gpu:0; E=4096:0:none:0:gpu:0
if [ -n "$FIT_FROM" ]; then
  B=$(fitted b); C=$(fitted c); D=$(fitted d)
  log "fits from $FIT_FROM: b [${B:-dropped}] c [${C:-dropped}] d [${D:-dropped}]; fit and n-max phases skipped"
else
  fit b mtp 2; B=$FIT; log "FIT b: ${B:-none, arm dropped}"
  fit c mtp 3; C=$FIT; log "FIT c: ${C:-none, arm dropped}"
  fit d dflash2 7; D=$FIT; log "FIT d: ${D:-none, arm dropped}"
fi
if [ -n "$D" ] && [ -z "$FIT_FROM" ]; then
  best=; bt=0
  for nm in 3 5 7; do
    s=$(echo "$D" | awk -F: -v nm=$nm '{print $1":"$2":"$3":"nm":"$5":"$6}'); block "nmax-$nm" "d-nmax$nm" "$s"
    t=$(jq -s --arg b "nmax-$nm" '[.[]|select(.block==$b and .k>0).tps]|add/length' "$RUN/requests.jsonl")
    log "n-max $nm: pooled decode $(printf %.2f "$t") tok/s"
    if awk -v t="$t" -v b="$bt" 'BEGIN{exit !(t>b)}'; then best=$s; bt=$t; fi
  done
  D=$best; log "PICK d: [$D] (highest pooled decode, $(printf %.2f "$bt") tok/s)"
fi
# one unmeasured warm-up (amendment 2026-12-27): the daily config, the 10.7K prompt and one short reply
log "warm-up start [$A] | swap $(swap) MiB"
start warmup "$A" || { stop warmup; log "ABORT warm-up: the server did not start"; exit 1; }
long_req > /dev/null || { guard warm-up; log "ABORT warm-up: long prompt failed"; exit 1; }
jq -n "{messages:[{role:\"user\",content:\"Explain how a bicycle stays upright.\"}],max_tokens:128,seed:1,$SAMPLING}" |
  curl -fsS -m 300 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @- > /dev/null || { guard warm-up; log "ABORT warm-up: short reply failed"; exit 1; }
guard warm-up; stop warmup; log "warm-up done (not measured), peak VRAM $PEAK MiB | $MEMSUM"; sleep 15
i=0
for arm in $ORDER; do
  case $arm in a) s=$A;; b) s=$B;; c) s=$C;; d) s=$D;; e) s=$E;; *) log "ABORT: unknown arm $arm in ORDER"; exit 3;; esac
  [ -n "$s" ] || continue
  i=$((i+1)); block "$i-$arm" "$arm" "$s"
done
log "B7 DONE"
