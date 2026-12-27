# Results

Raw output. Each folder has the exact commands (`cmd.txt`); all but the smoke test also have the environment (`env.txt`).

| Run | What | Use it? |
|---|---|---|
| `2026-12-12-smoke` | First start, two chat requests | No: two single runs on short prompts |
| `2026-12-12-nsafe` | First search for the lowest N that fits | No: stopped early, a browser was opened during N = 39 |
| `2026-12-12-nsafe-2` | Clean search, N = 40 to 36, one run each | For VRAM: yes. For speed: single runs |
| `2026-12-12-sweep` | First sweep, N = 40 to 37, three runs each | No: N always ran in the same order, too few runs. Made with the scripts at commit `36f042f` |
| `2026-12-12-fr6c-timing` | One 32K cell at N = 37, to estimate time and VRAM | No: a check, not a result |
| `2026-12-12-fr6c` | Blocks 40, 37, 37, 40, five runs, up to 32K context | No: other work on the laptop disturbed some cells, such as the 16K decode in block 3 |
| `2026-12-12-fr6c-2` | The same sweep on an idle laptop | **Yes, the main result** (`summary.txt`) |
| `2026-12-12-moe-cache` | Expert cache of 1200 MiB at four CPU shares, N = 40, 12 prompts per arm | For the ranking: yes. The exact gain is preliminary: the CPU ran at its heat limit, and the runs without the cache were slowed the most |
| `2026-12-13-ac3-1` | AC-3 block 1: N = 40 right after a cold boot, with page-cache snapshots before and after | Only against AC-3 blocks 2 and 3, in the same laptop position |
| `2026-12-13-ac3-1b` | AC-3 block 1 again, after a second cold boot (morning, same position, AC on) | Same as `ac3-1` |
| `2026-12-13-moe-cache-finish-1` | Cache 1200 MiB at CPU shares 0.98, 1.0, 0.95, with pauses and a 10.7K-token prompt per arm | Yes, for the choice of share (0.98, by a rule fixed before the run) |
| `2026-12-13-moe-cache-finish-2` | Share 0.98 against N = 37 without cache, arms 40c / 37 / 37 / 40c | **Yes, the cache result** (`summary.txt`) |
| `2026-12-13-ac3-load-1`, `-load-2` | Load before blocks H and 3 (25 and 20 min), not measured | No: only a record of the load |
| `2026-12-13-ac3-H` | AC-3 block H, right after 65 min of uptime with 25 min of load | With 1b, 2 and 3: no drift |
| `2026-12-13-ac3-2` | AC-3 block 2, after 30 min of rest, cache untouched | With 1b, H and 3 |
| `2026-12-13-ac3-3` | AC-3 block 3, hot again, after dropping the page cache | With 1b, H and 2 |
| `2026-12-13-ub-bench` | llama-bench prompt reading at ubatch 512 / 1024 / 2048, prompts of 2048 and 8192 tokens, six blocks | Yes, except block 1 (another Claude session ran during its first minute) |
| `2026-12-13-ub-probe` | Peak VRAM of the server at ubatch 2048 with a shrinking cache | Yes, for the cache size (900 MiB) |
| `2026-12-13-ub-server` | Chat config against cache 900 + ubatch 2048, ABBA, with a 10.7K-token prompt per arm | **Yes** |
| `2026-12-13-threads-grid` | Server decode with the cache at -t 8 / 4 / 12 / 6 | Yes: -t 8 stays (single arms, no ABBA) |
| `2026-12-13-chat-speed` | Real chat speed on the abliterated build: 8 prompts sent directly, typed in the browser, then directly again | Notes only: not original weights (D-006) |
| `2026-12-26-b12`, `-b12-probe` | B-12 first run: old vs new llama.cpp; stopped when `-lm none` (~16.6 GiB pinned) pushed swap up | No: single blocks; shows that `-ub 4096` needs a smaller cache and that `-lm none` presses RAM too hard here |
| `2026-12-26-b12b`, `-b12b-probe` | B-12 second run: old daily, new daily, new `-ub 4096` with a 500 MiB cache, mirrored ABBA | **Yes, the upgrade result** (`summary.txt`) |
| `2026-12-26-ctx28k` | One conversation grown to 28K tokens on the daily config (original weights, 6a72ead): VRAM, RssAnon and swap per turn | For VRAM and memory: yes. Speeds: no, repeated reference text (notes only) |
| `2026-12-26-oneshot28k` | One fresh 27,963-token prompt in a single message on the daily config (original weights, 6a72ead) | For VRAM: yes. Speeds: no, reference text (notes only) |
| `2026-12-26-b7` | B-7 first run: stopped during the DFlash2 fit, when a crashed probe's core dump pushed 1.4 GiB into zram swap. MTP fitted at stage 0 only with the cache off | No: fit probes only, no measured blocks |
| `2026-12-27-b7` | B-7 second run (no cold boot, preflight gate): fit phase complete (MTP stage 0 at cache 0; DFlash2 no fit at any stage); stopped in block 1, the daily config, when swap grew 1,114 MiB with 4 GiB free and 25.7 GiB in page cache | Fit: yes, peaks identical to the first run. Speeds: no, one block |
| `2026-12-27-b7-abba` | B-7 result: mirrored ABBA a b c c b a on the fits from `2026-12-27-b7`, after a preflight and one warm-up; no drafter beats the daily config. Daily config peak VRAM 5,008 MiB, sampled every 200 ms (B-12 sampled every second: 4,996) | Yes: MTP n-max 2 / 3 decode -24.1% / -28.5% against (a) |
| `2026-12-27-b7-e` | B-7 follow-up: mirrored e b b e, (e) = the daily config with cache 0 and no drafter, (b) = MTP n-max 2 as fitted; separates drafting from losing the cache | Yes, (b) against (e) only: decode -2.8% (95% -12.6 to +6.9); (e) peak VRAM 4,474 MiB (200 ms) |
| `2026-12-27-b10` | B-10 first run, Strata 0.2.44 (engine 0.1.94, q4_lite) against llama.cpp on the same UD-IQ4_XS files: stopped in the fit phase, no blocks. S0 never started (the native pack needs `--spec 2`, which the script removed); S1 (MTP) over 5,025 MiB at every reserve from a loading spike (5,630 MiB for about 20 s, then 4,124 MiB) and without its draft layer from reserve 1,512; S2 (DFlash2) four probes, then stopped | No: fit evidence only (loading spike, S0 startup error, route line). Led to the FR-5 steady-state amendment and B-10b |
| `2026-12-27-b10b` | B-10b: Strata 0.2.44 (engine 0.1.94) against llama.cpp 6a72ead on the same UD-IQ4_XS files, two-tier fit (§39: steady after loaded <= 5,025 MiB, loading spike <= 5,725), mirrored L Lk S0 S0 Lk L. Fitted: L, Lk (L + ngram-simple, lookup 3, drafts up to 12), S0 (Strata, lookup drafting only, reserve 1,512: steady 4,986, spike 4,218). Dropped: S1 (MTP; steady over at 512-1,412, no draft layer at 1,512), S2 (DFlash2; steady over at 512-1,812, 0 cache slots at 1,912) | Yes: S0 decode +15.5% against L (95% +12.0 to +19.0), +29.3% against Lk (+23.7 to +35.0); 10.7K read 1,312-1,353 vs 899-930 tok/s. Lk -10.5% against L. S0 left MemAvailable at about 7.5 GiB (L: about 24 GiB). KV int8 on Strata, f16 on llama.cpp |
| `2026-12-27-sd-quality` | S-D item 2: greedy (temperature 0), thinking off, 128 tokens, the 12 short prompts, L (daily config) and S0 (Strata, reserve 1,512), each twice on one start, original UD-IQ4_XS weights | Not a quality eval. The baseline is each engine's first pass after a fresh start, since llama.cpp repeats exactly across restarts (B-7, B-12) but not within one start (here 1 of 12 identical, L and S0 alike). First passes, L against S0: 0 of 12 identical, median identical prefix 13 tokens; the forks fall at near-ties, between the same alternatives |
| `2026-12-27-sd-ram-gate` | S-D 3 first attempt: stopped by the preflight's GPU check before anything started (Chromium's GPU process holds a 14 MiB context on the NVIDIA card, VRAM 48 MiB). Led to the apps-open rule: each context <= 64 MiB, VRAM <= 60 MiB | No: preflight only |
| `2026-12-27-sd-ram` | S-D 3: Strata S0 (reserve 1,512, conversation cache 1,024 MiB) with Tyler's usual apps open (browsers 11,283 MiB RSS, Telegram 479 MiB; GPU gate passed at 51 MiB) | Yes, for RAM: the harm guard stopped S0 as it loaded, MemAvailable 21,520 -> 3,575 MiB with the engine at 19,641 MiB RSS (19.2 GiB); swap 830 -> about 3,100 MiB as the apps were pushed out. The L block did not run. No decode numbers |
