# Coding-agent trial tasks (keyline)

Each task runs in a fresh scratch clone of keyline (`git clone --local`, under the git-ignored `models/agent-trial/`).
`setup.sh` runs in the clone and is committed there as "task setup", so a check can diff against it. The agent sees only
the clone and `prompt.txt`. `check.sh <clone>` exits 0 on success; it may use files in `hidden/`, which the agent never
sees. Every check runs the same dev step as the dev-mode test: keyline's unit tests (`-m "not officecli and not slow"`)
and `ruff check --no-cache`.
