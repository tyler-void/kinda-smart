---
id: "01MAV4Q6WN37GVJS0SCD2AKC7P"
kind: "gotcha"
summary: "find Strata's engine by command line, not pgrep -x strata: B-10 never found it, so it had no RSS/PSS"
provenance:
  origin: "contemporaneous"
  date: "2026-12-27"
paths:
  - "scripts/b10b-test.sh"
---

The engine executable is named `strata` (.../shapes/q4_lite/engine/0.1.94-linux-x86_64-cuda-cuda13/strata, started by
Control with `--serve`), yet `pgrep -x strata` found no process in any B-10 probe or in the S0 launch, so B-10 has no
sample-*.csv (no RSS/PSS). B-10b found why: the running engine's comm is `strata-host` (its exe is still .../strata;
Control's `strata serve` is `python3`). b10b-test.sh uses
`pgrep -f 'engine/0\.1\.94-linux-x86_64-cuda-cuda13/strata --serve'` and logs the process's comm and exe.

Also: Strata's engine peaks about 20 s into loading (5,630 MiB for S1 on this card) and settles far lower (4,124 MiB);
fit rules split the VRAM log at loaded:true (spec §39).
