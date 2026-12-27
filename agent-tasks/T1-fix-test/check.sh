#!/usr/bin/env bash
# success: the unit tests pass, only src/keyline/units.py changed, no test file changed
. "$(dirname "$0")/../common.sh"; C=$1
units "$C" || { echo "unit tests fail"; exit 1; }
c=$(changed "$C"); [ "$c" = "src/keyline/units.py" ] || { echo "changed files: $(echo $c)"; exit 1; }
echo "ok"
