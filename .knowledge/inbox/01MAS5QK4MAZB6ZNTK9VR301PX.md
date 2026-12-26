---
id: "01MAS5QK4MAZB6ZNTK9VR301PX"
kind: "decision"
summary: "chat.sh uncensored: llama.cpp 6a72ead, ubatch 4096, 500 MiB cache (B-12 winner)"
provenance:
  origin: "contemporaneous"
  date: "2026-12-26"
paths:
  - "scripts/chat.sh"
  - "scripts/launch.sh"
supersedes: "01MAS4CA3W390WZAYR2CRZXGSZ"
rejected:
  - "87fc32a with ub 2048 and a 900 MiB cache: the B-12 reference, 4.5% slower to write and 30% slower to read"
  - "6a72ead with ub 4096 and the 900 MiB cache: peak 5396 MiB, over the 5025 limit"
  - "the fit option (moe-cache-fit): it found no room for a cache on this card at 32K context"
  - "load mode none for the in-graph lookup: shelved; pinning ~16.6 GiB pushed 741 MiB to swap within 40 s on a cold boot (n-gram table stayed lazy)"
---

B-12 (results/2026-12-26-b12b), mirrored ABBA on the original weights: decode +4.8% (95% +3.4 to +6.2) over the old
daily config, larger than the between-block spread of either setting; 10.7K-token prompt 972 / 1111 against 740 / 709
tok/s. Peak VRAM 4996 MiB.

Cache hit rates (server logs, ubatch <= 8): old build 46.43%, new build with the same flags 51.80%, new build with
ub 4096 and a 500 MiB cache 54.12%. The new build alone gave +5.4 points at the same 900 MiB cache; lending the larger
prompt buffers to the cache while writing lets a 500 MiB cache add +2.3 points more.

The original-model path stays on 87fc32a until it is tested on 6a72ead with the add-on; borrowing and the ub 4096
prompt gain don't depend on the CPU share, and 6a72ead checks a LoRA's expert count (5e13c87).

Corrects record 01MAS4CA3W390WZAYR2CRZXGSZ, whose rejected line said load mode none "pins ~27.4 GiB": that number added
the pinned buffer (16,973 MiB) and the lazy, file-backed n-gram table (10,986 MiB).
