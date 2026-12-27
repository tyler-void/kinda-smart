#!/usr/bin/env bash
# mkclone.sh <dest> <task>: a fresh scratch clone of keyline for one task run.
# The clone gets its own small venv (.venv-trial, inside the clone, excluded from git): keyline's base Python 3.11 with a
# .pth file that puts the clone's src first and then keyline's own .venv site-packages (lxml, Pillow, pytest), and ruff
# linked from keyline's .venv. Nothing is installed; keyline itself is only read. Then the task's setup.sh runs and is
# committed as "task setup".
set -eu
D=${1:?dest}; T=${2:?task}; K=$HOME/Documents/Projects/keyline; HERE=$(cd "$(dirname "$0")" && pwd)
PY=$(readlink -f "$K/.venv/bin/python"); SP=$K/.venv/lib/python3.11/site-packages
git clone -q --local "$K" "$D"
git -C "$D" config user.name trial; git -C "$D" config user.email trial@localhost
"$PY" -m venv --without-pip "$D/.venv-trial"
printf '%s\n%s\n' "$(cd "$D" && pwd)/src" "$SP" > "$D/.venv-trial/lib/python3.11/site-packages/trial.pth"
ln -s "$K/.venv/bin/ruff" "$D/.venv-trial/bin/ruff"
echo ".venv-trial" >> "$D/.git/info/exclude"
( cd "$D" && bash "$HERE/$T/setup.sh" )
git -C "$D" commit -qam "task setup" --allow-empty
