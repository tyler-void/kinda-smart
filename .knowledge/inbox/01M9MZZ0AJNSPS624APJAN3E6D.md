---
id: "01M9MZZ0AJNSPS624APJAN3E6D"
kind: "decision"
summary: "MoE cache tests use a different prompt per request and a no-cache arm first and last"
provenance:
  origin: "contemporaneous"
  date: "2026-12-12"
paths:
  - "scripts/moe-cache-test.sh"
  - "scripts/moe-cache-prompts.json"
rejected:
  - "repeating one greedy prompt: it replays the same expert routing and flatters the cache"
  - "only the share grid: without a plain N=40 arm there is nothing to compare with, and drift stays hidden"
---

The cache keeps the experts that recent tokens used, so its hit rate depends on the text. Five different prompts per
kind (English, Vietnamese, code) are closer to a real chat than one prompt five times. Every arm gets the same prompts,
so the arms are compared prompt by prompt.

The first request of each kind is left out, because it fills the cache with that kind's experts.
