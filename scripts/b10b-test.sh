#!/usr/bin/env bash
# Spec §36 B-10b, the rerun of B-10: Strata against llama.cpp on byte-identical weights (Unsloth UD-IQ4_XS, D-006).
# Rules: ops notes, "B-10 rules" and "B-10b rules" (the latter win where they differ).
#   L  = llama.cpp 6a72ead, the daily config, no drafter
#   Lk = L + llama.cpp's prompt-lookup drafting, no draft model (--spec-type ngram-simple, lookup 3 tokens, drafts up to
#        12), shaped like S0's lookup (--suffix-draft 3, --lookup-max-t 12): the same kind, not the same algorithm
#   S0 = Strata 0.2.44 (engine 0.1.94), no draft model: --spec 2, the native pack's minimum, as setup wrote it; it drafts
#        by prompt lookup only ("suffix drafts", --suffix-draft 3 by default), seen in one launch on 2026-12-27
#   S1 = Strata with its MTP draft layer       S2 = Strata with its DFlash2 drafter (both keep prompt lookup too)
# Every S arm: one request at a time (strata serve --parallel 1), context 32,768, bound to 127.0.0.1, --offline, all of
# Strata's folders inside the project (scripts/strata-env.sh).
# Fit, two tiers for every arm, L included (VRAM sampled every 200 ms, split at the sample where the server says it is
# loaded): steady peak (after loaded) <= 5025 MiB AND loading spike (up to loaded) <= 5725 MiB, every request answered
# (the 10.7K and 28K prompts and one short reply). L and Lk get one probe each (no reserve); L failing stops the run,
# Lk failing drops Lk. S arms start at setup's --vram-reserve-mib; steady over: raise it by
# the overshoot rounded up to 100 MiB, then by 100 MiB at a time; give up above 4,000 MiB.
# An arm must still be itself: S1 without its draft layer, S2 without DFlash2, or any S arm with 0 expert-cache slots
# is dropped, not fitted. A startup error that is not about VRAM drops the arm at once instead of stepping the reserve.
# One extra probe, S1 at reserve 512 with --no-capture (no CUDA graph replay), is recorded and never used.
# Then one unmeasured warm-up (L) and mirrored blocks L Lk S0 S1 S2 S2 S1 S0 Lk L. Guard on harm, not growth (as B-7).
# Usage: scripts/b10b-test.sh results/<run>        DRY=1 prints the plan only
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: b10b-test.sh results/<run>}; LIMIT=5025; SPIKE_LIMIT=5725; URL=http://127.0.0.1:8080; DRY=${DRY:-0}; ORDER=${ORDER:-L Lk S0 S1 S2 S2 S1 S0 Lk L}
LBIN=llama.cpp-6a72ead/build/bin/llama-server
MODEL=$(find models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/ -path '*UD-IQ4_XS/*-00001-of-00002.gguf' | head -1)
P=models/strata/profiles; EPAT='engine/0\.1\.94-linux-x86_64-cuda-cuda13/strata --serve'; SLOG=models/strata/xdg/data/strata/install/strata-qwen4-35b-a3b-ud-iq4_xs.log
for f in "$MODEL" $P/base-off.json $P/base-mtp.json $P/base-df2.json; do [ -f "$f" ] || { echo "STOP: $f missing"; exit 3; }; done
if [ "$DRY" != 1 ]; then
  if pgrep -x 'llama-server|llama-bench|strata' >/dev/null || pgrep -f "$EPAT" >/dev/null || ss -ltn | grep -q ':8080 '; then echo "STOP: a server is running"; exit 3; fi
  [ -e "$RUN" ] && { echo "STOP: $RUN exists"; exit 3; }
  mkdir -p "$RUN"; scripts/env-capture.sh > "$RUN/env.txt"
  scripts/preflight.sh "$RUN" || { echo "STOP: preflight failed, see $RUN/preflight.txt"; exit 4; }
else RUN=$(mktemp -d); fi
log() { echo "$(date -Is) $*" | tee -a "$RUN/test.log"; }
swap() { free -m | awk '/^Swap:/{print $3}'; }
LONG10=$RUN/long10-prompt.txt; head -c 40000 llama.cpp/docs/build.md > "$LONG10"              # the B-12 10.7K prompt
LONG28=$RUN/long28-prompt.txt; head -c 95065 llama.cpp/tools/server/README.md > "$LONG28"     # results/2026-12-26-oneshot28k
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
SAMPLING='temperature:1.0,top_p:0.95,top_k:20,min_p:0.0,cache_prompt:false,chat_template_kwargs:{enable_thinking:true}'
LFLAGS=(-m "$MODEL" --host 127.0.0.1 --port 8080 --no-ui -lv 4 -ngl 99 -c 32768 -fa on --lazy-mode on -ot per_layer_token_embd=CPU
  --load-mode mmap --moe-cache-mib 500 --moe-cache-cpu-share 0.98 -b 4096 -ub 4096 --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0 --n-cpu-moe 40)
