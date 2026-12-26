---
id: "01MAS7X7QEY0KT2EKWGT8JHYFA"
kind: "gotcha"
summary: "drafters on the daily config: the draft context takes the target ubatch and can't share its compute buffers"
provenance:
  origin: "contemporaneous"
  date: "2026-12-26"
paths:
  - "scripts/b7-test.sh"
  - "scripts/chat.sh"
---

With the MoE cache borrowing the compute buffers (the daily ub 4096 config), llama.cpp 6a72ead logs "sched_shared_parent:
the MoE cache uses the parent compute buffers, not sharing them" (src/llama-context.cpp:949), so a drafter's compute buffer
is extra VRAM. The draft context also takes the target's ubatch unless `--spec-draft-n-ubatch` is set. Measured at ub 4096
(smoke test, 2026-12-26): MTP 1,171 MiB, DFlash2 Q8_0 4,072 MiB, both out of memory at a 500 MiB cache; at a draft
ubatch of 512, 261 and 498 MiB, but DFlash2 still ran out of memory at a draft ubatch of 512, on the
target's compute buffer (1,349 MiB).

The MTP layer (blk.40, 566 MiB, 528 MiB of it experts) is not covered by `--n-cpu-moe 40`: B-7 uses 41.
