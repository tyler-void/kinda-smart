#!/usr/bin/env bash
# Private chat at http://localhost:8080.
#   scripts/chat.sh              the full uncensored (abliterated) build with the expert cache: the default (D-009), no dial
#   scripts/chat.sh uncensored   the same; kept so older commands still work
#   scripts/chat.sh original     original model plus the add-on at strength 0; change it live in the page or with scripts/dial.sh
# Benchmarks never use this script: they name the original model file themselves (D-006).
# Runs in the foreground: Ctrl+C stops it. Offline, this machine only, other websites blocked.
cd "$(dirname "$0")/.." || exit 1
export LLAMA_CACHE=$PWD/models
[ -f ui/dist/dial.js ] || scripts/build-ui.sh || exit 1
# personal default settings for the chat page (system prompt), kept out of git in local/
UI_CONFIG=(); [ -f local/ui-config.json ] && UI_CONFIG=(--ui-config-file local/ui-config.json)
case "${1:-uncensored}" in
  original)
    # stays on 87fc32a until tested on 6a72ead with the add-on (borrowing and the ub 4096 prompt gain don't need the CPU share)
    # --lora-scaled FILE:0, not --lora-init-without-apply: at 87fc32a the server still runs that at strength 1
    model=(-hf unsloth/Qwen4-35B-A3B-GGUF:UD-IQ4_XS --offline --no-mmproj
      --lora-scaled models/lora/Qwen4-35B-A3B-abliterated-P3-LoRA-r2-F16.gguf:0) ;;
  uncensored)
    # B-12 (2026-12-26): llama.cpp 6a72ead with ubatch 4096 and a 500 MiB cache, against 87fc32a's ub 2048 + 900 MiB:
    # decode +4.8% (95% +3.4 to +6.2), 10.7K prompt ~720 -> ~1040 tok/s, peak VRAM 4996 of 5025 MiB.
    # The new build borrows the compute buffers as cache while writing, so the smaller cache still hits more often.
    # Not with the add-on: a LoRA turns the CPU share off
    BIN=llama.cpp-6a72ead/build/bin
    model=(-m models/uncensored/UD-IQ4_XS/Qwen4-35B-A3B-abliterated-UD-IQ4_XS-00001-of-00002.gguf
      --moe-cache-mib 500 --moe-cache-cpu-share 0.98 -b 4096 -ub 4096) ;;
  *) echo "usage: scripts/chat.sh [uncensored|original]   (default: uncensored)"; exit 1 ;;
esac
cmd=("${BIN:-llama.cpp/build/bin}/llama-server" "${model[@]}"
  --host 127.0.0.1 --port 8080 --cors-origins localhost
  --path ui/dist "${UI_CONFIG[@]}"
  -ngl 99 --n-cpu-moe 40 -c 32768 -fa on --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU
  --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0)
echo "+ ${cmd[*]}"
exec "${cmd[@]}"
