---
id: "01M9PRF0B5X47QTABKV7XN0CJ7"
kind: "decision"
summary: "the §33 finishing test picks its share before running: fastest mean decode, lower share within 1% wins"
provenance:
  origin: "contemporaneous"
  date: "2026-12-13"
paths:
  - "scripts/moe-cache-finish.sh"
rejected:
  - "choosing the share after looking at the results: invites picking noise"
  - "fastest share outright: a share near 1.0 can win by noise, and lower shares keep the cache updating"
---

Part 2 compares one cache setting with N=37, so the setting must be fixed by a rule written before part 1 runs. Within
1% the difference is about the size of run-to-run noise, so the lower share is preferred: at 1.0 the cache stops
taking new experts once it is full.

Every arm gets the same pauses (5 s after each request, 30 s between arms) and one ~10K-token prompt, to check that
the cache leaves prompt reading unchanged.