# --spec-draft-n-max does not cap ngram-simple (6a72ead common/arg.cpp:4319, common/speculative.cpp:3096): size-m does
LKFLAGS=("${LFLAGS[@]}" --spec-type ngram-simple --spec-ngram-simple-size-n 3 --spec-ngram-simple-size-m 12)
isL() { [ "$1" = L ] || [ "$1" = Lk ]; }

profile() {  # arm reserve [extra arg]: writes $RUN/profile-<arm>-r<reserve>[<extra>].json from the arm's base, prints its path
  local arm=$1 r=$2 x=${3:-} base out    # every arm keeps setup's --spec (the native pack refuses to start without one)
  case $arm in S0) base=$P/base-off.json;; S1) base=$P/base-mtp.json;; S2) base=$P/base-df2.json;; esac
  out=$RUN/profile-$arm-r$r${x}.json
  jq --argjson r "$r" --arg x "$x" '
    def drop(f): . as $a | [range(0; $a|length) as $i | select($a[$i] != f and ($i == 0 or $a[$i-1] != f)) | $a[$i]];
    .args |= (drop("--vram-reserve-mib") + ["--vram-reserve-mib", ($r|tostring)] + (if $x == "" then [] else [$x] end))
    | .parallel = 1 | .port = 8080' "$base" > "$out"
  echo "$out"
}
# a crash leaves no core dump and no gdb backtrace (record 01MATS3PTN53W4M4QMRZBRZ70Y)
start() {  # name arm [reserve] [extra arg]: starts L or Strata plus the samplers; returns 1 if it did not come up
  local n=$1 arm=$2 r=${3:-} x=${4:-} pf t0
  LOGOFF=$(stat -c %s "$SLOG" 2>/dev/null || echo 0)
  if isL "$arm"; then
    local fl=("${LFLAGS[@]}"); [ "$arm" = Lk ] && fl=("${LKFLAGS[@]}")
    echo "$n	$LBIN ${fl[*]}" >> "$RUN/cmd.txt"
    ( ulimit -c 0; GGML_NO_BACKTRACE=1 exec "$LBIN" "${fl[@]}" ) > "$RUN/server-$n.log" 2>&1 & SRV=$!
  else
    pf=$(profile "$arm" "$r" "$x"); echo "$n	strata serve --profile $pf --host 127.0.0.1 --port 8080 --parallel 1 --offline | args: $(jq -r '.args|join(" ")' "$pf")" >> "$RUN/cmd.txt"
    ( ulimit -c 0; exec scripts/strata-env.sh strata serve --profile "$pf" --host 127.0.0.1 --port 8080 --parallel 1 --offline ) > "$RUN/server-$n.log" 2>&1 & SRV=$!
  fi
  nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits -lms 200 > "$RUN/vram-$n.log" & VS=$!
  monitor "$n" $SRV & MON=$!
  ENG=; SMP=
  # Strata's /health says "ok" while it loads; its "loaded" field says when the model is in (llama-server: ok = loaded)
  ready() { if isL "$arm"; then curl -sf -m 2 $URL/health >/dev/null; else [ "$(curl -sf -m 2 $URL/health | jq -r '.loaded // false' 2>/dev/null)" = true ]; fi; }
  for t0 in $(seq 900); do ready && break; kill -0 $SRV 2>/dev/null || break; sleep 1; done
  LOADED=0; LOADIDX=
  if ready; then LOADED=1; LOADIDX=$(wc -l < "$RUN/vram-$n.log"); fi   # VRAM samples up to here = loading, after = steady
  printf '%s\t%s\t%s\n' "$n" "$LOADED" "${LOADIDX:-}" >> "$RUN/loaded.tsv"
  # the engine's main thread may not be named "strata" (B-10 found none by name): find it by its command line
  ENG=$(isL "$arm" && echo $SRV || pgrep -n -f "$EPAT"); [ -n "$ENG" ] && { scripts/sample.sh "$RUN" "$ENG" "$n" & SMP=$!; }
  [ $LOADED = 1 ] && proc_note "$n" "$arm"
  [ $LOADED = 1 ]
}
proc_note() {  # name arm: the process name, once for L and once for the first S arm that loads
  local k=P_$(isL "$2" && echo L || echo S)
  [ -n "${!k:-}" ] && return; printf -v "$k" 1
  log "process ($2, $1): pid ${ENG:-?} comm=$(cat /proc/${ENG:-0}/comm 2>/dev/null) exe=$(readlink /proc/${ENG:-0}/exe 2>/dev/null | sed "s#$PWD/#<project>/#")$(isL "$2" || echo " | control (strata serve): pid $SRV comm=$(cat /proc/$SRV/comm 2>/dev/null)")"
}
shards() { local f; for f in "$MODEL" "${MODEL/00001-of/00002-of}"; do fincore -b -n -o RES "$(readlink -f "$f")" | awk '{printf "%d ", $1/1048576}'; done; }
stop() {  # name: stops the server (and Strata's engine), prints peak VRAM and memory summary; copies Strata's engine log
  local n=$1 i
  kill -INT $SRV 2>/dev/null
  for i in $(seq 60); do kill -0 $SRV 2>/dev/null || break; sleep 1; done
  kill -0 $SRV 2>/dev/null && kill -TERM $SRV 2>/dev/null; wait $SRV 2>/dev/null
  if [ -n "${ENG:-}" ] && [ "$ENG" != "$SRV" ]; then
    for i in $(seq 30); do kill -0 $ENG 2>/dev/null || break; sleep 1; done
    kill -0 $ENG 2>/dev/null && { log "note: engine $ENG still running after the server stopped; sending SIGTERM"; kill -TERM $ENG; sleep 5; }
  fi
  kill $VS 2>/dev/null; wait $VS 2>/dev/null; [ -n "${SMP:-}" ] && wait $SMP 2>/dev/null; wait $MON 2>/dev/null; SRV=
  [ -f "$SLOG" ] && tail -c +$((LOGOFF + 1)) "$SLOG" > "$RUN/engine-$n.log" 2>/dev/null
  PEAK=$(sort -n "$RUN/vram-$n.log" | tail -1); PEAK=${PEAK:-0}
  read -r SPIKE STEADY < <(awk -v k="${LOADIDX:-999999999}" 'NR<=k{if($1>a)a=$1} NR>k{if($1>b)b=$1} END{print a+0, b+0}' "$RUN/vram-$n.log")
  MEMSUM=$(awk -F, 'NR>1{i+=$2; o+=$3; if(NR==2||$5<f)f=$5; e=$6} NR==2{s=$6} END{printf "swap %d -> %d MiB (%+d), swap-in %d MiB, swap-out %d MiB, MemFree min %d MiB", s, e, e-s, i, o, f}' "$RUN/mem-$n.csv")
}
trap '[ -n "${SRV:-}" ] && kill -INT $SRV 2>/dev/null; [ -n "${ENG:-}" ] && kill -INT $ENG 2>/dev/null; kill ${VS:-} 2>/dev/null; wait 2>/dev/null' EXIT
# guard on harm, not growth (B-7 amendment 2026-12-27): swap-in > 50 MiB/s for 10 s, MemAvailable < 4 GiB, swap > 4 GiB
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
guard() { [ -f "$RUN/harm" ] && { log "ABORT $1: $(cat "$RUN/harm")"; exit 2; }; return 0; }
long_req() {  # file: one long prompt, a 64-token reply
  jq -n --rawfile p "$1" "{messages:[{role:\"user\",content:(\"Summarise this text.\\n\\n\"+\$p)}],max_tokens:64,seed:1,$SAMPLING}" |
    curl -fsS -m 1200 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @-; }
