#!/usr/bin/env bash
# FR-1, FR-1a, FR-1b, FR-2, FR-2a, FR-6b: print the run environment. Read-only, no sudo, no hostname.
# Usage: scripts/env-capture.sh > results/<run>/env.txt
cd "$(dirname "$0")/.." || exit 1
sec() { printf '\n== %s\n' "$1"; }
sec date; date -Is
sec llama.cpp; git -C llama.cpp rev-parse --short HEAD; grep 'Using CMAKE_CUDA_ARCHITECTURES=' llama.cpp/configure.log
sec laptop; cat /sys/class/dmi/id/product_name
sec gpu; nvidia-smi --query-gpu=name,driver_version,memory.total,memory.reserved,memory.used,enforced.power.limit,power.max_limit,display_active --format=csv
nvidia-smi | sed -n '/Processes/,$p'
echo "nvidia-powerd: $(systemctl is-active nvidia-powerd)"
nvidia-smi --query-gpu=pcie.link.gen.current,pcie.link.gen.max,pcie.link.width.current,pcie.link.width.max,pstate --format=csv   # FR-6b; gen drops at idle
sec packages; pacman -Q cuda nvidia-utils gcc
sec cpu; lscpu | grep -E '^(Model name|CPU\(s\)|Core\(s\)|Thread)'
echo "governor: $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor)  epp: $(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference)"
sec kernel; uname -r
sec disk; lsblk -d -o NAME,MODEL,ROTA,TRAN,SIZE; echo "project on: $(findmnt -no SOURCE,FSTYPE -T .)"
sec power; grep -H . /sys/class/power_supply/*/online
sec memory; free -m
sec displays; wlr-randr | grep -E '^[A-Za-z]|Enabled|current' | sed 's/ ".*"//'
