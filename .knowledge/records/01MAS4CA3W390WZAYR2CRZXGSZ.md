---
id: "01MAS4CA3W390WZAYR2CRZXGSZ"
kind: "decision"
summary: "chat.sh uncensored: llama.cpp 6a72ead, ubatch 4096, 500 MiB cache (B-12 winner)"
provenance:
  origin: "contemporaneous"
  date: "2026-12-26"
paths:
  - "scripts/chat.sh"
  - "scripts/launch.sh"
supersedes: "01M9Q2SBHASVBF4EA1ZCA0SEP6"
rejected:
  - "87fc32a with ub 2048 and a 900 MiB cache: the B-12 reference, 4.8% slower to write and ~30% slower to read"
  - "6a72ead with ub 4096 and the 900 MiB cache: peak 5396 MiB, over the 5025 limit"
  - "the fit option (moe-cache-fit): it found no room for a cache on this card at 32K context"
  - "load mode none for the in-graph lookup: pins ~27.4 GiB of RAM"
---

B-12 (results/2026-12-26-b12b), mirrored ABBA on the original weights: decode +4.8% (95% +3.4 to +6.2) over the old
daily config, larger than the between-block spread of either setting; 10.7K-token prompt 972 / 1111 against 740 / 709
tok/s. Peak VRAM 4996 MiB. The new build lends the large prompt buffers to the cache while writing, which is why a 500 MiB
cache hits more often (54%) than the old 900 MiB one (46%). The original-model path stays on 87fc32a: the add-on
disables the CPU share anyway.
