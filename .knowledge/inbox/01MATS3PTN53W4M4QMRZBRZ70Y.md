---
id: "01MATS3PTN53W4M4QMRZBRZ70Y"
kind: "gotcha"
summary: "a crashing llama-server (~20 GiB process) left a 760 MB core; tests start it with ulimit -c 0 and GGML_NO_BACKTRACE=1"
provenance:
  origin: "contemporaneous"
  date: "2026-12-27"
paths:
  - "scripts/b7-test.sh"
---

On 2026-12-27 a DFlash2 fit probe crashed with a CUDA out-of-memory error. systemd-coredump took 6 s (10:33:46-10:33:52)
to process the crash of the ~20 GiB process and wrote a 759.5 MB core. In the same seconds swap (zram, swappiness 180) rose
by 1.4 GiB while available RAM stayed above 26 GiB, and the swap guard stopped the whole test. That the dump caused the
swap rise is inferred from the timing only; nothing else was measured that would show it.

systemd-coredump only processes a dump when the process's RLIMIT_CORE allows it, and ggml skips its gdb backtrace when
GGML_NO_BACKTRACE is set (ggml/src/ggml.c). So b7-test.sh starts the server as
`( ulimit -c 0; GGML_NO_BACKTRACE=1 exec llama-server ... )`, which keeps the server's PID for the samplers.
Probes whose server crashes count as not fitting.
