#!/usr/bin/env bash
# Dev-mode test (Tyler, 2026-12-27): can Strata S0 serve as a dev-mode engine beside VS Code and a dev loop, no browser?
# Original weights (D-006). Rules: ops notes, "Dev-mode test rules".
#   S0 = Strata 0.2.44 (engine 0.1.94), lookup drafting only (--spec 2), --vram-reserve-mib 1512, --conversation-cache-mib 1024
#   L  = llama.cpp 6a72ead, the daily config
# Blocks S0 then L, each B-10b's (12 prompts at chat.sh sampling, thinking on, then the 10.7K and 28K prompts), while
# scripts/devflow-loop.sh runs keyline's unit tests then ruff, over and over, through both blocks.
# Gate before S0: MemAvailable >= 24 GiB and the GPU rule (each NVIDIA context besides the compositor's <= 64 MiB, VRAM in
# use <= 60 MiB). A failed gate: S0 is not started and loses by default; L still runs. A harm stop in S0: L still runs.
# Usage: scripts/sd-dev-test.sh results/<run>     DRY=1 prints the plan only
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: b10b-test.sh results/<run>}; LIMIT=5025; SPIKE_LIMIT=5725; URL=http://127.0.0.1:8080; DRY=${DRY:-0}; ORDER=${ORDER:-S0 L}; CONV=${CONV:-1024}; S0R=1512; MEMGATE=24576
DEVP=${DEVP:-$HOME/Documents/Projects/keyline}
LBIN=llama.cpp-6a72ead/build/bin/llama-server
MODEL=$(find models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/ -path '*UD-IQ4_XS/*-00001-of-00002.gguf' | head -1)
P=models/strata/profiles; EPAT='engine/0\.1\.94-linux-x86_64-cuda-cuda13/strata --serve'; SLOG=models/strata/xdg/data/strata/install/strata-qwen4-35b-a3b-ud-iq4_xs.log
for f in "$MODEL" $P/base-off.json $P/base-mtp.json $P/base-df2.json; do [ -f "$f" ] || { echo "STOP: $f missing"; exit 3; }; done
if [ "$DRY" != 1 ]; then
  if pgrep -x 'llama-server|llama-bench|strata' >/dev/null || pgrep -f "$EPAT" >/dev/null || ss -ltn | grep -q ':8080 '; then echo "STOP: a server is running"; exit 3; fi
  [ -e "$RUN" ] && { echo "STOP: $RUN exists"; exit 3; }
  mkdir -p "$RUN"; scripts/env-capture.sh > "$RUN/env.txt"
  APPS=1 scripts/preflight.sh "$RUN" || { echo "STOP: preflight failed, see $RUN/preflight.txt"; exit 4; }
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
isL() { [ "$1" = L ] || [ "$1" = Lk ]; }

