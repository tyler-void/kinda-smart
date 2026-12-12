#!/usr/bin/env bash
# AC-3 (spec §32): one N=40 block with page-cache snapshots. Snapshot A, unmeasured warm-up, B, measured block, C.
# Usage: POSITION="..." AC="on|off" scripts/ac3-block.sh results/<run> [cold]     (CHECK=1: only run the checks)
#   cold: block 1 only; refuses unless the machine booted less than 20 minutes ago and swap is unused
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: ac3-block.sh results/<run> [cold]}; MODE=${2:-}
: "${POSITION:?set POSITION, e.g. \"nearer the air conditioner (moved 2026-12-12)\"}" "${AC:?set AC=on or AC=off}"
if pgrep -x 'librewolf|chromium|firefox|Telegram|telegram-deskto|btop' >/dev/null; then echo "STOP: a browser, Telegram or btop is running"; exit 3; fi
if pgrep -x 'llama-server|llama-bench' >/dev/null; then echo "STOP: a llama.cpp process is running"; exit 3; fi
if [ "$MODE" = cold ]; then
  up=$(cut -d. -f1 /proc/uptime); [ "$up" -lt 1200 ] || { echo "STOP: booted $((up/60)) minutes ago, not a cold boot"; exit 3; }
  [ "$(free -m | awk '/^Swap:/{print $3}')" = 0 ] || { echo "STOP: swap is already used"; exit 3; }
fi
[ -e "$RUN" ] && { echo "STOP: $RUN exists"; exit 3; }
[ -z "${CHECK:-}" ] || { echo "checks pass; nothing started"; exit 0; }
MODEL=$(ls models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/*/UD-IQ4_XS/*-00001-of-00002.gguf) || exit 1
SHARDS=("$MODEL" "${MODEL/00001-of/00002-of}")
mkdir -p "$RUN"
say() { echo "$(date -Is) $*" | tee -a "$RUN/ac3.log"; }
{
  scripts/env-capture.sh
  printf '\n== AC-3\n'; echo "mode: ${MODE:-warm}  scripts: $(git rev-parse --short HEAD)"
  echo "booted: $(uptime -s)  uptime at start: $(cut -d' ' -f1 /proc/uptime) s"
  echo "laptop position: $POSITION"; echo "air conditioner: $AC"
  echo "thp enabled: $(cat /sys/kernel/mm/transparent_hugepage/enabled)"; echo "thp defrag: $(cat /sys/kernel/mm/transparent_hugepage/defrag)"
  echo "models filesystem: $(findmnt -no FSTYPE,OPTIONS -T models)"
  dev=$(basename "$(findmnt -no SOURCE -T models)"); disk=$(lsblk -no PKNAME "/dev/$dev" | head -1)
  echo "models disk: $disk  read_ahead_kb: $(cat "/sys/block/$disk/queue/read_ahead_kb")"
} > "$RUN/env.txt"
watcher=; trap 'kill $watcher 2>/dev/null' EXIT; trap 'exit 130' INT TERM
echo "epoch,file_huge_kib,file_pmd_mapped_kib,cached_kib" > "$RUN/hugepages.csv"
while :; do awk -v t="$(date +%s)" '/^FileHugePages/{h=$2} /^FilePmdMapped/{p=$2} /^Cached/{c=$2} END{print t","h","p","c}' /proc/meminfo; sleep 5; done >> "$RUN/hugepages.csv" & watcher=$!

say "snapshot A"; scripts/pagecache-snapshot.sh "$RUN/snap-A" "${SHARDS[@]}" | tee -a "$RUN/ac3.log"
warm=(llama.cpp/build/bin/llama-bench -m "$MODEL" -ngl 99 -ncmoe 40 -fa on -lm mmap -lzm on
  -ot per_layer_token_embd=CPU -d 4096 -p 512 -n 128 -r 1 --delay 30 -o jsonl)
echo "${warm[*]} > $RUN/warmup.jsonl" | tee -a "$RUN/cmd.txt"; say "warm-up (not measured)"
"${warm[@]}" > "$RUN/warmup.jsonl" 2> "$RUN/warmup.err" || { say "ABORT: warm-up failed"; tail -5 "$RUN/warmup.err"; exit 1; }
say "snapshot B"; scripts/pagecache-snapshot.sh "$RUN/snap-B" "${SHARDS[@]}" | tee -a "$RUN/ac3.log"
say "measured block"; ORDER=40 DEPTHS=0,4096 REPS=5 scripts/sweep.sh "$RUN" || { say "ABORT: measured block failed"; exit 1; }
say "snapshot C"; scripts/pagecache-snapshot.sh "$RUN/snap-C" "${SHARDS[@]}" | tee -a "$RUN/ac3.log"
say "AC-3 BLOCK DONE"
