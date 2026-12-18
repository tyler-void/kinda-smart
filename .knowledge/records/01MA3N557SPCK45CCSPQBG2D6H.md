---
id: "01MA3N557SPCK45CCSPQBG2D6H"
kind: "decision"
summary: "launch.sh starts only models whose chat template hash was reviewed by hand"
provenance:
  origin: "contemporaneous"
  date: "2026-12-18"
paths:
  - "scripts/launch.sh"
  - "scripts/gguf-template-sha.py"
rejected:
  - "scanning templates for URLs or shell words: an injected instruction can avoid every pattern"
  - "trusting the uploader: the 2026 malicious repos looked like ordinary uncensored GGUF uploads"
---

A GGUF file carries its own Jinja chat template, and in 2026 malicious Hugging Face repos used it to slip
instructions to AI agents that run tools. Pinning a hash means any change to the template, however it is worded, stops
the launch until someone reads it and adds the new hash. The hash covers every `tokenizer.chat_template*` key, so an
extra named template can't slip past.

The Unsloth Qwen4-35B-A3B UD-IQ4_XS template and SC117's abliterated build are byte-identical (reviewed 2026-12-18).
`chat.sh` alone does not check; start through `launch.sh`.
