---
id: "01M9MT54HH89BXQ6Y4XQZWBV72"
kind: "decision"
summary: "compare sweep cells with a 95% Welch interval, not the runs' combined sd"
provenance:
  origin: "contemporaneous"
  date: "2026-12-12"
paths:
  - "scripts/analyze-sweep.py"
rejected:
  - "difference against sqrt(sd1^2+sd2^2): that is the spread of single runs, not of the mean"
  - "SciPy's ttest_ind: one dependency for one formula"
---

Each cell has only three runs, so the question is how well their *means* are known. The first version compared
the difference with the combined sd of single runs, and called the 16K prefill gain real. With a Welch interval
that gain is not distinguishable from zero.

The interval also shows what a null result can rule out: at 4K context under 3%, at empty context almost nothing.
