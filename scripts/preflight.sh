#!/usr/bin/env bash
# Read-only preflight gate for a measured run, in place of a cold boot (proposed to Tyler 2026-12-27).
# Writes <run>/preflight.txt; exits 0 if every check passes, 4 if any fails. Changes nothing.
#   - no llama-server / llama-bench and no GPU process but the compositor (wayfire); VRAM in use at idle (B-12 started at 29 MiB: <= 45 MiB)
#   - MemAvailable, swap used and fincore of both model shards recorded
#   - swap not growing over 60 s (<= 4 MiB of growth, sampled every 5 s)
#   - no browser, Telegram or btop running
# APPS=1 (S-D 3, a run with Tyler's usual apps open): browsers, Telegram and swap growth are recorded, not failed;
#   the GPU check stays a gate: every NVIDIA context besides the compositor's <= 64 MiB and VRAM in use <= 60 MiB
#   (Tyler, 2026-12-27, from spec §39), and VRAM at idle is recorded.
# Usage: scripts/preflight.sh results/<run>        APPS=1 scripts/preflight.sh results/<run>
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: preflight.sh results/<run>}; OUT=$RUN/preflight.txt; IDLE_MAX=45; SWAP_TOL=4; fail=0; APPS=${APPS:-0}
note() { say "INFO  $2$([ "$1" = ok ] || echo " (over the measured-run limit; recorded only)")"; }   # APPS=1: a check that only records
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
if [ $APPS = 1 ]; then   # Tyler 2026-12-27: small contexts allowed with apps open, each <= 64 MiB, total VRAM in use <= 60 MiB
  ctx=$(scripts/gpu-contexts.sh); big=$(echo "$ctx" | awk '$4 > 64' | grep .); vt=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits)
  check "$([ -z "$big" ] && [ "$vt" -le 60 ] && echo ok)" "GPU with apps open: every context besides the compositor <= 64 MiB and VRAM in use $vt MiB <= 60 (contexts: $(echo "$ctx" | tr '\n' ';'))"
else
check "$([ -z "$apps$gfx" ] && echo ok)" "no other GPU process${apps:+ (compute: $apps)}${gfx:+ (listed: $gfx)}${comp:+ (the compositor is on it, as at idle: $comp)}"
fi
v=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits)
$([ $APPS = 1 ] && echo note || echo check) "$([ "$v" -le $IDLE_MAX ] && echo ok)" "VRAM in use $v MiB (idle: <= $IDLE_MAX; B-12 started at 29)"
b=$(pgrep -x 'librewolf|chromium|firefox|Telegram|telegram-deskto|btop|isolated' | tr '\n' ' ')
if [ $APPS = 1 ]; then
  say "INFO  apps open (recorded, not a gate): $(pgrep -l -x 'librewolf|chromium|firefox|Telegram|telegram-deskto|btop|isolated' | awk '{print $2}' | sort | uniq -c | awk '{printf "%s x%d, ", $2, $1}')"
  say "INFO  apps memory: $(scripts/apps-mem.sh)"
else check "$([ -z "$b" ] && echo ok)" "no browser, Telegram or btop${b:+ (found pids: $b)}"; fi
say "INFO  MemAvailable $(awk '/^MemAvailable/{printf "%d", $2/1024}' /proc/meminfo) MiB | swap used $(swap) MiB | $(awk '/^SwapTotal/{printf "swap total %d MiB", $2/1024}' /proc/meminfo)"
for f in $(find models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/ -path '*UD-IQ4_XS/*.gguf' | sort); do
  say "INFO  fincore $(basename "$f"): $(fincore -b -n -o RES,SIZE "$(readlink -f "$f")" | awk '{printf "%d of %d MiB in page cache (%.0f%%)", $1/1048576, $2/1048576, 100*$1/$2}')"
done
s0=$(swap); smax=$s0; trace=$s0
for _ in $(seq 12); do sleep 5; s=$(swap); trace="$trace $s"; [ "$s" -gt "$smax" ] && smax=$s; done
$([ $APPS = 1 ] && echo note || echo check) "$([ $(( smax - s0 )) -le $SWAP_TOL ] && echo ok)" "swap not growing over 60 s: $trace MiB (max growth $(( smax - s0 )) MiB, allowed $SWAP_TOL)"
say "preflight $([ $fail = 0 ] && echo PASSED || echo FAILED)"
exit $(( fail * 4 ))
