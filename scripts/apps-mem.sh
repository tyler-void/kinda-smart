#!/usr/bin/env bash
# Read-only: total RSS and PSS (MiB) of Tyler's usual apps (browsers, their content processes, Telegram), from /proc.
# Prints "browsers N procs, RSS X MiB, PSS Y MiB | telegram N procs, RSS X MiB, PSS Y MiB". No root; skips what it can't read.
for g in browsers telegram; do
  case $g in
    browsers) re='^(librewolf|chromium|chrome|firefox|zen|brave|isolated web co|web content|webextensions|rdd process|socket process|utility process|privileged cont|forkserver|crashhelper|gpu-process)$';;
    telegram) re='^(telegram|telegram-deskto)$';;
  esac
  n=0; rss=0; pss=0
  for d in /proc/[0-9]*; do
    { c=$(tr 'A-Z' 'a-z' < "$d/comm"); } 2>/dev/null || continue   # a process can end between the listing and the read
    [[ $c =~ $re ]] || continue
    read -r r p < <(awk '/^Rss:/{r=$2} /^Pss:/{p=$2} END{print r+0, p+0}' "$d/smaps_rollup" 2>/dev/null) || continue
    n=$((n+1)); rss=$((rss+r)); pss=$((pss+p))
  done
  printf '%s %d procs, RSS %d MiB, PSS %d MiB' $g $n $((rss/1024)) $((pss/1024)); [ $g = browsers ] && printf ' | '
done; echo
