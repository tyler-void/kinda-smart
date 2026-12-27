python3 - <<'PY'
p="src/keyline/units.py"; s=open(p).read(); o="if (n - whole) * 2 >= 1:"; assert s.count(o)==1; open(p,"w").write(s.replace(o,"if (n - whole) * 2 > 1:"))
PY
