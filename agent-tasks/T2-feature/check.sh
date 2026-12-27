#!/usr/bin/env bash
# success: the hidden test passes, the unit tests and ruff pass, only units.py changed (plus tests the agent added)
. "$(dirname "$0")/../common.sh"; C=$1
cp "$(dirname "$0")/hidden/test_units_pt_hidden.py" "$C/tests/unit/"
units "$C" tests/unit/test_units_pt_hidden.py -k "emu_to_pt or fmt_pt"; h=$?; rm -f "$C/tests/unit/test_units_pt_hidden.py"
[ $h = 0 ] || { echo "hidden test fails"; exit 1; }
units "$C" || { echo "unit tests fail"; exit 1; }; lint "$C" || { echo "ruff fails"; exit 1; }
c=$(changed "$C" | grep -v '^tests/'); [ "$c" = "src/keyline/units.py" ] || { echo "changed: $(echo $c)"; exit 1; }
echo "ok"
