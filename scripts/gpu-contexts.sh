#!/usr/bin/env bash
# Read-only: the NVIDIA GPU's process contexts other than the desktop compositor's (wayfire, type G), one per line:
#   <pid> <type C|G|C+G> <comm> <MiB>
# From nvidia-smi's process table (compute and graphics contexts with their memory); the name from /proc/<pid>/comm,
# since the table cuts long ones. Prints nothing when there are none.
nvidia-smi | awk '/Processes:/{f=1} f && / (C|G|C\+G) +/' | sed 's/^| *//; s/ *|$//' |
  awk '{mib=$NF; sub(/MiB$/,"",mib); print $4, $(NF-2), mib}' |
  while read -r pid type mib; do
    comm=$(cat "/proc/$pid/comm" 2>/dev/null || echo "?")
    [ "$type" = G ] && [ "$comm" = wayfire ] && continue
    echo "$pid $type $comm $mib"
  done
