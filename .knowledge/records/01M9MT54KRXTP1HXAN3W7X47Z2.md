---
id: "01M9MT54KRXTP1HXAN3W7X47Z2"
kind: "gotcha"
summary: "start the LoRA with --lora-scaled FILE:0; --lora-init-without-apply runs at strength 1"
provenance:
  origin: "contemporaneous"
  date: "2026-12-12"
paths:
  - "scripts/chat.sh"
---

At llama.cpp 87fc32a, `llama-server --lora-init-without-apply` still applies the adapter at full strength: the
next-token probabilities were identical to strength 1 until `/lora-adapters` was set. The chat would silently
start uncensored. With `--lora-scaled FILE:0` they match a server that has no adapter loaded.

Check again after updating llama.cpp.
