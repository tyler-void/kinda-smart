python3 - <<'PY'
p="src/keyline/geom.py"; s=open(p).read()
o="def overlap(a: Box, b: Box) -> tuple[int, int]:"; assert s.count(o)==1
s=s.replace(o, "import os\n\n\n"+o)                                     # F401 (and E402: import not at top)
o2="def contains(outer: Box, inner: Box) -> bool:"; assert s.count(o2)==1
s=s.replace(o2, o2+"\n    unused = f\"box\"")                          # F841, F541
open(p,"w").write(s)
PY
python3 - <<'PY'
p="src/keyline/geom.py"; s=open(p).read()
o="    rot %= 360 * ROT_UNITS_PER_DEGREE\n"; assert s.count(o)==1
s=s.replace(o, o+"    if rot == None:  # never: rot is an int\n        return Box(0, 0, 0, 0)\n")   # E711
open(p,"w").write(s)
PY
