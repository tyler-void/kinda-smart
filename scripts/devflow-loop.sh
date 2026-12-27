#!/usr/bin/env bash
# Dev-mode test (Tyler, 2026-12-27): a developer's loop on one project, tests then lint, over and over until stopped
# (SIGTERM). Leaves the project untouched: no pytest cache, no bytecode, ruff without --fix and without its cache; git
# status is recorded before and after. Usage: scripts/devflow-loop.sh <project dir> <out.csv>
#   out.csv: start_ms,step,ms,exit (start_ms = epoch milliseconds)
P=${1:?project dir}; OUT=${2:?out csv}
export PYTHONDONTWRITEBYTECODE=1
echo "start_ms,step,ms,exit" > "$OUT"
echo "git status before ($(date -Is)): $(git -C "$P" status --porcelain | wc -l) lines" > "${OUT%.csv}-git.txt"
stop=0; trap 'stop=1' TERM INT
step() {  # name cmd...
  local s e rc; s=$(date +%s%3N); ( cd "$P" && "${@:2}" ) > /dev/null 2>&1; rc=$?; e=$(date +%s%3N)
  echo "$s,$1,$((e - s)),$rc" >> "$OUT"
}
while [ $stop = 0 ]; do
  step test .venv/bin/python -m pytest -q -p no:cacheprovider -m "not officecli and not slow" tests/unit
  [ $stop = 0 ] && step lint .venv/bin/ruff check --no-cache .
done
echo "git status after ($(date -Is)): $(git -C "$P" status --porcelain | wc -l) lines" >> "${OUT%.csv}-git.txt"
