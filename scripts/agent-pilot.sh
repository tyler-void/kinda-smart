#!/usr/bin/env bash
# Coding-agent trial pilot (Tyler, 2026-12-27): the trial server, then task P0 with OpenCode and with Claude Code.
# Server: llama.cpp 6a72ead daily flags with -c 65536 -ctk q8_0 -ctv q8_0 --moe-cache-mib 300 (the fit for this trial
# only; results/2026-12-27-agent-fit), --alias qwen4-35b-a3b-local, original weights (D-006). VRAM split at loaded (§39).
# Usage: scripts/agent-pilot.sh results/<run>
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
RUN=${1:?usage: agent-pilot.sh results/<run>}; URL=http://127.0.0.1:8080
LBIN=llama.cpp-6a72ead/build/bin/llama-server
MODEL=$(find models/models--unsloth--Qwen4-35B-A3B-GGUF/snapshots/ -path '*UD-IQ4_XS/*-00001-of-00002.gguf' | head -1)
pgrep -x 'chromium|librewolf|Telegram' >/dev/null && { echo "STOP: a browser or Telegram is open"; exit 3; }
if pgrep -x 'llama-server|llama-bench' >/dev/null || pgrep -f 'strata --serve' >/dev/null || ss -ltn | grep -q ':8080 '; then echo "STOP: a server is running"; exit 3; fi
[ -n "$(scripts/gpu-contexts.sh)" ] && { echo "STOP: a GPU context besides the compositor"; exit 3; }
[ -e "$RUN" ] && { echo "STOP: $RUN exists"; exit 3; }
mkdir -p "$RUN"; scripts/env-capture.sh > "$RUN/env.txt"; touch "$RUN/.home-marker"
log() { echo "$(date -Is) $*" | tee -a "$RUN/test.log"; }
F=(-m "$MODEL" --alias qwen4-35b-a3b-local --host 127.0.0.1 --port 8080 --no-ui -lv 4 -ngl 99 -c 65536 -ctk q8_0 -ctv q8_0 -fa on
   --lazy-mode on -ot per_layer_token_embd=CPU --load-mode mmap --moe-cache-mib 300 --moe-cache-cpu-share 0.98 -b 4096 -ub 4096
   --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0 --n-cpu-moe 40)
echo "$LBIN ${F[*]}" > "$RUN/cmd.txt"
trap '[ -n "${SRV:-}" ] && kill -INT $SRV 2>/dev/null; kill ${VS:-} 2>/dev/null; wait 2>/dev/null' EXIT
log "agent pilot | weights $(basename "$MODEL") | llama.cpp $(git -C llama.cpp-6a72ead rev-parse --short HEAD) | scripts $(git rev-parse --short HEAD) | opencode 2.6.7 | claude $(/usr/bin/claude --version 2>/dev/null | head -1)"
( ulimit -c 0; GGML_NO_BACKTRACE=1 exec "$LBIN" "${F[@]}" ) > "$RUN/server.log" 2>&1 & SRV=$!
nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits -lms 200 > "$RUN/vram.log" & VS=$!
for _ in $(seq 300); do curl -sf -m 2 $URL/health >/dev/null && break; kill -0 $SRV 2>/dev/null || { log "ABORT: server did not start"; exit 1; }; sleep 1; done
K=$(wc -l < "$RUN/vram.log"); log "server loaded (VRAM sample $K) | model id $(curl -s $URL/v1/models | jq -r '.data[0].id')"
for h in opencode claude; do SLOG=$RUN/server.log scripts/agent-run.sh $h P0-pilot "$RUN/$h-P0-pilot"; sleep 5; done
kill -INT $SRV; for _ in $(seq 60); do kill -0 $SRV 2>/dev/null || break; sleep 1; done; wait $SRV 2>/dev/null; SRV=; kill $VS; wait $VS 2>/dev/null; VS=
read -r SPIKE STEADY < <(awk -v k="$K" 'NR<=k{if($1>a)a=$1} NR>k{if($1>b)b=$1} END{print a+0, b+0}' "$RUN/vram.log")
log "server stopped | VRAM loading spike $SPIKE MiB (cap 5725), steady $STEADY MiB (limit 5025)"
log "home folder since the start (project and ~/.claude pruned): $(find ~ -xdev \( -path ~/Documents/Projects/kinda-smart -o -path ~/Documents/Projects/kinda-smart-ops -o -path ~/.claude \) -prune -o -newer "$RUN/.home-marker" -print 2>/dev/null | sed "s#^$HOME#~#" | head -20 | tr '\n' ' ')"
python3 -I scripts/analyze-agent.py "$RUN" | tee "$RUN/analysis.txt"
log "AGENT PILOT DONE"