short_req() { jq -n "{messages:[{role:\"user\",content:\"Explain how a bicycle stays upright.\"}],max_tokens:128,seed:1,$SAMPLING}" |
  curl -fsS -m 600 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @-; }
route_note() {  # name: the route lines of the first S start that loaded
  [ -n "${ROUTE_DONE:-}" ] && return; ROUTE_DONE=1
  grep -h -i -E 'route|q4_lite|q4-lite|strata_on_main|engine [0-9]|geometry|shape' "$RUN/server-$1.log" "$RUN/engine-$1.log" 2>/dev/null | sed "s#$PWD/#<project>/#g" | head -8 | while IFS= read -r l; do log "route line: $l"; done
}

identity() {  # name arm: prints why the arm is not itself (empty = it is)
  local e="$RUN/engine-$1.log"; isL "$2" && return
  grep -qE -- '-> 0 slots|0-slot expert cache' "$e" && { echo "0 expert-cache slots"; return; }
  case $2 in
    S0) grep -qE 'mtp: draft layer loaded|DFlash2 drafter on' "$e" && echo "a draft model was loaded";;
    S1) grep -q 'without the draft layer' "$e" && { echo "runs without the draft layer"; return; }
        grep -q 'mtp: draft layer loaded' "$e" || echo "no draft layer loaded";;
    S2) grep -q 'DFlash2 drafter on' "$e" || echo "DFlash2 not on";;
  esac
}
vram_error() {  # name: 0 if the start or request failure reads as a VRAM shortage
  grep -hv 'engine started:' "$RUN/server-$1.log" "$RUN/engine-$1.log" 2>/dev/null | tail -n 40 |
    grep -qiE 'out of memory|cudaErrorMemoryAllocation|cudaMalloc|short of GPU memory|not enough (GPU|V)RAM|VRAM .*(short|too small)'
}
probe() {  # name arm reserve [extra]: sets OK, VERDICT (fits|steady over|spike over|dropped: <why>|vram error) and the peaks
  local n=$1 arm=$2 r=$3 x=${4:-} why; OK=1
  if start "$n" "$arm" "$r" "$x"; then
    long_req "$LONG10" > /dev/null || OK=0; guard "probe $n"
    long_req "$LONG28" > /dev/null || OK=0; guard "probe $n"
    short_req > /dev/null || OK=0; guard "probe $n"
  else OK=0; fi
  stop "$n"; ! isL "$arm" && [ $LOADED = 1 ] && route_note "$n"
  why=$(identity "$n" "$arm")
  if [ -n "$why" ]; then VERDICT="dropped: $why"
  elif [ $OK = 0 ]; then
    if vram_error "$n"; then VERDICT="vram error"
    else VERDICT="dropped: $([ $LOADED = 1 ] && echo 'a request failed' || echo 'startup error'), not about VRAM: $(grep -hv 'engine started:' "$RUN/engine-$n.log" "$RUN/server-$n.log" 2>/dev/null | grep -v '^\s*$' | tail -1 | sed "s#$PWD/#<project>/#g" | cut -c1-240)"; fi
  elif [ "$STEADY" -gt $LIMIT ]; then VERDICT="steady over"
  elif [ "$SPIKE" -gt $SPIKE_LIMIT ]; then VERDICT="spike over"
  else VERDICT=fits; fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$n" "$arm" "${r:--}" "$OK" "$SPIKE" "$STEADY" "$VERDICT" "${x:-}" >> "$RUN/fit.tsv"
  log "probe $n: loading spike $SPIKE MiB (cap $SPIKE_LIMIT), steady $STEADY MiB (limit $LIMIT) -> $VERDICT | $MEMSUM"
  sleep 10
}
fit() {  # arm: sets FITR to the fitted reserve, or empty, and FITWHY
  local arm=$1 r; r=$(jq -r '.args as $a | [range(0; $a|length) | select($a[.] == "--vram-reserve-mib")] | if length > 0 then $a[.[0] + 1] else "700" end' $P/base-off.json)
  FITR=; FITWHY="above 4000 MiB"
  while [ "$r" -le 4000 ]; do
    probe "fit-$arm-r$r" "$arm" "$r"
    case $VERDICT in
      fits) FITR=$r; return;;
      dropped:*) FITWHY=${VERDICT#dropped: }; return;;
    esac
    if [ "$VERDICT" = "steady over" ] && [ -z "${stepped:-}" ]; then r=$(( r + ( (STEADY - LIMIT + 99) / 100 ) * 100 )); stepped=1; else r=$(( r + 100 )); fi
  done
}
block() {  # label arm [reserve]
  local n=$1 arm=$2 r=${3:-} kind k p which
  log "block $n ($arm${r:+, reserve $r}) start | swap $(swap) MiB"
  SH0=$(shards)
  start "$n" "$arm" "$r" || { stop "$n"; guard "block $n"; log "ABORT block $n: the server did not start"; exit 1; }
  while IFS=$'\t' read -r kind k p; do
    jq -n --arg p "$p" --argjson seed $(( 1000 + k )) "{messages:[{role:\"user\",content:\$p}],max_tokens:384,seed:\$seed,$SAMPLING}" |
      curl -fsS -m 900 $URL/v1/chat/completions -H 'Content-Type: application/json' -d @- |
      jq -c --arg b "$n" --arg arm "$arm" --arg kind "$kind" --argjson k "$k" \
        '{block:$b,arm:$arm,kind:$kind,k:$k,n:.timings.predicted_n,tps:.timings.predicted_per_second,prompt_n:.timings.prompt_n,draft_n:(.timings.draft_n // 0),draft_n_accepted:(.timings.draft_n_accepted // 0),finish:.choices[0].finish_reason}' >> "$RUN/requests.jsonl" \
      || { guard "block $n"; log "ABORT block $n: request $kind $k failed"; exit 1; }
    guard "block $n"
  done < "$PROMPTS"
  for which in 10 28; do
    f=$LONG10; [ $which = 28 ] && f=$LONG28
    long_req "$f" | jq -c --arg b "$n" --arg arm "$arm" --arg w "$which" '{block:$b,arm:$arm,prompt:("\($w)K"),prompt_n:.timings.prompt_n,prompt_tps:.timings.prompt_per_second,n:.timings.predicted_n,draft_n:(.timings.draft_n // 0),draft_n_accepted:(.timings.draft_n_accepted // 0)}' >> "$RUN/long.jsonl" \
      || { guard "block $n"; log "ABORT block $n: the ${which}K prompt failed"; exit 1; }
    guard "block $n"
  done
  stop "$n"; why=$(identity "$n" "$arm")
  log "block $n done, peak VRAM $PEAK MiB, loading spike $SPIKE, steady $STEADY$([ "$STEADY" -gt $LIMIT ] && echo " FLAG steady over $LIMIT")$([ "$SPIKE" -gt $SPIKE_LIMIT ] && echo " FLAG spike over $SPIKE_LIMIT")${why:+ FLAG not itself: $why} | page cache MiB (shard 1, shard 2) $SH0-> $(shards)| $MEMSUM"
  sleep 15
}

