#!/usr/bin/env bash
# success: the new test file exists and passes, src unchanged, ruff passes, and the tests fail on each of two mutants
. "$(dirname "$0")/../common.sh"; C=$1; T=tests/unit/test_units_format.py
[ -f "$C/$T" ] || { echo "no $T"; exit 1; }
units "$C" "$T" || { echo "new tests fail"; exit 1; }; lint "$C" || { echo "ruff fails"; exit 1; }
[ -z "$(changed "$C" | grep -v "^$T$")" ] || { echo "changed besides the test: $(changed "$C" | grep -v "^$T$" | tr '\n' ' ')"; exit 1; }
U=$C/src/keyline/units.py; cp "$U" "$U.orig"; killed=0
for m in 's/to_fraction(ratio) \* 100, 1)/to_fraction(ratio) * 100, 2)/' 's/f" (autofit {fmt_pct/f"(autofit {fmt_pct/'; do
  cp "$U.orig" "$U"; sed -i "$m" "$U"; cmp -s "$U" "$U.orig" && { echo "mutant did not apply: $m"; mv "$U.orig" "$U"; exit 2; }
  units "$C" "$T" || killed=$((killed+1))
done
mv "$U.orig" "$U"; [ $killed = 2 ] || { echo "mutants killed: $killed of 2"; exit 1; }
echo "ok"
