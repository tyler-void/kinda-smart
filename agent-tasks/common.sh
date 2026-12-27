# sourced by the checks: unit tests and ruff in a clone, using keyline's own .venv (read-only)
# the clone's own .venv-trial (agent-tasks/mkclone.sh): its src comes first, keyline's packages after
units() { ( cd "$1" && PYTHONDONTWRITEBYTECODE=1 .venv-trial/bin/python -m pytest -q -p no:cacheprovider -m "not officecli and not slow" tests/unit "${@:2}" ) > /dev/null 2>&1; }
lint() { ( cd "$1" && .venv-trial/bin/ruff check --no-cache . ) > /dev/null 2>&1; }
changed() { git -C "$1" diff --name-only HEAD; git -C "$1" ls-files --others --exclude-standard; }   # since "task setup"