if [ "$DRY" = 1 ]; then
  echo "L: $LBIN ${LFLAGS[*]}"; echo "Lk: L + ${LKFLAGS[*]:${#LFLAGS[@]}}"
  for a in S0 S1 S2; do echo "$a: strata serve --parallel 1 | $(jq -r '.args|join(" ")' "$(profile $a 512)" | sed "s#$PWD/#<project>/#g")"; done
  echo "extra: S1 --no-capture | $(jq -r '.args|join(" ")' "$(profile S1 512 --no-capture)" | grep -oE -- '--vram-reserve-mib.*')"
  echo "order: $ORDER | prompts $(wc -l < "$PROMPTS") | long prompts $(wc -c < "$LONG10") / $(wc -c < "$LONG28") bytes"; rm -rf "$RUN"; exit 0
fi
log "B-10b | weights $(basename "$MODEL") | llama.cpp $(git -C llama.cpp-6a72ead rev-parse --short HEAD) | $(scripts/strata-env.sh strata --version 2>&1 | head -1 | sed "s#$PWD/#<project>/#g") | scripts $(git rev-parse --short HEAD) | swap $(swap) MiB"
declare -A R
probe fit-L L ""
[ "$VERDICT" = fits ] || { log "ABORT: L, the reference, does not meet the two-tier rule ($VERDICT)"; exit 1; }
log "FIT L: the daily config, loading spike $SPIKE MiB, steady $STEADY MiB"
probe fit-Lk Lk ""; [ "$VERDICT" = fits ] && R[Lk]=daily
log "FIT Lk: $([ "$VERDICT" = fits ] && echo "the daily config + ngram-simple, loading spike $SPIKE MiB, steady $STEADY MiB" || echo "none, arm dropped ($VERDICT)")"
for a in S0 S1 S2; do unset stepped; fit $a; R[$a]=$FITR; log "FIT $a: $([ -n "$FITR" ] && echo "--vram-reserve-mib $FITR" || echo "none, arm dropped ($FITWHY)")"; done
probe nocap-S1-r512 S1 512 --no-capture; log "NO-CAPTURE probe (recorded, not used): S1 reserve 512 --no-capture -> $VERDICT"
[ -n "${R[S0]:-}${R[S1]:-}${R[S2]:-}" ] || { log "B10b DONE: no Strata arm fits, no blocks run"; exit 0; }
log "warm-up start (L, not measured)"
start warmup L || { stop warmup; log "ABORT warm-up: the server did not start"; exit 1; }
long_req "$LONG10" > /dev/null || { guard warm-up; log "ABORT warm-up: long prompt failed"; exit 1; }
short_req > /dev/null || { guard warm-up; log "ABORT warm-up: short reply failed"; exit 1; }
guard warm-up; stop warmup; log "warm-up done (not measured), peak VRAM $PEAK MiB | $MEMSUM"; sleep 15
i=0
for arm in $ORDER; do
  if [ "$arm" != L ] && [ -z "${R[$arm]:-}" ]; then continue; fi
  i=$((i+1)); block "$i-$arm" "$arm" "$(isL "$arm" || echo "${R[$arm]}")"
done
log "B10b DONE"