profile() {  # arm reserve [extra arg]: writes $RUN/profile-<arm>-r<reserve>[<extra>].json from the arm's base, prints its path
  local arm=$1 r=$2 x=${3:-} base out    # every arm keeps setup's --spec (the native pack refuses to start without one)
  case $arm in S0) base=$P/base-off.json;; S1) base=$P/base-mtp.json;; S2) base=$P/base-df2.json;; esac
  out=$RUN/profile-$arm-r$r${x}.json
  jq --argjson r "$r" --arg x "$x" --arg conv "$CONV" '
    def drop(f): . as $a | [range(0; $a|length) as $i | select($a[$i] != f and ($i == 0 or $a[$i-1] != f)) | $a[$i]];
    .args |= ((drop("--vram-reserve-mib") | drop("--conversation-cache-mib")) + ["--vram-reserve-mib", ($r|tostring)]
              + ["--conversation-cache-mib", $conv] + (if $x == "" then [] else [$x] end))
    | .parallel = 1 | .port = 8080' "$base" > "$out"
  echo "$out"
}
# a crash leaves no core dump and no gdb backtrace (record 01MATS3PTN53W4M4QMRZBRZ70Y)
start() {  # name arm [reserve] [extra arg]: starts L or Strata plus the samplers; returns 1 if it did not come up
  local n=$1 arm=$2 r=${3:-} x=${4:-} pf t0
  LOGOFF=$(stat -c %s "$SLOG" 2>/dev/null || echo 0)
  apps_sampler "$n" & APS=$!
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
gpu_gate() {  # name: before Strata starts (spec §39; Tyler 2026-12-27): each context besides the compositor <= 64 MiB, VRAM in use <= 60
  local ctx big vt
  ctx=$(scripts/gpu-contexts.sh); big=$(echo "$ctx" | awk '$4 > 64' | grep .); vt=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits)
  if [ -n "$big" ] || [ "$vt" -gt 60 ]; then log "ABORT $1 not started (spec §39): VRAM in use $vt MiB (cap 60), contexts: $(echo "$ctx" | tr '\n' ';')"; return 1; fi
  log "§39 gate before $1: VRAM in use $vt MiB (cap 60), contexts besides the compositor: $(echo "$ctx" | tr '\n' ';')"
}
apps_sampler() {  # name: the apps' RSS/PSS every 2 s while a block runs
  echo "t,browsers_procs,browsers_rss_mib,browsers_pss_mib,telegram_procs,telegram_rss_mib,telegram_pss_mib,vscode_procs,vscode_rss_mib,vscode_pss_mib" > "$RUN/apps-$1.csv"
  local t=0; while :; do
    echo "$(scripts/apps-mem.sh) | $(scripts/vscode-mem.sh)" | awk -v t=$t '{gsub(/[|,]/," "); print t","$2","$5","$8","$11","$14","$17","$19","$22","$25}' >> "$RUN/apps-$1.csv"; sleep 2; t=$((t+2))
  done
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
  kill $VS ${APS:-} 2>/dev/null; wait $VS 2>/dev/null; wait ${APS:-} 2>/dev/null; [ -n "${SMP:-}" ] && wait $SMP 2>/dev/null; wait $MON 2>/dev/null; SRV=
  [ -f "$SLOG" ] && tail -c +$((LOGOFF + 1)) "$SLOG" > "$RUN/engine-$n.log" 2>/dev/null
  PEAK=$(sort -n "$RUN/vram-$n.log" | tail -1); PEAK=${PEAK:-0}
  read -r SPIKE STEADY < <(awk -v k="${LOADIDX:-999999999}" 'NR<=k{if($1>a)a=$1} NR>k{if($1>b)b=$1} END{print a+0, b+0}' "$RUN/vram-$n.log")
  MEMSUM=$(awk -F, 'NR>1{i+=$2; o+=$3; if(NR==2||$5<f)f=$5; e=$6} NR==2{s=$6} END{printf "swap %d -> %d MiB (%+d), swap-in %d MiB, swap-out %d MiB, MemFree min %d MiB", s, e, e-s, i, o, f}' "$RUN/mem-$n.csv")
}
# the apps sampler loops until killed: the trap stops it too, or the final wait never returns (2026-12-27, first S-D 3 run)
trap '[ -n "${SRV:-}" ] && kill -INT $SRV 2>/dev/null; [ -n "${ENG:-}" ] && kill -INT $ENG 2>/dev/null; kill ${VS:-} ${APS:-} ${DEV:-} 2>/dev/null; wait 2>/dev/null' EXIT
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
block() {  # label arm [reserve]
  local n=$1 arm=$2 r=${3:-} kind k p which
  log "block $n GPU contexts at the start: $(scripts/gpu-contexts.sh | tr '\n' ';') VRAM in use $(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits) MiB"
  log "block $n ($arm${r:+, reserve $r}) start | swap $(swap) MiB | MemAvailable $(awk '/^MemAvailable/{printf "%d", $2/1024}' /proc/meminfo) MiB | $(scripts/apps-mem.sh) | $(scripts/vscode-mem.sh)"
  log "block $n window start_ms=$(date +%s%3N)"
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
  log "block $n GPU contexts at the end: $(scripts/gpu-contexts.sh | tr '\n' ';')"
  log "block $n window end_ms=$(date +%s%3N)"
  log "block $n apps at the end: $(scripts/apps-mem.sh) | $(scripts/vscode-mem.sh) | MemAvailable min $(awk -F, 'NR>1{if(m==""||$4<m)m=$4} END{print m}' "$RUN/mem-$n.csv") MiB"
  log "block $n done, peak VRAM $PEAK MiB, loading spike $SPIKE, steady $STEADY$([ "$STEADY" -gt $LIMIT ] && echo " FLAG steady over $LIMIT")$([ "$SPIKE" -gt $SPIKE_LIMIT ] && echo " FLAG spike over $SPIKE_LIMIT")${why:+ FLAG not itself: $why} | page cache MiB (shard 1, shard 2) $SH0-> $(shards)| $MEMSUM"
  sleep 15
}

