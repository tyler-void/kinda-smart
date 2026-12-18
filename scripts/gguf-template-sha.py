#!/usr/bin/env python3
"""Print the SHA-256 of the chat template stored in a GGUF file, or "none". Reads the header only, never the weights.
Usage: python3 -I scripts/gguf-template-sha.py model.gguf"""
import hashlib, struct, sys
T = {0: 'B', 1: 'b', 2: 'H', 3: 'h', 4: 'I', 5: 'i', 6: 'f', 7: '?', 10: 'Q', 11: 'q', 12: 'd'}
f = open(sys.argv[1], 'rb')
rd = lambda t: struct.unpack('<' + t, f.read(struct.calcsize(t)))[0]
if f.read(4) != b'GGUF': sys.exit("not a GGUF file")
rd('I'); rd('Q'); n = rd('Q')
s = lambda: f.read(rd('Q'))
found = []
for _ in range(n):
    k = s().decode('utf8', 'replace'); t = rd('I')
    if t == 8:
        v = s()
        if k.startswith('tokenizer.chat_template'): found.append((k, v))
    elif t == 9:
        et = rd('I'); c = rd('Q')
        if et == 8:
            for _ in range(c): f.seek(rd('Q'), 1)
        else: f.seek(struct.calcsize(T[et]) * c, 1)
    else: rd(T[t])
if not found: print("none")
else:
    # every template key counts (named templates too), in a fixed order
    h = hashlib.sha256()
    for k, v in sorted(found): h.update(k.encode() + b'\0' + v + b'\0')
    print(h.hexdigest())
