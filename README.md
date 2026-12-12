# kinda-smart

How far does a 6 GB laptop GPU get you with Qwen4-35B-A3B, a model five times its size?

**About 38 tokens per second**, with the experts in system RAM and llama.cpp doing the rest.

## Results

RTX 3060 Laptop (6 GB, 80 W), i7-11800H, 2 × 16 GB DDR4-3200, NVMe. Model: `unsloth/Qwen4-35B-A3B-GGUF`, UD-IQ4_XS (32 GB). llama.cpp `87fc32a`, CUDA 13.5.1. Tokens per second, mean ± sd of three runs, 2026-12-12.

| N | Prefill, empty | Prefill, 4K | Prefill, 16K | Decode, empty | Decode, 4K | Decode, 16K | Peak VRAM |
|---|---|---|---|---|---|---|---|
| 40 | 412.7 ± 23.0 | 473.9 ± 0.5 | 475.7 ± 6.8 | 37.6 ± 1.9 | 38.7 ± 0.4 | 37.9 ± 1.2 | 3240 MiB |
| 39 | 460.0 ± 10.1 | 498.8 ± 2.0 | 484.1 ± 1.8 | 39.6 ± 1.5 | 39.5 ± 0.5 | 37.8 ± 1.2 | 3670 MiB |
| 38 | 427.8 ± 46.9 | 499.6 ± 1.8 | 495.1 ± 3.0 | 39.9 ± 0.2 | 38.6 ± 1.4 | 38.5 ± 0.4 | 4086 MiB |
| 37 | 462.3 ± 10.2 | 500.6 ± 3.4 | 485.6 ± 5.3 | 39.6 ± 1.5 | 38.9 ± 0.4 | 37.6 ± 0.9 | 4502 MiB |

N is `--n-cpu-moe`: how many layers keep their expert weights in RAM. The depths are tokens already in context.

- **Moving three expert layers to the GPU didn't measurably speed up decode.** At 4K context, the 95% interval for the gain from N = 40 to N = 37 is −1.5% to +2.9%. At the other depths, three runs are too few to rule out a bigger change.
- **16K tokens of context cost no measurable decode speed.**
- **N = 37 is the lowest that fits** with 800 MiB of VRAM to spare, in the server at 32K context.

**Preliminary.** N = 40 always ran first, so N is mixed up with warm-up effects, and the first run of a cell is often slower. A repeat with five runs in alternating order is planned. One machine, one driver, one quant, and laptop cooling. Raw data is in [`results/`](results/).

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

3. Close your browsers, then run the sweep (about 30 minutes, estimated). It alternates N = 40, 37, 37, 40, with five runs per cell.

   ```sh
   scripts/sweep.sh results/my-run
   python3 -I scripts/analyze-sweep.py results/my-run
   ```

On another card, find your own lowest N first: set `LIMIT` in `scripts/find-nsafe.sh` to your usable VRAM minus 800 MiB, then run `scripts/find-nsafe.sh results/my-nsafe`.

## Chat with it

```sh
scripts/chat.sh
```

Opens Llama Chat at http://localhost:8080, for this machine only. It starts as the original model.

It also loads a small add-on that removes most refusals, with a control in the top right corner to set its strength from 0 to 1. It is there for a separate study and was not used for the results above. Download it once:

```sh
mkdir -p models/lora && curl -L -o models/lora/Qwen4-35B-A3B-abliterated-P3-LoRA-r2-F16.gguf https://huggingface.co/SC117/Qwen4-35B-A3B-abliterated-UD-GGUF/resolve/main/Qwen4-35B-A3B-abliterated-P3-LoRA-r2-F16.gguf
```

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
