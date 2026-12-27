---
id: "01MAV9M27EAF4BF4DQB3DPKWB5"
kind: "gotcha"
summary: "temperature 0 is not reproducible here: compare L and Strata outputs against each engine's own run-to-run spread"
provenance:
  origin: "contemporaneous"
  date: "2026-12-27"
paths:
  - "scripts/sd-quality.sh"
  - "scripts/compare-sd-quality.py"
---

At temperature 0 with thinking off, neither engine gives the same 128 tokens twice on one server start: llama.cpp's daily
config matched itself on 1 of 12 prompts (median identical prefix 19 tokens), Strata S0 on 1 of 12 (median 26)
(results/2026-12-27-sd-quality). Likely causes, inferred: llama.cpp's MoE cache splits experts between GPU and CPU
differently from one pass to the next, so near-ties flip; Strata says its ADAPT_FETCH switch "does not give
bit-for-bit the same text".

So a single L-vs-Strata pair of outputs says little. The spot check runs each engine twice and compares all four L-S0
pairs against L-L and S0-S0 (L-S0 median 23 tokens). A firmer test would be teacher-forced top-1 agreement with
ADAPT_FETCH off and the cache fixed.
