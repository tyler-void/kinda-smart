---
id: "01MATW7BQQY62WBFGE4J1DE1WX"
kind: "decision"
summary: "the daily chat runs without a drafter: MTP fits only with the MoE cache off and decodes 24-29% slower"
provenance:
  origin: "contemporaneous"
  date: "2026-12-27"
paths:
  - "scripts/chat.sh"
rejected:
  - "MTP n-max 2 (draft ubatch 512, cache 0): decode -24.1% (95% -32.4 to -15.9), 10.7K read -99 tok/s"
  - "MTP n-max 3 (draft ubatch 512, cache 0): decode -28.5% (95% -38.9 to -18.2), 10.7K read -118 tok/s"
  - "DFlash2 Q8_0 (RadixArk, 6a72ead converter): no fit; its 2,028-4,072 MiB compute buffer stays on the GPU even with -devd none"
---

B-7 (results/2026-12-27-b7-abba, fits from results/2026-12-27-b7), mirrored ABBA on the original weights with chat.sh
sampling and thinking on. A drafter's compute buffer can't share the target's while the MoE cache borrows them (record
01MAS7X7QEY0KT2EKWGT8JHYFA), so MTP fits the 5,025 MiB limit only with a 512 draft ubatch and the cache off. There it
accepts 50% (n-max 2) or 42% (n-max 3) of drafted tokens, 66 / 60% on code and 37 / 29% on Vietnamese, and decodes slower
on every kind. How much of the loss is the cache being off and how much is drafting was not separated.

Revisit if a build lets a draft share the compute buffers while the cache borrows, or keeps DFlash2's compute on the CPU.
