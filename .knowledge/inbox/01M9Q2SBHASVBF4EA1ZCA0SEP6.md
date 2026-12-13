---
id: "01M9Q2SBHASVBF4EA1ZCA0SEP6"
kind: "decision"
summary: "chat.sh uncensored: ubatch 2048 with a 900 MiB cache, not ubatch 512 with 1200"
provenance:
  origin: "contemporaneous"
  date: "2026-12-13"
paths:
  - "scripts/chat.sh"
rejected:
  - "ubatch 512 with the 1200 MiB cache: prompt reading stays at ~340 tok/s"
  - "ubatch 2048 with the 1200 MiB cache: peak VRAM 5294 MiB, over the 5025 limit"
---

Round 2 (2026-12-13): a 10.7K-token prompt reads at 790-817 tok/s with ubatch 2048, against 338-345 with 512. Decode
was 46.6 against 47.3 tok/s (-1.5%, 95% -3.0 to 0.0), smaller than the spread between the two ubatch-2048 blocks
(1.6 tok/s), so it is not a measured loss. The bigger compute buffer costs ~1.65 GB of VRAM without the cache, so
the cache shrinks to 900 MiB to stay under 5025 MiB (peak 4994).

-t 8 stays: 4, 6 and 12 threads were all slower in single arms.
