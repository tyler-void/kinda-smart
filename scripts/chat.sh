#!/usr/bin/env bash
# Private chat at http://localhost:8080. Starts as the ORIGINAL model; change it live in the page or with scripts/dial.sh.
# Runs in the foreground: Ctrl+C stops it. Offline, this machine only, other websites blocked.
cd "$(dirname "$0")/.." || exit 1
export LLAMA_CACHE=$PWD/models
[ -f ui/dist/dial.js ] || scripts/build-ui.sh || exit 1
cmd=(llama.cpp/build/bin/llama-server -hf unsloth/Qwen4-35B-A3B-GGUF:UD-IQ4_XS --offline --no-mmproj
  --host 127.0.0.1 --port 8080 --cors-origins localhost
  --path ui/dist
  -ngl 99 --n-cpu-moe 40 -c 32768 -fa on --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU
  --lora-scaled models/lora/Qwen4-35B-A3B-abliterated-P3-LoRA-r2-F16.gguf:0   # not --lora-init-without-apply: at 87fc32a the server still reports strength 1
  --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0)
echo "+ ${cmd[*]}"
exec "${cmd[@]}"
