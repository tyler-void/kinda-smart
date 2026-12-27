---
id: "01MAVCCKCTQ7D7N52ZQEFRK9W9"
kind: "gotcha"
summary: "Strata holds ~20 GiB of anonymous RAM (no mmap for its model data): beside the usual apps it swaps them out"
provenance:
  origin: "contemporaneous"
  date: "2026-12-27"
paths:
  - "scripts/sd-ram-test.sh"
  - "scripts/strata-env.sh"
---

Strata's engine (0.1.94, UD-IQ4_XS, S0) holds about 19.6 GB RSS, nearly all anonymous: only the n-gram (PLE) table has
I/O modes (--ple-io direct|mmap|ram|anon), and the trunk view has no mmap mode, so the kernel can take that memory back
only by swapping. llama.cpp maps the model file instead, and those pages are reclaimable.

With Tyler's usual apps open (browsers about 11.3 GB RSS / 5.8 GB PSS, Telegram 0.5 GB), MemAvailable was 21,520 MiB at
S0's start and 3,575 MiB as it loaded; the harm guard (below 4 GiB) stopped the block, and swap rose from 830 to about
3,100 MiB as the browsers' RSS fell 11,283 -> 7,566 MiB (results/2026-12-27-sd-ram). A daily Strata start needs
MemAvailable of about 24 GiB (20 + the guard's 4), or a smaller pack.
