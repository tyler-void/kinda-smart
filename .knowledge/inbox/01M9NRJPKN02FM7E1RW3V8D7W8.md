---
id: "01M9NRJPKN02FM7E1RW3V8D7W8"
kind: "gotcha"
summary: "test ac3-block.sh's safety stops with CHECK=1; a plain call starts the benchmark if they pass"
provenance:
  origin: "contemporaneous"
  date: "2026-12-13"
paths:
  - "scripts/ac3-block.sh"
---

The stops look at live state: open browsers, llama processes, time since boot, swap. A call that is expected to refuse
can pass a minute later. On 2026-12-13 LibreWolf was closed between two checks, and a test of the stop started the real
benchmark. That also filled the page cache, which a cold-boot block needs empty.

`CHECK=1` runs the same checks and exits before anything is written. `sweep.sh` and `moe-cache-test.sh` have no such
mode: test their stops in a copy with a stand-in `llama-bench`.
