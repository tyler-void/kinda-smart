---
id: "01MAVFXKBY9H9J5EPWXT3K42C0"
kind: "gotcha"
summary: "keyline's .venv has keyline installed editable: tests in a clone import the original repo's code unless src comes first"
provenance:
  origin: "contemporaneous"
  date: "2026-12-27"
paths:
  - "agent-tasks/mkclone.sh"
  - "agent-tasks/common.sh"
---

keyline's own .venv installs keyline in editable mode (_editable_impl_keyline.pth points at ~/Documents/Projects/keyline/src).
Running a scratch clone's tests with that venv therefore imports the original repo's code, not the clone's: a bug planted
in the clone (T1, round_half_away) passed every unit test until this was found (2026-12-27).

agent-tasks/mkclone.sh gives each clone its own venv (.venv-trial: keyline's base Python 3.11, a .pth with the clone's
src first and keyline's site-packages after, ruff linked), so the clone's code is what runs. Nothing is installed.
