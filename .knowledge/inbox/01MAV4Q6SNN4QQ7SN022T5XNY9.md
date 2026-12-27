---
id: "01MAV4Q6SNN4QQ7SN022T5XNY9"
kind: "gotcha"
summary: "llama.cpp ngram-simple ignores --spec-draft-n-max: its draft length is --spec-ngram-simple-size-m (default 48)"
provenance:
  origin: "contemporaneous"
  date: "2026-12-27"
paths:
  - "scripts/b10b-test.sh"
---

In llama.cpp 6a72ead, `--spec-draft-n-max` sets `params.speculative.draft.n_max` (common/arg.cpp:4319), which only the
draft-model types read (common/speculative.cpp:3093). `--spec-type ngram-simple` drafts `--spec-ngram-simple-size-m`
tokens (default 48) after a match of `--spec-ngram-simple-size-n` tokens (default 12) (speculative.cpp:2524, 3096); the
server caps a draft only by the context and the tokens left (tools/server/server-context.cpp:656).

B-10b's arm Lk therefore uses `--spec-ngram-simple-size-n 3 --spec-ngram-simple-size-m 12`, shaped like Strata's prompt
lookup (`--suffix-draft 3`, `--lookup-max-t 12`). Tyler chose this over the literal `--spec-draft-n-max 2`, which would
have been a no-op.
