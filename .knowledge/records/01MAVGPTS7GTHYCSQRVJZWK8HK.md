---
id: "01MAVGPTS7GTHYCSQRVJZWK8HK"
kind: "decision"
summary: "the 64K agent-trial server uses a 300 MiB MoE cache with q8_0 KV for the trial only; daily config unchanged"
provenance:
  origin: "oral"
  source: "Tyler, 2026-12-27"
  date: "2026-12-27"
paths:
  - "scripts/agent-fit.sh"
  - "scripts/agent-pilot.sh"
rejected:
  - "cache 500 MiB at 64K q8_0: steady 5,173 MiB, over the 5,025 limit"
  - "cache 400 MiB: steady 5,073 MiB, over"
  - "f16 KV at 64K: about +800 MiB over the 32K daily config, no fit"
  - "changing the daily chat config to 64K: not decided; the trial records decode per task first"
---

For the coding-agent trial (OpenCode primary, Claude Code comparison), llama-server runs the daily flags with
-c 65536 -ctk q8_0 -ctv q8_0 and --moe-cache-mib 300, original weights, alias qwen4-35b-a3b-local. The fit probe
(results/2026-12-27-agent-fit) stepped the cache down by 100 MiB with the ~28K prompt: 300 MiB gave steady 4,973 MiB and a
4,869 MiB loading spike (spec §39 tiers 5,025 / 5,725); KV at 64K is 680 MiB. A tool-call request on
/v1/chat/completions returned finish tool_calls with the right arguments.

Tyler's word: the 300 MiB cache is for this trial only; decode is recorded per task, and the daily config
(chat.sh, cache 500 MiB at 32K, f16 KV) does not change.
