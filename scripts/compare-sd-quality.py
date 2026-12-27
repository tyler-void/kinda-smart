#!/usr/bin/env python3
"""S-D item 2: identical prefix (in llama.cpp tokens) and first divergence per prompt. Read-only.
python3 -I scripts/compare-sd-quality.py results/<run>   (reads tokens.jsonl from scripts/sd-quality.sh)

Pairs: L vs S0 (pass a of each), and each engine against itself (pass a vs pass b). Not a quality eval: only whether
the greedy outputs track. A divergence is shown as the text of the first differing token on each side, with a little
of what came before it.
"""
import json, sys
run = sys.argv[1]
rows = [json.loads(l) for l in open(f"{run}/tokens.jsonl")]
get = {(r["arm"], r["pass"], r["kind"], r["k"]): r for r in rows}
keys = list(dict.fromkeys((r["kind"], r["k"]) for r in rows))
prompts = {(l.split("\t")[0], int(l.split("\t")[1])): l.rstrip("\n").split("\t")[2] for l in open(f"{run}/prompts.tsv")}


def common(a, b):
    n = 0
    while n < min(len(a), len(b)) and a[n] == b[n]:
        n += 1
    return n


def where(x, y, n):
    """the first differing token on each side, by text: the characters both share up to there, then each side's next 24"""
    cx, cy = x["content"], y["content"]
    m = 0
    while m < min(len(cx), len(cy)) and cx[m] == cy[m]:
        m += 1
    q = lambda s: json.dumps(s[m:m + 24], ensure_ascii=False)
    return f"after {json.dumps(cx[max(0, m - 30):m], ensure_ascii=False)}: {q(cx)} vs {q(cy)}"


def table(title, A, B):
    print(f"\n{title}")
    print(f"  {'prompt':8s} {'tokens A/B':>11s} {'identical prefix':>17s}  first divergence")
    same = 0; pre = []
    for kk in keys:
        x, y = get.get((*A, *kk)), get.get((*B, *kk))
        if not x or not y:
            continue
        n = common(x["tokens"], y["tokens"]); pre.append(n)
        full = n == len(x["tokens"]) == len(y["tokens"])
        same += full
        print(f"  {kk[0]:4s} {kk[1]:<3d} {len(x['tokens']):5d}/{len(y['tokens']):<5d} {n:9d} tokens  "
              + ("identical" if full else where(x, y, n)))
    if pre:
        print(f"  identical outputs: {same} of {len(pre)}; identical prefix median {sorted(pre)[len(pre)//2]}, min {min(pre)}, max {max(pre)} tokens")


print("S-D quality spot check: temperature 0, thinking off, 128 tokens, the same UD-IQ4_XS weights")
print("tokens counted with llama.cpp's tokenizer; a prompt is 'identical' when both outputs have the same tokens throughout")
table("L vs S0 (pass a of each)", ("L", "a"), ("S0", "a"))
table("S0 against itself (pass a vs b, one server start)", ("S0", "a"), ("S0", "b"))
table("L against itself (pass a vs b, one server start)", ("L", "a"), ("L", "b"))
odd = [r for r in rows if r["reasoning"] or r["finish"] not in ("length", "stop")]
if odd:
    print("\nnotes: " + "; ".join(f"{r['arm']}/{r['pass']} {r['kind']} {r['k']}: finish {r['finish']}"
                                  + (", has reasoning text (thinking was not off)" if r["reasoning"] else "") for r in odd))
