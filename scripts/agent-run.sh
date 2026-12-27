#!/usr/bin/env bash
# Coding-agent trial: one harness on one task. Fresh clone (agent-tasks/mkclone.sh), the harness under
# scripts/agent-sandbox.sh with a 20-minute cap, a connection log, then the task's check.
# Needs the trial server running on 127.0.0.1:8080 (SLOG = its log file).
# Usage: SLOG=<server log> scripts/agent-run.sh <opencode|claude> <task dir name> <out dir>
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 1
H=${1:?harness}; T=${2:?task}; OUT=${3:?out dir}; SLOG=${SLOG:?server log}
P=$PWD; RUNS=$P/models/agent-trial/runs/$(basename "$(dirname "$OUT")")/$(basename "$OUT"); C=$RUNS/keyline; S=$RUNS/state
OC=$P/models/agent-trial/opencode; OCB=$OC/node_modules/@opencode/cli-linux-x64/bin/opencode; OCCFG=$P/models/agent-trial/opencode-config
MODEL_ID=qwen4-35b-a3b-local; CAP=${CAP:-1200}
mkdir -p "$OUT" "$RUNS"; [ -e "$C" ] && { echo "STOP: $C exists"; exit 3; }
agent-tasks/mkclone.sh "$C" "$T" > /dev/null
prompt=$(cat "agent-tasks/$T/prompt.txt")
log() { echo "$(date -Is) $*" | tee -a "$OUT/run.log"; }
case $H in
  opencode)
    cmd=("$OCB" run --standalone --format json --auto --archived --model local/qwen4 --title "$T" "$prompt")
    env=(--env OPENCODE_CONFIG="$OCCFG/opencode.json" --env OPENCODE_DISABLE_AUTOUPDATE=1 --env OPENCODE_DISABLE_MODELS_FETCH=1
         --env OPENCODE_DISABLE_CLAUDE_CODE=1 --env OPENCODE_DISABLE_FREE_MODELS=1 --env OPENCODE_DISABLE_PROJECT_CONFIG=1)
    ro=(--ro "$OC" --ro "$OCCFG") ;;
  claude)
    mkdir -p "$S/claude"; cp "$P/models/agent-trial/claude-config/settings.json" "$S/claude/settings.json"
    cmd=(/usr/bin/claude -p "$prompt" --output-format json --max-turns 40 --permission-mode acceptEdits
         --allowedTools "Bash,Read,Edit,Write,Glob,Grep" --disallowedTools "WebFetch,WebSearch")
    env=(--env CLAUDE_CONFIG_DIR="$S/claude" --env ANTHROPIC_BASE_URL=http://127.0.0.1:8080 --env ANTHROPIC_AUTH_TOKEN=local-trial
         --env ANTHROPIC_MODEL=$MODEL_ID --env ANTHROPIC_DEFAULT_HAIKU_MODEL=$MODEL_ID --env ANTHROPIC_DEFAULT_SONNET_MODEL=$MODEL_ID
         --env ANTHROPIC_DEFAULT_OPUS_MODEL=$MODEL_ID --env CLAUDE_CODE_SUBAGENT_MODEL=$MODEL_ID --env CLAUDE_CODE_MAX_CONTEXT_TOKENS=65536
         --env CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 --env DISABLE_TELEMETRY=1 --env DISABLE_ERROR_REPORTING=1
         --env DISABLE_AUTOUPDATER=1 --env CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS=1)
    ro=() ;;
  *) echo "harness: opencode or claude"; exit 2 ;;
esac
OFF=$(stat -c %s "$SLOG"); t0=$(date +%s%3N)
log "start $H $T | clone $(git -C "$C" rev-parse --short HEAD) | server log offset $OFF | start_ms=$t0"
timeout --signal=TERM --kill-after=30 "$CAP" scripts/agent-sandbox.sh --state "$S" --rw "$C" "${ro[@]}" "${env[@]}" -- "${cmd[@]}" \
  > "$OUT/harness.out" 2> "$OUT/harness.err" & HP=$!
# connection log: every 2 s, TCP sockets of the harness's process tree to anything but loopback (2 s polling misses short ones)
( while kill -0 $HP 2>/dev/null; do
    pids=$(ps -e -o pid=,ppid= | awk -v r=$HP '{c[$2]=c[$2]" "$1} END{q[1]=r;n=1;i=1;while(i<=n){p=q[i++];print p;m=split(c[p],k," ");for(j=1;j<=m;j++)q[++n]=k[j]}}' | tr '\n' '|')
    ss -tnpH 2>/dev/null | awk -v P="|$pids" '{for(i=1;i<=NF;i++) if($i ~ /pid=/){split($i,a,"pid=");split(a[2],b,",");if(index(P,"|"b[1]"|")) print}}' |
      awk '$5 !~ /^(127\.0\.0\.1|\[::1\]|\[::ffff:127\.0\.0\.1\]):/' | sed "s/^/$(date +%s) /" >> "$OUT/conn.log"
    sleep 2
  done ) & CP=$!
wait $HP; rc=$?; t1=$(date +%s%3N); kill $CP 2>/dev/null; wait $CP 2>/dev/null; touch "$OUT/conn.log"
tail -c +$((OFF + 1)) "$SLOG" > "$OUT/server-slice.log"
case $H in
  opencode) jq -rs '[.[] | select(.type=="text") | .part.text] | join("")' "$OUT/harness.out" > "$OUT/answer.txt" 2>/dev/null ;;
  claude) jq -r '.result // empty' "$OUT/harness.out" > "$OUT/answer.txt" 2>/dev/null ;;
esac
chk=$("agent-tasks/$T/check.sh" "$C" "$OUT/answer.txt" 2>&1 | tail -1); crc=$?
[ "$(tail -1 <<< "$chk")" = ok ] && crc=0 || crc=1
log "end $H $T | harness exit $rc$([ $rc = 124 ] && echo ' (20-minute cap)') | wall $(( (t1 - t0) / 1000 )) s | check: $chk | non-local connections: $(sort -u -k6,6 "$OUT/conn.log" | wc -l) | end_ms=$t1"
echo "$H	$T	$rc	$crc	$((t1 - t0))" >> "$(dirname "$OUT")/runs.tsv"
