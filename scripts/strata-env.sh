#!/usr/bin/env bash
# Run a Strata command with every folder it writes inside the project (B-10, Tyler 2026-12-27):
# XDG state / config / cache / data, the CUDA JIT cache, Hugging Face's cache and temporary files all go under
# models/strata/ (git-ignored). The engine is the pinned strata-engine 0.1.94 (cuda13). Nothing here updates itself.
# Usage: scripts/strata-env.sh <command> [args...]     e.g. scripts/strata-env.sh strata --version
set -u
cd "$(dirname "$0")/.." || exit 1
S=$PWD/models/strata
export XDG_STATE_HOME=$S/xdg/state XDG_CONFIG_HOME=$S/xdg/config XDG_CACHE_HOME=$S/xdg/cache XDG_DATA_HOME=$S/xdg/data
export CUDA_CACHE_PATH=$S/cuda-cache HF_HOME=$S/xdg/cache/huggingface TMPDIR=$S/tmp
export STRATA_ENGINE=$S/engine-0.1.94/strata
export PATH=$S/control-0.1.96/bin:$PATH
mkdir -p "$XDG_STATE_HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$CUDA_CACHE_PATH" "$HF_HOME" "$TMPDIR"
exec "$@"
