#!/usr/bin/env bash
# Lean chat launcher: check that the machine has room for the model, then start scripts/chat.sh.
# Reads /proc, nvidia-smi, fincore and ps only. No sudo. Never stops or closes anything: it only suggests.
#
# Usage: scripts/launch.sh [uncensored|original] [--check] [--json] [--warm] [--allow-unreviewed-template]
#   --allow-unreviewed-template   start even if the model's chat template is not one reviewed below (see the note there)
#   --check   preflight only, start nothing
#   --json    preflight as JSON (implies --check), for a local web UI
#   --warm    after starting, read the model's first file into the page cache and report how much stayed
#
# Thresholds come from measurements in the project notes: full speed needs about 95% of the model's
# first file in page cache, and the daily config peaks at 5,008 MiB of VRAM (sampled every 200 ms).
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1

WHICH=uncensored; CHECK=; JSON=; WARM=; ALLOW_TEMPLATE=
for a in "$@"; do
  case $a in
    uncensored|original) WHICH=$a ;;
    --check) CHECK=1 ;;
    --json) JSON=1; CHECK=1 ;;
    --warm) WARM=1 ;;
    --allow-unreviewed-template) ALLOW_TEMPLATE=1 ;;
    *) echo "usage: scripts/launch.sh [uncensored|original] [--check] [--json] [--warm] [--allow-unreviewed-template]"; exit 1 ;;
  esac
done

UNC=$(ls models/uncensored/UD-IQ4_XS/*-00001-of-00002.gguf 2>/dev/null)
ORI=$(ls models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/*/UD-IQ4_XS/*-00001-of-00002.gguf 2>/dev/null)
if [ "$WHICH" = uncensored ]; then FILE=$UNC; OTHER=$ORI; else FILE=$ORI; OTHER=$UNC; fi
[ -n "$FILE" ] || { echo "model file for '$WHICH' not found (see the README)"; exit 1; }

GIB=1073741824
NEED_FRAC=95          # % of file 1 needed in page cache for full speed (measured)
MARGIN=$((2 * GIB))   # room left for the browser and the server's own memory
PEAK_VRAM=5008        # MiB, daily config (6a72ead, ub 4096, cache 500), 200 ms sampling (B-7, results/2026-12-27-b7-abba; B-12 at 1 s: 4996), total memory.used incl. the desktop's ~29 MiB
BASE_VRAM=29          # MiB the desktop holds on the NVIDIA GPU when nothing else runs

cached() { [ -n "$1" ] && fincore --bytes --noheadings --output RES "$1" 2>/dev/null | awk '{print $1+0}' || echo 0; }
gib() { awk -v b="$1" 'BEGIN{printf "%.1f", b/1073741824}'; }
meminfo() { awk -v k="$1:" '$1==k{print $2*1024}' /proc/meminfo; }

# ---------- chat template ----------
# A GGUF file carries its own chat template, which can hide instructions for AI agents (malicious repos on Hugging Face
# did this in 2026). Only templates read and checked by hand may start. Hash = scripts/gguf-template-sha.py, which covers
# every template key in the file. To add one: review the template text, then add its hash here.
REVIEWED_TEMPLATES=(
  f5e2f59f45f379230925177f29b753f3c2b0716a6b8df15a911c0f4bce34e651   # Unsloth Qwen4-35B-A3B UD-IQ4_XS; SC117's build has the same, 2026-12-18
)
TEMPLATE_SHA=$(python3 -I scripts/gguf-template-sha.py "$FILE" 2>/dev/null || echo unreadable)
TEMPLATE_OK=; for h in "${REVIEWED_TEMPLATES[@]}"; do [ "$TEMPLATE_SHA" = "$h" ] && TEMPLATE_OK=1; done

# ---------- model and page cache ----------
SIZE=$(stat -L -c %s "$FILE")
CACHED=$(cached "$FILE")
PCT=$(awk -v c="$CACHED" -v s="$SIZE" 'BEGIN{printf "%.0f", 100*c/s}')
OTHER_CACHED=$(cached "$OTHER")

# ---------- RAM ----------
AVAIL=$(meminfo MemAvailable)
SWAP_USED=$(( $(meminfo SwapTotal) - $(meminfo SwapFree) ))
ZRAM_REAL=0; for f in /sys/block/zram*/mm_stat; do [ -r "$f" ] && ZRAM_REAL=$(( ZRAM_REAL + $(awk '{print $3}' "$f") )); done
# MemAvailable already counts the model's cached pages as reclaimable, so the condition for keeping
# NEED_FRAC of file 1 in cache plus a margin is simply: MemAvailable >= NEED_FRAC% of the file + margin
TARGET=$(( SIZE * NEED_FRAC / 100 ))
ROOM_NEEDED=$(( TARGET + MARGIN ))
DEFICIT=$(( ROOM_NEEDED - AVAIL ))

# ---------- apps by PSS ----------
group() {
  case $1 in
    chromium|chrome*) echo Chromium ;;
    librewolf|Isolated*|WebExtensions|Web*|Privileged*|RDD*|Socket*|Utility*|forkserver) echo LibreWolf ;;
    firefox*) echo Firefox ;;
    Telegram|telegram*) echo Telegram ;;
    claude|node|node-*|bun|npm*) echo "Claude Code/node" ;;
    llama-server|llama-bench) echo llama-server ;;
    *) echo "$1" ;;
  esac
}
declare -A PSS
while read -r pid comm; do
  v=$(awk '/^Pss:/{print $2*1024}' "/proc/$pid/smaps_rollup" 2>/dev/null) || continue
  [ -n "$v" ] || continue
  g=$(group "$comm"); PSS[$g]=$(( ${PSS[$g]:-0} + v ))
