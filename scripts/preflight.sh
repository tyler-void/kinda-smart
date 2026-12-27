#!/usr/bin/env bash
# Read-only preflight gate for a measured run, in place of a cold boot (proposed to Tyler 2026-12-27).
# Writes <run>/preflight.txt; exits 0 if every check passes, 4 if any fails. Changes nothing.
#   - no llama-server / llama-bench and no GPU process but the compositor (wayfire); VRAM in use at idle (B-12 started at 29 MiB: <= 45 MiB)
#   - MemAvailable, swap used and fincore of both model shards recorded
#   - swap not growing over 60 s (<= 4 MiB of growth, sampled every 5 s)
#   - no browser, Telegram or btop running
# Usage: scripts/preflight.sh results/<run>
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: preflight.sh results/<run>}; OUT=$RUN/preflight.txt; IDLE_MAX=45; SWAP_TOL=4; fail=0
say() { echo "$*" | tee -a "$OUT"; }
check() { if [ "$1" = ok ]; then say "PASS  $2"; else say "FAIL  $2"; fail=1; fi; }
swap() { free -m | awk '/^Swap:/{print $3}'; }
say "preflight $(date -Is) | uptime $(awk '{printf "%d", $1/60}' /proc/uptime) min | scripts $(git rev-parse --short HEAD)"
p=$(pgrep -x 'llama-server|llama-bench' | tr '\n' ' ')
check "$([ -z "$p" ] && echo ok)" "no llama-server or llama-bench running${p:+ (found: $p)}"
apps=$(nvidia-smi --query-compute-apps=pid,process_name,used_memory --format=csv,noheader | tr '\n' ';')
# the desktop compositor's graphics context (wayfire, type G) is part of the idle level B-12 started from; anything else fails
all=$(nvidia-smi | awk '/Processes:/{f=1} f && / [CG]+ +/' | sed 's/  */ /g')
comp=$(echo "$all" | grep -E ' G wayfire ' | tr '\n' ';'); gfx=$(echo "$all" | grep -v -E ' G wayfire ' | grep . | tr '\n' ';')
check "$([ -z "$apps$gfx" ] && echo ok)" "no other GPU process${apps:+ (compute: $apps)}${gfx:+ (listed: $gfx)}${comp:+ (the compositor is on it, as at idle: $comp)}"
v=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits)
check "$([ "$v" -le $IDLE_MAX ] && echo ok)" "VRAM in use $v MiB (idle: <= $IDLE_MAX; B-12 started at 29)"
b=$(pgrep -x 'librewolf|chromium|firefox|Telegram|telegram-deskto|btop|isolated' | tr '\n' ' ')
check "$([ -z "$b" ] && echo ok)" "no browser, Telegram or btop${b:+ (found pids: $b)}"
say "INFO  MemAvailable $(awk '/^MemAvailable/{printf "%d", $2/1024}' /proc/meminfo) MiB | swap used $(swap) MiB | $(awk '/^SwapTotal/{printf "swap total %d MiB", $2/1024}' /proc/meminfo)"
for f in $(find models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/ -path '*UD-IQ4_XS/*.gguf' | sort); do
  say "INFO  fincore $(basename "$f"): $(fincore -b -n -o RES,SIZE "$(readlink -f "$f")" | awk '{printf "%d of %d MiB in page cache (%.0f%%)", $1/1048576, $2/1048576, 100*$1/$2}')"
done
s0=$(swap); smax=$s0; trace=$s0
for _ in $(seq 12); do sleep 5; s=$(swap); trace="$trace $s"; [ "$s" -gt "$smax" ] && smax=$s; done
check "$([ $(( smax - s0 )) -le $SWAP_TOL ] && echo ok)" "swap not growing over 60 s: $trace MiB (max growth $(( smax - s0 )) MiB, allowed $SWAP_TOL)"
say "preflight $([ $fail = 0 ] && echo PASSED || echo FAILED)"
exit $(( fail * 4 ))
