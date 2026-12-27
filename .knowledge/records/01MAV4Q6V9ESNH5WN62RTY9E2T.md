---
id: "01MAV4Q6V9ESNH5WN62RTY9E2T"
kind: "gotcha"
summary: "Strata's native UD-IQ4_XS pack won't start without --spec 2+; with no --mtp, --spec 2 is prompt-lookup drafting"
provenance:
  origin: "contemporaneous"
  date: "2026-12-27"
paths:
  - "scripts/b10b-test.sh"
  - "scripts/b10-test.sh"
---

Strata engine 0.1.94 on the native (IQ) pack exits with code 2 at start without `--spec T` (T >= 2): "...is a native
(IQ) pack: it needs --native SHARD1, --spec T (T >= 2) and --prefill CHUNK". B-10 removed `--spec` from S0 and all 35 S0
probes died this way.

Setup's drafter-off profile keeps `--spec 2`. Without `--mtp` or `--draft`, the engine still drafts by prompt lookup
("suffix drafts", `--suffix-draft 3`, windows up to `--lookup-max-t 12`): one launch accepted 3 of 19 drafts on a chat
prompt and 218 of 224 on a copy prompt. So a Strata arm with no draft model is "lookup drafting only", not "no drafter",
and its fair llama.cpp partner is ngram-simple (B-10b arm Lk), not the plain daily config.