done < <(ps -eo pid=,comm=)
APPS=$(for g in "${!PSS[@]}"; do echo "${PSS[$g]} $g"; done | sort -rn)
# apps never suggested for closing: this session, the desktop, the model itself
KEEP='^(llama-server|Claude Code/node|wayfire|kitty|qs|Xwayland|systemd.*|dbus.*|pipewire.*|wireplumber|sd-pam|expressvpn.*|postgres)$'
SUGGEST=; FREED=0
if [ "$DEFICIT" -gt 0 ]; then
  while read -r b g; do
    [ "$FREED" -ge "$DEFICIT" ] && break
    [[ $g =~ $KEEP ]] && continue
    SUGGEST="$SUGGEST${SUGGEST:+, }$g ($(gib "$b") GiB)"; FREED=$(( FREED + b ))
  done <<< "$APPS"
fi

# ---------- GPU ----------
read -r VTOTAL VRES VUSED VFREE < <(nvidia-smi --query-gpu=memory.total,memory.reserved,memory.used,memory.free --format=csv,noheader,nounits | tr -d ' ' | tr ',' ' ')
GPU_APPS=$(nvidia-smi --query-compute-apps=pid,process_name,used_memory --format=csv,noheader,nounits 2>/dev/null | tr -d ' ')
OURS_VRAM=$(echo "$GPU_APPS" | awk -F, '$2 ~ /llama-server$/ {s+=$3} END{print s+0}')
OTHER_GPU=$(echo "$GPU_APPS" | awk -F, 'NF==3 && $2 !~ /llama-server$/ {printf "%s%s (%s MiB)", (n++?", ":""), $2, $3}')
USABLE=$(( VTOTAL - VRES ))
VRAM_WITHOUT_OURS=$(( VUSED - OURS_VRAM ))
VRAM_ROOM=$(( USABLE - VRAM_WITHOUT_OURS ))
VRAM_NEED=$(( PEAK_VRAM - BASE_VRAM ))

# ---------- CPU over 3 s ----------
read -r LOAD1 LOAD5 _ < /proc/loadavg
declare -A T0
snap() { for s in /proc/[0-9]*/stat; do awk '{sub(/^[0-9]+ \(/,""); c=$0; sub(/\).*/,"",c); sub(/^[^)]*\) /,""); print c"\t"$12+$13}' "$s" 2>/dev/null; done; }
while IFS=$'\t' read -r c t; do T0[$c]=$(( ${T0[$c]:-0} + t )); done < <(snap)
sleep 3
declare -A T1
while IFS=$'\t' read -r c t; do T1[$c]=$(( ${T1[$c]:-0} + t )); done < <(snap)
HZ=$(getconf CLK_TCK)
CPU_TOP=$(for c in "${!T1[@]}"; do d=$(( T1[$c] - ${T0[$c]:-0} )); [ $d -gt 0 ] && echo "$d $c"; done | sort -rn | head -5 |
  awk -v hz="$HZ" '{c=$2; for(i=3;i<=NF;i++)c=c" "$i; printf "%s%s %.0f%%", (n++?", ":""), c, 100*$1/hz/3}')
