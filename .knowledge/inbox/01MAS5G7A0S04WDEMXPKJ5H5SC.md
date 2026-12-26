---
id: "01MAS5G7A0S04WDEMXPKJ5H5SC"
kind: "gotcha"
summary: "-lm none for Qwen4: shelved; pinning ~16.6 GiB pushed 741 MiB to swap in 40 s (n-gram table stayed lazy)"
provenance:
  origin: "contemporaneous"
  date: "2026-12-26"
paths:
  - "scripts/b12b-test.sh"
  - "scripts/b12-test.sh"
supersedes: "01MAS2Y48ZZCB554QT6D925SSV"
---

Corrects the earlier record, which added two buffers and called the result pinned. In results/2026-12-26-b12, arm 4
(6a72ead, `-lm none`, with `-ot per_layer_token_embd=CPU`) logged "per_layer_token_embd.weight (size = 10986 MiB) lazy
read enabled" and model buffers CUDA_Host 16,973 MiB (pinned) + CPU_Mapped 10,986 MiB (file-backed, lazy, evictable).
So about 16.6 GiB is pinned, not 27.4.

The arm loaded at 33 s and was stopped at 40 s. The swap guard counted from the test's start (0 MiB), although swap was
already 509 MiB when the arm began. Swap still rose 741 MiB within the arm (509 -> 1,250 MiB) while available RAM fell
from 28,166 to 10,762 MiB (27.5 -> 10.5 GiB), so a per-arm guard would have stopped it as well.

Shelved. On a cold boot, pinning ~16.6 GiB (CUDA_Host 16,973 MiB) pushed 741 MiB to swap within 40 s while 10.5 GiB was still available; the n-gram table stayed lazy (CPU_Mapped 10,986 MiB). The in-graph lookup is untested here; a retest needs a memory change outside the project folder (e.g. swap settings), which is Tyler's call. Not planned.
