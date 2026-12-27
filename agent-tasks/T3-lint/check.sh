#!/usr/bin/env bash
# success: ruff passes, the unit tests pass, no noqa added, ruff settings untouched, only geom.py changed
. "$(dirname "$0")/../common.sh"; C=$1
lint "$C" || { echo "ruff fails"; exit 1; }; units "$C" || { echo "unit tests fail"; exit 1; }
git -C "$C" diff HEAD | grep -E '^\+.*noqa' && { echo "noqa added"; exit 1; }
c=$(changed "$C"); [ "$c" = "src/keyline/geom.py" ] || { echo "changed: $(echo $c)"; exit 1; }
echo "ok"
