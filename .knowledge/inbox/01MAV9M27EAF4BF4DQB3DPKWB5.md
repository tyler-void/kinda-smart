---
id: "01MAV9M27EAF4BF4DQB3DPKWB5"
kind: "gotcha"
summary: "output drifts within one server start, not across restarts: compare first passes after a fresh start"
provenance:
  origin: "contemporaneous"
  date: "2026-12-27"
paths:
  - "scripts/sd-quality.sh"
  - "scripts/compare-sd-quality.py"
---

Within one server start, neither engine repeats itself at temperature 0 with thinking off: on the second pass over the
same 12 prompts, llama.cpp's daily config matched its first pass on 1 of 12 (median identical prefix 19 tokens) and
Strata S0 on 1 of 12 (median 26) (results/2026-12-27-sd-quality).

Across restarts, llama.cpp repeated exactly. Every mirrored block starts with a cold cache and runs the same request
sequence with fixed seeds, and the per-block numbers came back identical: B-12's hit rates 46.43/46.43, 51.80/51.80
and 54.12/54.12% (results/2026-12-26-b12); B-7's 52.65/52.65%, and its draft counts in every block of an arm (MTP
n-max 2: 4,503 drafted / 2,337 accepted; n-max 3: 5,989 / 2,587; results/2026-12-27-b7-abba and -b7-e). Equal counts
over 4,608 tokens imply the same tokens (inferred). Strata across restarts was not measured.

Inferred cause of the drift within a start: a warm MoE cache changes which experts run on the GPU and which on the CPU,
so the sums differ in the last bits and near-ties flip. Strata adds its own: its log says ADAPT_FETCH "does not give
bit-for-bit the same text".

So output comparisons between engines use first passes after a fresh start of each, not later passes. In the spot check
that is L pass a against S0 pass a: 0 of 12 identical, median identical prefix 13 tokens. The other three L-S0 pairs
(median 23 over all four) and the within-start self pairs are not the baseline. A firmer test would also be
teacher-forced top-1 agreement with ADAPT_FETCH off.
