---
id: "01MAS2Y48ZZCB554QT6D925SSV"
kind: "gotcha"
summary: "-lm none pins ~27.4 GiB for Qwen4 UD-IQ4_XS (n-gram table too): too much for 32 GB RAM"
provenance:
  origin: "contemporaneous"
  date: "2026-12-26"
paths:
  - "scripts/b12b-test.sh"
  - "scripts/b12-test.sh"
---

At llama.cpp 6a72ead, `--load-mode none` with `--lazy-mode on` still put 27,960 MiB of the model in host memory, so the
per-layer n-gram table is loaded too, not read lazily. Swap grew 1,250 MiB within 40 s on this 32 GB laptop
(results/2026-12-26-b12). Pinned pages can't be reclaimed, so this breaks the ~28 GB rule of the spec (constitution 6).
The in-graph cache lookup needs pinned experts, so it is out of reach here; keep `-lm mmap`.