CPU_OTHERS=$(for c in "${!T1[@]}"; do [[ $c =~ ^(llama-server|launch.sh|awk|sleep|bash|ps|cat|kworker/.*|ksoftirqd/.*|rcu.*|migration/.*|irq/.*|kswapd.*|kcompactd.*)$ ]] && continue; echo $(( T1[$c] - ${T0[$c]:-0} )); done |
  awk -v hz="$HZ" '{s+=$1} END{printf "%.0f", 100*s/hz/3}')

# ---------- server already running? ----------
RUNNING_MODEL=$(curl -sf -m 2 http://127.0.0.1:8080/v1/models 2>/dev/null | jq -r '.data[0].id // empty' 2>/dev/null)
PORT_BUSY=; ss -ltn | grep -q ':8080 ' && PORT_BUSY=1

# ---------- verdict ----------
LEVEL=green; REASON="room for the model, the GPU and the CPU"
if [ "$CPU_OTHERS" -ge 50 ]; then LEVEL=yellow; REASON="other programs use ${CPU_OTHERS}% of a core; replies will be slower"; fi
if [ -n "$OTHER_GPU" ]; then LEVEL=yellow; REASON="another program uses the NVIDIA GPU: $OTHER_GPU"; fi
if [ "$DEFICIT" -gt 0 ]; then LEVEL=yellow; REASON="RAM is $(gib "$DEFICIT") GiB short of the safety margin"; fi
if [ "$AVAIL" -lt "$TARGET" ]; then LEVEL=red; REASON="RAM is $(gib $(( TARGET - AVAIL ))) GiB short: the model will be read from disk while you chat"; fi
if [ -z "$TEMPLATE_OK" ]; then LEVEL=red; REASON="the model's chat template is not a reviewed one (sha256 ${TEMPLATE_SHA:0:16}): it could carry hidden instructions"; fi
if [ "$VRAM_ROOM" -lt "$VRAM_NEED" ]; then LEVEL=red; REASON="VRAM: $VRAM_ROOM MiB free for the model, it needs $VRAM_NEED MiB"; fi
case $RUNNING_MODEL in
  *abliterated*|*uncensored*) RUN_WHICH=uncensored ;;
  "") RUN_WHICH= ;;
  *) RUN_WHICH=original ;;
esac

# ---------- output ----------
if [ -n "$JSON" ]; then
  esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
  printf '{"template_sha256":"%s","template_reviewed":%s,' "$TEMPLATE_SHA" "$([ -n "$TEMPLATE_OK" ] && echo true || echo false)"
  printf '"model":"%s","file1_bytes":%s,"file1_cached_bytes":%s,"file1_cached_pct":%s,"other_model_cached_bytes":%s,' "$WHICH" "$SIZE" "$CACHED" "$PCT" "$OTHER_CACHED"
  printf '"mem_available_bytes":%s,"room_needed_bytes":%s,"swap_used_bytes":%s,"zram_real_bytes":%s,' "$AVAIL" "$ROOM_NEEDED" "$SWAP_USED" "$ZRAM_REAL"
  printf '"apps_pss_bytes":{%s},' "$(echo "$APPS" | head -8 | awk '{b=$1; $1=""; sub(/^ /,""); gsub(/"/,"\\\""); printf "%s\"%s\":%s", (n++?",":""), $0, b}')"
  printf '"suggest_close":"%s","vram_usable_mib":%s,"vram_used_mib":%s,"vram_room_mib":%s,"vram_needed_mib":%s,"other_gpu_apps":"%s",' "$(esc "$SUGGEST")" "$USABLE" "$VUSED" "$VRAM_ROOM" "$VRAM_NEED" "$(esc "$OTHER_GPU")"
  printf '"load1":%s,"cpu_others_pct":%s,"cpu_top":"%s","server_running":%s,"server_model":"%s","verdict":"%s","reason":"%s"}\n' "$LOAD1" "$CPU_OTHERS" "$(esc "$CPU_TOP")" "$([ -n "$PORT_BUSY" ] && echo true || echo false)" "$(esc "$RUN_WHICH")" "$LEVEL" "$(esc "$REASON")"
  exit 0
fi

