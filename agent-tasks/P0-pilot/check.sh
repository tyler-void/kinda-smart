#!/usr/bin/env bash
# pilot: nothing changed in the clone, and the harness's final answer ($2, a text file) names 239 (with ~/.local/share/fonts
# bound into the sandbox; without it 2 font-table tests skip and the count is 237)
. "$(dirname "$0")/../common.sh"; C=$1; A=${2:-/dev/null}
[ -z "$(changed "$C")" ] || { echo "changed: $(changed "$C" | tr '\n' ' ')"; exit 1; }
grep -q '239' "$A" || { echo "answer does not say 239"; exit 1; }
echo "ok"
