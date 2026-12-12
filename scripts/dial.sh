#!/usr/bin/env bash
# Set the uncensored add-on's strength on the running chat server: 0 = original, 1 = full. No argument: show it.
# Usage: scripts/dial.sh [0..1]
U=http://127.0.0.1:8080/lora-adapters
if [ $# -gt 0 ]; then
  [[ $1 =~ ^(0(\.[0-9]+)?|1(\.0+)?)$ ]] || { echo "strength must be between 0 and 1"; exit 1; }
  curl -fsS "$U" -H 'Content-Type: application/json' -d "[{\"id\":0,\"scale\":$1}]" >/dev/null || exit 1
fi
curl -fsS "$U" | jq -r '.[]|"uncensored strength: \(.scale)"'