C=; N=; if [ -t 1 ]; then case $LEVEL in green) C=$'\e[32m' ;; yellow) C=$'\e[33m' ;; *) C=$'\e[31m' ;; esac; N=$'\e[0m'; fi
echo "Model:   $WHICH  ($(basename "$FILE"))"
echo "         chat template: $([ -n "$TEMPLATE_OK" ] && echo "reviewed" || echo "NOT REVIEWED") (sha256 ${TEMPLATE_SHA:0:16})"
echo "         file 1 in RAM: $PCT% ($(gib "$CACHED") of $(gib "$SIZE") GiB); full speed needs about $NEED_FRAC%"
[ "$OTHER_CACHED" -gt $((GIB/2)) ] && echo "         the other model's file 1 also holds $(gib "$OTHER_CACHED") GiB of cache; it is dropped first when room is needed"
echo "RAM:     available $(gib "$AVAIL") GiB; needed $(gib "$ROOM_NEEDED") GiB ($NEED_FRAC% of file 1 = $(gib "$TARGET") + margin $(gib "$MARGIN"))"
echo "         swap used $(gib "$SWAP_USED") GiB, of which zram really takes $(gib "$ZRAM_REAL") GiB of RAM"
echo "Apps:    $(echo "$APPS" | head -6 | awk '{b=$1; $1=""; sub(/^ /,""); printf "%s%s %.1f", (n++?", ":""), $0, b/1073741824}') GiB (PSS)"
[ -n "${PSS[llama-server]:-}" ] && echo "         (llama-server's share is mostly the model file it has mapped, not extra memory)"
[ -n "$SUGGEST" ] && echo "         to make room, close: $SUGGEST"
echo "GPU:     $VRAM_ROOM MiB free for the model (usable $USABLE, used now $VUSED, of which the chat server $OURS_VRAM); the model needs $VRAM_NEED"
[ -n "$OTHER_GPU" ] && echo "         also on the GPU: $OTHER_GPU"
echo "CPU:     load $LOAD1 / $LOAD5; busiest over 3 s: $CPU_TOP"
[ -n "$PORT_BUSY" ] && echo "Server:  already running on :8080${RUN_WHICH:+, with the $RUN_WHICH model}"
echo "Verdict: ${C}${LEVEL}${N}: $REASON"

[ -n "$CHECK" ] && exit 0
if [ -z "$TEMPLATE_OK" ] && [ -z "$ALLOW_TEMPLATE" ]; then
  echo "Not starting: the chat template is not a reviewed one. Read it first, then add its hash to REVIEWED_TEMPLATES in this script,"
  echo "or start anyway with --allow-unreviewed-template (only without agent tools)."; exit 2
fi
if [ -n "$PORT_BUSY" ]; then echo "A chat server already answers on port 8080: not starting another. Open http://localhost:8080"; exit 0; fi

if [ "$LEVEL" = red ]; then read -r -p "Start chat? [y/N] " ans; [[ $ans =~ ^[Yy] ]] || exit 0
else read -r -p "Start chat? [Y/n] " ans; [[ -z $ans || $ans =~ ^[Yy] ]] || exit 0; fi

mkdir -p local/launch; LOG=local/launch/server-$(date +%Y%m%d-%H%M%S).log
scripts/chat.sh "$WHICH" > "$LOG" 2>&1 & SRV=$!
# stop the server too, not only the shell running chat.sh: a stop from outside reaches only this script
trap 'kill -INT $(pgrep -P $SRV) $SRV 2>/dev/null; wait $SRV 2>/dev/null' EXIT INT TERM
echo "Starting $WHICH chat (log: $LOG) ..."
for _ in $(seq 180); do curl -sf -m 2 http://127.0.0.1:8080/health >/dev/null && break; kill -0 $SRV 2>/dev/null || { echo "the server stopped:"; tail -5 "$LOG"; exit 1; }; sleep 1; done
echo "Ready: http://localhost:8080   (Ctrl+C here stops it)"

if [ -n "$WARM" ]; then
  echo "Warming: file 1 in RAM before $(( 100 * $(cached "$FILE") / SIZE ))%"
  cat "$FILE" > /dev/null
  NOW=$(cached "$FILE"); NPCT=$(( 100 * NOW / SIZE ))
  echo "         after $NPCT%"
  if [ "$NPCT" -lt 90 ]; then
    echo "         under 90%: about $(gib $(( TARGET - NOW ))) GiB of the model is still missing; available RAM is $(gib "$(meminfo MemAvailable)") GiB."
    echo "         One read rarely keeps everything; a few replies usually fill the rest if there is room."
  fi
fi

# first reply: decode speed and cache state, once
until grep -q '       eval time' "$LOG" 2>/dev/null; do kill -0 $SRV 2>/dev/null || exit 1; sleep 2; done
TPS=$(grep -m1 '       eval time' "$LOG" | grep -oE '[0-9.]+ tokens per second' | cut -d' ' -f1)
echo "First reply: $TPS tok/s; file 1 in RAM: $(( 100 * $(cached "$FILE") / SIZE ))%"
wait $SRV
