---
id: "01MATS3PTN53W4M4QMRZBRZ70Y"
kind: "gotcha"
summary: "test servers run with ulimit -c 0 and GGML_NO_BACKTRACE=1: no 760 MB cores, no gdb backtraces with local paths"
provenance:
  origin: "contemporaneous"
  date: "2026-12-27"
paths:
  - "scripts/b7-test.sh"
---

On 2026-12-27 a DFlash2 fit probe crashed with a CUDA out-of-memory error. systemd-coredump took 6 s (10:33:46-10:33:52)
to process the crash of the ~20 GiB process and wrote a 759.5 MB core, and ggml's abort handler attached gdb and printed a
backtrace into the server log. That backtrace held home paths and a private term; the publish gate refused the push.

Swap rose by 1.4 GiB in the same seconds, and at first that was put down to the dump, from the timing alone. The next run
(no crash, no dump) showed the same kind of rise in the daily config's 10.7K prompt with 4 GiB free and 25.7 GiB in page
cache, so the dump is probably not what moved memory to swap.

systemd-coredump only processes a dump when the process's RLIMIT_CORE allows it, and ggml skips its gdb backtrace when
GGML_NO_BACKTRACE is set (ggml/src/ggml.c). So b7-test.sh starts the server as
`( ulimit -c 0; GGML_NO_BACKTRACE=1 exec llama-server ... )`, which keeps the server's PID for the samplers. The CUDA error
lines still name source files by absolute path; mask them before committing a crash log. Probes whose server crashes count
as not fitting.
