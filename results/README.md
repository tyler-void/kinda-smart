# Results

Raw output. Each folder has the exact commands (`cmd.txt`); all but the smoke test also have the environment (`env.txt`).

| Run | What | Use it? |
|---|---|---|
| `2026-12-12-smoke` | First start, two chat requests | No: two single runs on short prompts |
| `2026-12-12-nsafe` | First search for the lowest N that fits | No: stopped early, a browser was opened during N = 39 |
| `2026-12-12-nsafe-2` | Clean search, N = 40 to 36, one run each | For VRAM: yes. For speed: single runs |
| `2026-12-12-sweep` | llama-bench, N = 40 to 37 at three context depths, three runs each | Preliminary (`summary.txt`). N always ran in the same order. Made with the scripts at commit `36f042f` |
