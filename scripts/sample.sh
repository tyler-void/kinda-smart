#!/usr/bin/env bash
# FR-6, FR-6b, FR-6c: one CSV line per second until <pid> exits. Read-only, no root.
# Usage: scripts/sample.sh results/<run> <pid> [name]   -> results/<run>/sample[-name].csv
RUN=${1:?run folder}; PID=${2:?pid}; OUT=$RUN/sample${3:+-$3}.csv
TEMP=
for h in /sys/class/hwmon/hwmon*; do
  [ "$(cat "$h/name")" = coretemp ] || continue
  for l in "$h"/temp*_label; do [ "$(cat "$l")" = "Package id 0" ] && TEMP=${l%_label}_input; done
done
[ -n "$TEMP" ] || { echo "sample.sh: no coretemp package sensor" >&2; exit 1; }
echo "epoch,gpu_timestamp,vram_mib,gpu_temp_c,gpu_sm_mhz,gpu_w,cpu_pkg_c,cpu_min_mhz,cpu_avg_mhz,cpu_max_mhz,pid_cpu_ticks,vmrss_kib,avail_mib,swap_mib,gpu_util_pct,cpu_throttle_ms,pss_kib" > "$OUT"
THROTTLE=/sys/devices/system/cpu/cpu0/thermal_throttle/package_throttle_total_time_ms   # since boot
while kill -0 "$PID" 2>/dev/null; do
  gpu=$(nvidia-smi --query-gpu=timestamp,memory.used,temperature.gpu,clocks.sm,power.draw,utilization.gpu --format=csv,noheader,nounits | sed 's/, /,/g'); util=${gpu##*,}; gpu=${gpu%,*}
  mhz=$(awk '{v=$1/1000; s+=v; if(NR==1||v<lo)lo=v; if(v>hi)hi=v} END{printf "%.0f,%.0f,%.0f",lo,s/NR,hi}' /sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq)
  ticks=$(awk '{sub(/^.*\) /,""); print $12+$13}' "/proc/$PID/stat" 2>/dev/null)
  rss=$(awk '/^VmRSS/{print $2}' "/proc/$PID/status" 2>/dev/null)
  mem=$(free -m | awk '/^Mem:/{a=$7} /^Swap:/{print a","$3}')
  echo "$(date +%s),$gpu,$(( $(cat "$TEMP") / 1000 )),$mhz,$ticks,$rss,$mem,$util,$(cat $THROTTLE),$(awk '/^Pss:/{print $2}' "/proc/$PID/smaps_rollup" 2>/dev/null)" >> "$OUT"
  sleep 1
done