if [ "$DRY" = 1 ]; then
  echo "S0: strata serve --parallel 1 | $(jq -r '.args|join(" ")' "$(profile S0 $S0R)" | sed "s#$PWD/#<project>/#g")"
  echo "L: $LBIN ${LFLAGS[*]}"
  echo "dev loop: $DEVP (unit tests then ruff) | gate: MemAvailable >= $MEMGATE MiB + GPU rule | now: $(free -m | awk '/^Mem:/{print "available "$7" MiB"}') | $(scripts/vscode-mem.sh)"
  echo "order: $ORDER | prompts $(wc -l < "$PROMPTS") | long prompts $(wc -c < "$LONG10") / $(wc -c < "$LONG28") bytes | apps now: $(scripts/apps-mem.sh)"; rm -rf "$RUN"; exit 0
fi
log "Dev-mode test | weights $(basename "$MODEL") | llama.cpp $(git -C llama.cpp-6a72ead rev-parse --short HEAD) | $(scripts/strata-env.sh strata --version 2>&1 | head -1 | sed "s#$PWD/#<project>/#g") | scripts $(git rev-parse --short HEAD) | swap $(swap) MiB | dev project $(basename "$DEVP") $(git -C "$DEVP" rev-parse --short HEAD)"
declare -A R; R[S0]=$S0R
cleanup_block() { [ -n "${SRV:-}" ] && { kill -INT $SRV 2>/dev/null; for _ in $(seq 60); do kill -0 $SRV 2>/dev/null || break; sleep 1; done; kill -0 $SRV 2>/dev/null && kill -TERM $SRV; }
  [ -n "${ENG:-}" ] && kill -0 $ENG 2>/dev/null && { sleep 10; kill -0 $ENG 2>/dev/null && kill -TERM $ENG; }
  kill ${VS:-} ${APS:-} ${SMP:-} ${MON:-} 2>/dev/null; wait 2>/dev/null; }
scripts/devflow-loop.sh "$DEVP" "$RUN/devloop.csv" & DEV=$!
log "dev loop started (pid $DEV) on $(basename "$DEVP"): unit tests then ruff, repeatedly; start_ms=$(date +%s%3N)"
sleep 30   # one or two loop steps before the first block
i=0
for arm in $ORDER; do
  i=$((i+1)); n="$i-$arm"
  if [ "$arm" = S0 ]; then
    log "gate before $n: free -m: $(free -m | awk '/^Mem:/{printf "total %d used %d free %d shared %d buff/cache %d available %d", $2,$3,$4,$5,$6,$7} /^Swap:/{printf " | swap used %d of %d", $3, $2}') | $(scripts/vscode-mem.sh) | $(scripts/apps-mem.sh)"
    av=$(awk '/^MemAvailable/{printf "%d", $2/1024}' /proc/meminfo)
    if [ "$av" -lt $MEMGATE ]; then log "GATE FAILED before $n: MemAvailable $av MiB < $MEMGATE: S0 not started, S0 loses by default"; continue; fi
    gpu_gate "$n" || { log "GATE FAILED before $n: the GPU rule: S0 not started, S0 loses by default"; continue; }
    log "gate passed before $n: MemAvailable $av MiB >= $MEMGATE"
  fi
  ( trap cleanup_block EXIT; block "$n" "$arm" "$(isL "$arm" || echo "${R[$arm]}")" ); rc=$?
  if [ $rc != 0 ]; then log "block $n ended early (exit $rc)$( [ -f "$RUN/harm" ] && echo ": $(cat "$RUN/harm")")"; [ -f "$RUN/harm" ] && mv "$RUN/harm" "$RUN/harm-$n"; sleep 30; fi
done
kill -TERM $DEV 2>/dev/null; for _ in $(seq 60); do kill -0 $DEV 2>/dev/null || break; sleep 1; done
log "dev loop stopped: end_ms=$(date +%s%3N) | $(tail -n +2 "$RUN/devloop-git.txt" 2>/dev/null; head -1 "$RUN/devloop-git.txt" 2>/dev/null)"
log "DEV TEST DONE"
