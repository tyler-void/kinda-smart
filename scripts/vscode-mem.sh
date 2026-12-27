#!/usr/bin/env bash
# Read-only: VS Code's total RSS and PSS (MiB) with everything it started (renderers, extension hosts, language servers),
# from /proc: the main process is the oldest `code` whose parent is not `code`; its whole process tree is summed.
# Prints "vscode N procs, RSS X MiB, PSS Y MiB" (N = 0 when VS Code is not running). No root.
main=$(for p in $(pgrep -x code); do pp=$(awk '{print $4}' /proc/$p/stat 2>/dev/null); [ "$(cat /proc/$pp/comm 2>/dev/null)" = code ] || echo $p; done | sort -n | head -1)
[ -n "$main" ] || { echo "vscode 0 procs, RSS 0 MiB, PSS 0 MiB"; exit 0; }
tree=$(ps -e -o pid=,ppid= | awk -v r=$main '{c[$2]=c[$2]" "$1} END{q[1]=r; n=1; i=1; while(i<=n){p=q[i++]; print p; m=split(c[p],k," "); for(j=1;j<=m;j++) q[++n]=k[j]}}')
n=0; rss=0; pss=0
for p in $tree; do
  read -r r s < <(awk '/^Rss:/{r=$2} /^Pss:/{s=$2} END{print r+0, s+0}' /proc/$p/smaps_rollup 2>/dev/null) || continue
  n=$((n+1)); rss=$((rss+r)); pss=$((pss+s))
done
echo "vscode $n procs, RSS $((rss/1024)) MiB, PSS $((pss/1024)) MiB"
