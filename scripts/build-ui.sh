#!/usr/bin/env bash
# Copy the built Llama Chat UI to ui/dist and add ui/dial.js to it. Does not modify llama.cpp/.
set -eu
cd "$(dirname "$0")/.."
SRC=llama.cpp/build/ui/apps/chat/dist; OUT=ui/dist
[ -f "$SRC/index.html" ] || { echo "no built UI in $SRC: build llama-server first"; exit 1; }
mkdir -p "$OUT"; cp -r "$SRC/." "$OUT/"; cp ui/dial.js "$OUT/dial.js"
H=$(cat "$SRC/index.html" ui/dial.js | sha256sum | cut -c1-8)
sed -i "s|</body>|<script src=\"./dial.js?$H\" defer></script></body>|" "$OUT/index.html"
sed -i "s|\`llama-ui-\${|\`llama-ui-dial-$H-\${|" "$OUT/service-worker.js"   # new cache name, so browsers drop the old page
grep -q "dial.js?$H" "$OUT/index.html" && grep -q "llama-ui-dial-$H" "$OUT/service-worker.js" || { echo "UI layout changed: dial not added"; exit 1; }
echo "ui/dist ready (dial $H)"
