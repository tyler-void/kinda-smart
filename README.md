# kinda-smart

How far does a 6 GB laptop GPU get you with Qwen4-35B-A3B, a model five times its size?

**About 37 tokens per second**, with most of the experts in system RAM and llama.cpp doing the rest.

## Results

RTX 3060 Laptop (6 GB, 80 W), i7-11800H, 2 × 16 GB DDR4-3200, NVMe. Model: `unsloth/Qwen4-35B-A3B-GGUF`, UD-IQ4_XS (32 GB). llama.cpp `87fc32a`, CUDA 13.5.1. Tokens per second, 2026-12-12.

| Context | Decode, N = 40 | Decode, N = 37 | Gain at N = 37 (95% interval) | Prefill, N = 40 | Prefill, N = 37 |
|---|---|---|---|---|---|
| Empty | 37.4 | 38.9 | +3.8% to +4.3% | 432 | 446 |
| 4K | 36.9 | 38.2 | +3.0% to +3.9% | 471 | 487 |
| 16K | 36.5 | 37.9 | +3.5% to +4.0% | 463 | 479 |
| 32K | 36.2 | 37.4 | +3.4% to +3.7% | 450 | 467 |

N is `--n-cpu-moe`: how many layers keep their expert weights in RAM. Context is the number of tokens already read. Peak VRAM at 32K is 3642 MiB for N = 40 and 4904 MiB for N = 37, of 5825 usable.

- **Moving three expert layers to the GPU makes decode about 4% faster,** for about 1.25 GB of VRAM.
- **Long context is cheap.** With 32K tokens in context, decode is 3 to 4% slower than with none.
- **N = 37 is the lowest that fits** with 800 MiB of VRAM to spare, in the server at 32K context.
- **The first call after a pause is slower,** by 0 to 3 tok/s. It is left out of the averages.

**How it was measured:** four blocks in the order 40, 37, 37, 40, with five runs per cell and the first one left out, on an idle laptop. The two blocks for each N agree closely. Two earlier sweeps are kept in [`results/`](results/): they had too few runs in a fixed order, and background activity. Absolute speeds moved by about 5% between sessions, so compare N values within one sweep only. One machine, one driver, one quant, and laptop cooling.

## Reproduce it

You need an NVIDIA GPU with CUDA, 32 GB of RAM, about 40 GB of disk, and `jq`. The scripts assume Arch Linux and a wlroots desktop for the environment capture.

1. Build llama.cpp inside this folder. `-j 8` is the number of physical cores here.

   ```sh
   git clone https://github.com/ggml-org/llama.cpp && git -C llama.cpp checkout 87fc32a
   cmake -S llama.cpp -B llama.cpp/build -DGGML_CUDA=ON -DCMAKE_BUILD_TYPE=Release > llama.cpp/configure.log 2>&1
   cmake --build llama.cpp/build -j 8 --target llama-server llama-bench
   ```

2. Download the model (32 GB) by starting the server once. Stop it with Ctrl+C when it says it is listening.

   ```sh
   LLAMA_CACHE=$PWD/models llama.cpp/build/bin/llama-server -hf unsloth/Qwen4-35B-A3B-GGUF:UD-IQ4_XS --no-mmproj --port 8080 -ngl 99 --n-cpu-moe 40 -c 32768 -fa on --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU
   ```

3. Close your browsers, then run the sweep (about 30 minutes) and leave the machine alone. It alternates N = 40, 37, 37, 40, with five runs per cell.

   ```sh
   scripts/sweep.sh results/my-run
   python3 -I scripts/analyze-sweep.py results/my-run
   ```

On another card, find your own lowest N first: set `LIMIT` in `scripts/find-nsafe.sh` to your usable VRAM minus 800 MiB, then run `scripts/find-nsafe.sh results/my-nsafe`.

## Chat with it

```sh
scripts/chat.sh
```

Opens Llama Chat at http://localhost:8080, for this machine only.

**The default is an abliterated build, not the original model.** It is [SC117's build](https://huggingface.co/SC117/Qwen4-35B-A3B-abliterated-UD-GGUF), whose weights were edited to remove most refusals. It is not an official Qwen release. It runs with the expert cache and a larger batch (cache 900 MiB, CPU share 0.98, `-b 2048 -ub 2048`). **All speed numbers in this repository were measured on the original weights**, not on this build.

Only its first file (20.5 GB) differs from the original model. The second file is identical, so it is shared through a hard link and takes no extra space:

```sh
D=models/uncensored/UD-IQ4_XS; F=Qwen4-35B-A3B-abliterated-UD-IQ4_XS; mkdir -p $D
curl -L -C - -o $D/$F-00001-of-00002.gguf https://huggingface.co/SC117/Qwen4-35B-A3B-abliterated-UD-GGUF/resolve/main/UD-IQ4_XS/$F-00001-of-00002.gguf
ln "$(readlink -f models/models--unsloth--*/snapshots/*/UD-IQ4_XS/*-00002-of-00002.gguf)" $D/$F-00002-of-00002.gguf
```

**To chat with the original model instead:**

```sh
scripts/chat.sh original
```

This loads the original with a small add-on from the same author, which also removes refusals, at strength 0. A control in the top right corner of the page sets its strength from 0 to 1. It is there for a separate study. Download it once:

```sh
mkdir -p models/lora && curl -L -o models/lora/Qwen4-35B-A3B-abliterated-P3-LoRA-r2-F16.gguf https://huggingface.co/SC117/Qwen4-35B-A3B-abliterated-UD-GGUF/resolve/main/Qwen4-35B-A3B-abliterated-P3-LoRA-r2-F16.gguf
```

`scripts/chat.sh uncensored` still works and starts the default.

## Scripts

| Script | Does |
|---|---|
| `env-capture.sh` | Prints the environment for a run |
| `find-nsafe.sh` | Finds the lowest N that fits in VRAM |
| `sweep.sh`, `sample.sh` | Runs the benchmark and samples clocks, temperatures and memory |
| `analyze-sweep.py` | Summarises a sweep and compares N values with 95% intervals |
| `chat.sh`, `dial.sh`, `build-ui.sh` | Chat server, add-on strength, chat page with the control |
| `publish_gate.py` | Blocks a push that would leak private details |

Contributors: run `git config core.hooksPath .githooks` once. The gate needs `gitleaks` and a private terms file.

## License

The code and the results in this repository are under the [MIT License](LICENSE).

The model files are not in this repository. They are downloaded separately and keep their own licences, as stated on their model cards:

| Model | Licence |
|---|---|
| [Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B) | Apache-2.0 |
| [Unsloth GGUF](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF) | Apache-2.0 |
| [SC117 full uncensored build](https://huggingface.co/SC117/Qwen4-35B-A3B-abliterated-UD-GGUF) | Apache-2.0, "inherited from Qwen" |
| [SC117 LoRA add-on](https://huggingface.co/SC117/Qwen4-35B-A3B-abliterated-UD-GGUF) | Same repository, Apache-2.0; the card does not name a separate licence for the LoRA |
