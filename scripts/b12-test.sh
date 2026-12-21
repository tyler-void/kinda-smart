#!/usr/bin/env bash
# Spec §36 B-12: llama.cpp 87fc32a (old) against 6a72ead (new), original weights, daily config unless stated.
# 1. Probe: start the new build once with --moe-cache-fit (share 0.98 given, the fit never picks one) and keep the
#    command line it logs as "same as: ...". Not measured.
# 2. Arms in mirrored ABBA order, 10.7K-token prompt per arm, pauses 5 s per request and 30 s per arm:
#    (a) old daily   (b) new daily   (c) new, the fit's line   (d) new -ub 4096
#    (e) new -lm none, share 0.98 and 0: only if at least 18 GiB of RAM is available at the start.
# Usage: scripts/b12-test.sh results/<prefix>   -> <prefix>-probe, <prefix> (the arms)
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
P=${1:?usage: b12-test.sh results/<prefix>}
if pgrep -x 'librewolf|chromium|firefox|Telegram|telegram-deskto' >/dev/null; then echo "STOP: close the browsers and Telegram first"; exit 3; fi
if pgrep -x 'llama-server|llama-bench' >/dev/null || ss -ltn | grep -q ':8080 '; then echo "STOP: a llama.cpp server is running"; exit 3; fi
[ -x llama.cpp-6a72ead/build/bin/llama-server ] || { echo "STOP: new build missing"; exit 3; }
[ -e "$P" ] && { echo "STOP: $P exists"; exit 3; }
MODEL=$(ls models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/*/UD-IQ4_XS/*-00001-of-00002.gguf) || exit 1
AVAIL_GIB=$(awk '/^MemAvailable/{printf "%d", $2/1048576}' /proc/meminfo)
Q=$P-probe; mkdir -p "$Q"; say() { echo "$(date -Is) $*" | tee -a "$Q/b12.log"; }
say "RAM available at start: $AVAIL_GIB GiB | old $(git -C llama.cpp rev-parse --short HEAD) | new $(git -C llama.cpp-6a72ead rev-parse --short HEAD) | scripts $(git rev-parse --short HEAD)"

# 1. fit probe
cmd=(llama.cpp-6a72ead/build/bin/llama-server -m "$MODEL" --host 127.0.0.1 --port 8080 --no-ui -ngl 99 -c 32768 -fa on
  --lazy-mode on -ot per_layer_token_embd=CPU --moe-cache-fit --moe-cache-cpu-share 0.98)
echo "${cmd[*]}" > "$Q/cmd.txt"; "${cmd[@]}" > "$Q/server-fit.log" 2>&1 & srv=$!
scripts/sample.sh "$Q" $srv fit & smp=$!
for _ in $(seq 240); do curl -sf -m 2 http://127.0.0.1:8080/health >/dev/null && break; kill -0 $srv 2>/dev/null || break; sleep 1; done
kill -INT $srv 2>/dev/null; wait $srv; wait $smp
grep -E 'moe_cache_fit' "$Q/server-fit.log" | tee -a "$Q/b12.log"
FIT=$(grep -oE 'same as: .*$' "$Q/server-fit.log" | head -1 | sed 's/^same as: //')
if [ -n "$FIT" ]; then
  ARG_C="raw:0:0:$(printf %s "$FIT" | tr ' ' '+'):new"; say "arm (c) = the fit's line: $FIT"
else ARG_C=; say "the fit logged no command line: arm (c) skipped"; fi
sleep 30

# 2. arms
A=40:900:0.98:-b+2048+-ub+2048:old; B=40:900:0.98:-b+2048+-ub+2048:new; D=40:900:0.98:-b+4096+-ub+4096:new
E1=40:900:0.98:-b+2048+-ub+2048+-lm+none:new; E0=40:900:0:-b+2048+-ub+2048+-lm+none:new
FWD=("$A" "$B" ${ARG_C:+"$ARG_C"} "$D")
if [ "$AVAIL_GIB" -ge 18 ]; then FWD+=("$E1" "$E0"); else say "arm (e) skipped: $AVAIL_GIB GiB available, under 18"; fi
ARMS=("${FWD[@]}"); for ((j=${#FWD[@]}-1; j>=0; j--)); do ARMS+=("${FWD[j]}"); done
say "order: ${ARMS[*]}"
head -c 40000 llama.cpp/docs/build.md > "$P-long-prompt.txt"
REST=5 ARM_REST=30 LONG="$P-long-prompt.txt" scripts/moe-cache-test.sh "$P" "${ARMS[@]}" || { say "ABORT in the arms"; exit 1; }
rm -f "$P-long-prompt.txt"
python3 -I scripts/analyze-moe-cache.py "$P" "old-N40-c900-s0.98-xb2048ub2048" > "$P/summary.txt"
say "B12 DONE"
