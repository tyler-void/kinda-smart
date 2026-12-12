---
id: "01M9MTE662SHJSABNV8XHSF283"
kind: "decision"
summary: "run sweep blocks in ABBA order (40 37 37 40) and report each cell's first run separately"
provenance:
  origin: "contemporaneous"
  date: "2026-12-12"
paths:
  - "scripts/sweep.sh"
  - "scripts/analyze-sweep.py"
rejected:
  - "each N once, safest first: N was confounded with warm-up, heat and page cache"
  - "averaging all runs: the first decode run of a cell is usually 1-3 tok/s slower"
---

The first sweep ran N = 40 before 37, and its slowest cells were the earliest ones, so a gain at 37 could have been
warm-up. ABBA gives both N the same average position in time.

Runs inside one block are not fully independent. The analysis therefore also prints the spread of differences between
single blocks: if that is much wider than the Welch interval, the interval is too narrow.
