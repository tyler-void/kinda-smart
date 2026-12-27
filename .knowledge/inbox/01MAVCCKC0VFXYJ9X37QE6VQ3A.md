---
id: "01MAVCCKC0VFXYJ9X37QE6VQ3A"
kind: "gotcha"
summary: "Chromium keeps a 14 MiB NVIDIA context though it draws on Intel: an only-compositor gate fails with it open"
provenance:
  origin: "contemporaneous"
  date: "2026-12-27"
paths:
  - "scripts/gpu-contexts.sh"
  - "scripts/preflight.sh"
  - "scripts/sd-ram-test.sh"
---

With Tyler's browsers open, nvidia-smi lists Chromium's GPU process as a C+G context of 14 MiB on the RTX 3060 (VRAM in
use 48-51 MiB against 29 at idle), though Chromium renders on the Intel GPU (renderD128, vendor 0x8086; the NVIDIA card
is renderD129). The measured-run preflight's "no GPU process but the compositor" therefore fails whenever Chromium runs
(results/2026-12-27-sd-ram-gate).

For runs with apps open (APPS=1 scripts/preflight.sh, scripts/sd-ram-test.sh) Tyler set the rule on 2026-12-27: every
NVIDIA context besides the compositor's <= 64 MiB and VRAM in use <= 60 MiB before Strata starts (spec §39 bars
GPU-heavy apps, not every context). scripts/gpu-contexts.sh lists the contexts, named from /proc because nvidia-smi
cuts long names. Measured runs keep the strict gate.
