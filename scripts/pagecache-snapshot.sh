#!/usr/bin/env bash
# AC-3 (spec §32): save how memory and the cached model files look right now. Read-only, no root; does not read the model.
# Usage: scripts/pagecache-snapshot.sh <output folder> <model shard 1> <model shard 2>
OUT=${1:?output folder}; shift; mkdir -p "$OUT"
date -Is > "$OUT/time.txt"
cat /proc/meminfo > "$OUT/meminfo.txt"
grep '^thp_' /proc/vmstat > "$OUT/vmstat-thp.txt"
cat /proc/buddyinfo > "$OUT/buddyinfo.txt"
fincore --bytes --output RES,PAGES,SIZE,FILE "$@" > "$OUT/fincore.txt"
for d in /sys/kernel/mm/transparent_hugepage/hugepages-*/stats; do [ -d "$d" ] && grep -H . "$d"/*; done > "$OUT/thp-sizes.txt"
grep -E '^(Cached|MemAvailable|AnonHugePages|FileHugePages|FilePmdMapped)' "$OUT/meminfo.txt"
