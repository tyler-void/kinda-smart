#!/usr/bin/env bash
# Coding-agent trial (Tyler, 2026-12-27): run one harness command under bubblewrap.
#   / read-only; $HOME masked by a tmpfs; /tmp a fresh tmpfs; read-write only the dirs given with --rw;
#   keyline's .venv and uv's Python read-only (the task clone's .venv-trial needs them); --ro dirs read-only.
#   The network is shared (the harness must reach 127.0.0.1:8080). HTTP(S)_PROXY point at an unused local port and
#   NO_PROXY=127.0.0.1,localhost, so proxy-aware clients fail closed off the box. HOME is the state dir's home/.
# Usage: scripts/agent-sandbox.sh --state DIR [--rw DIR]... [--ro DIR]... [--env K=V]... -- cmd args...
set -euo pipefail
STATE=; RW=(); RO=(); ENV=()
while [ $# -gt 0 ]; do
  case $1 in
    --state) STATE=$2; shift 2;;
    --rw) RW+=("$2"); shift 2;;
    --ro) RO+=("$2"); shift 2;;
    --env) ENV+=(--setenv "${2%%=*}" "${2#*=}"); shift 2;;
    --) shift; break;;
    *) echo "agent-sandbox: unknown $1" >&2; exit 2;;
  esac
done
[ -n "$STATE" ] && [ $# -gt 0 ] || { echo "usage: agent-sandbox.sh --state DIR [--rw DIR]... -- cmd" >&2; exit 2; }
mkdir -p "$STATE/home" "$STATE/xdg/config" "$STATE/xdg/data" "$STATE/xdg/cache" "$STATE/xdg/state"
K=$HOME/Documents/Projects/keyline
NOPORT=127.0.0.1:9   # discard port, nothing listens: a proxied request fails at once
args=(--ro-bind / / --dev /dev --proc /proc --tmpfs /tmp --tmpfs "$HOME"
  --ro-bind "$K/.venv" "$K/.venv" --ro-bind "$HOME/.local/share/uv/python" "$HOME/.local/share/uv/python"
  --bind "$STATE" "$STATE")
for d in "${RW[@]}"; do args+=(--bind "$d" "$d"); done
for d in "${RO[@]}"; do args+=(--ro-bind "$d" "$d"); done
exec bwrap "${args[@]}" --unshare-pid --die-with-parent --new-session --chdir "${RW[0]:-$STATE}" \
  --setenv HOME "$STATE/home" \
  --setenv XDG_CONFIG_HOME "$STATE/xdg/config" --setenv XDG_DATA_HOME "$STATE/xdg/data" \
  --setenv XDG_CACHE_HOME "$STATE/xdg/cache" --setenv XDG_STATE_HOME "$STATE/xdg/state" \
  --setenv TMPDIR /tmp \
  --setenv HTTPS_PROXY "http://$NOPORT" --setenv HTTP_PROXY "http://$NOPORT" --setenv ALL_PROXY "http://$NOPORT" \
  --setenv https_proxy "http://$NOPORT" --setenv http_proxy "http://$NOPORT" --setenv all_proxy "http://$NOPORT" \
  --setenv NO_PROXY "127.0.0.1,localhost" --setenv no_proxy "127.0.0.1,localhost" \
  "${ENV[@]}" -- "$@"
