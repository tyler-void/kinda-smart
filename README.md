# kinda-smart

Qwen4-35B-A3B, a 35-billion-parameter mixture-of-experts model, on a 6 GB laptop GPU: measured.

The model is five times larger than the GPU's memory. Most of its expert weights stay in system RAM, and llama.cpp moves work between the CPU and the GPU. With the settings below, it writes replies at about 46–47 tokens per second and reads a 10,000-token document in about 13 seconds.

## Hardware and software

| | |
|---|---|
| GPU | RTX 3060 Laptop, 6 GB, 80 W limit, PCIe 4.0 x8 (as measured under load) |
| CPU | Intel i7-11800H, 8 cores |
| RAM | 32 GB DDR4-3200, dual channel |
| System | Arch Linux, NVIDIA driver 620.85, CUDA 13.5.1 |
| Engine | llama.cpp `87fc32a`; the last step and the daily setting use `6a72ead` |
| Model | [`unsloth/Qwen4-35B-A3B-GGUF`](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF), UD-IQ4_XS (32 GB), **original weights** for every number here |

## Results

Each step was measured against the one before it in a single session, in alternating order (ABBA). Compare the gains, not the absolute speeds between rows: speeds moved by about 5% between sessions (see Method).

| Step | Compared with | Reply speed (decode) | Prompt reading | Peak VRAM | Data |
|---|---|---|---|---|---|
| Move 3 expert layers to the GPU (`--n-cpu-moe` 37 instead of 40) | All experts in RAM | **+3.5% to +4.1%** at 0 to 32K tokens of context | +3.4% to +3.9% | 4,904 MiB at 32K, was 3,642 | [`fr6c-2`](results/2026-12-12-fr6c-2/) |
| Expert cache, 1,200 MiB, CPU share 0.98, all experts in RAM | `--n-cpu-moe` 37, same VRAM | **48.1 against 39.1 tok/s, +23.1%** (95% interval +19.8 to +26.3); both pairs agree | Unchanged: 341 / 341 against 346 / 329 tok/s (10.7K prompt) | 4,756 MiB against 4,782 | [`moe-cache-finish-2`](results/2026-12-13-moe-cache-finish-2/) |
| Same cache | No cache at all | About +28% to +32% (preliminary: one arm per share, CPU at its heat limit) | – | – | [`moe-cache`](results/2026-12-12-moe-cache/) |
| Batch of 2,048 tokens (`-ub 2048`), cache shrunk to 900 MiB to fit | Batch of 512, cache 1,200 MiB | −1.5% (95% −3.0 to 0.0), inside the spread between blocks | **338 / 345 → 790 / 817 tok/s (+137%)**, 10.7K prompt | 4,994 MiB against 4,756 | [`ub-server`](results/2026-12-13-ub-server/), [`ub-bench`](results/2026-12-13-ub-bench/) |
| llama.cpp `87fc32a` → `6a72ead`, then batch 4,096 with the cache shrunk to 500 MiB | Old build, daily setting below | **+4.8%** (95% +3.4 to +6.2); same flags on the new build alone +1.9% | **740 / 709 → 972 / 1,111 tok/s** (10.7K prompt) | 4,996 MiB against 4,994 (sampled every second) | [`b12b`](results/2026-12-26-b12b/) |
| CPU threads 4, 6, 12 | 8 threads | All slower (45.5 / 47.1 / 46.5 against 47.7); **8 stays** | – | – | [`threads-grid`](results/2026-12-13-threads-grid/) |
| **Daily setting:** llama.cpp `6a72ead`, `--n-cpu-moe 40`, cache 500 MiB, share 0.98, `-b 4096 -ub 4096`, 8 threads | – | **48.5 / 48.6 tok/s** | **972 / 1,111 tok/s** (10.7K prompt) | **5,008 MiB** of 5,825 usable (sampled every 200 ms, [`b7-abba`](results/2026-12-27-b7-abba/); 4,996 at 1 s in B-12) | [`b12b`](results/2026-12-26-b12b/) |

Pairs like "45.8 / 47.4" are the two blocks of the same setting. Decode is the mean of English, Vietnamese and code prompts, 256 tokens each, after the first request of each kind.

## Findings

- **A small cache does most of the work.** 1,200 MiB is 7.2% of the expert weights, yet it served 56–66% of the expert lookups while writing.
- **The cache alone makes things worse.** With CPU share 0, every miss is copied to the GPU: 674 GiB in about 2.4 minutes, and decode was 15% slower than without a cache. Letting the CPU compute most misses (share 0.95–0.98) is what makes it fast.
- **Share 1.0 freezes the cache.** It stops taking new experts once full, and the hit rate fell to 14%.
- **A LoRA turns the CPU share off** in this llama.cpp version, so the cache only pays off without an adapter.
- **Batches above 32 tokens bypass the cache**, so it speeds up writing, not prompt reading. The larger batch does that part.
- **Long context is cheap here:** decode with 32K tokens of context was 3–4% slower than with none.

## Method

- **Alternating blocks.** Every comparison runs A, B, B, A in one session, with the first run of each cell reported separately. Within a block, runs are not independent, so a 95% interval is only reported when the two blocks of each setting agree.
- **Rules before results.** Each selection rule (which ubatch, which share, which thread count, when to change the default) was written down before its run. The raw data, commands and environment are in each `results/` folder.
- **Refuted along the way:**
  - *"Decode is not limited by the CPU's expert work, at most ~40% of the time."* The first sweep ran N in a fixed order with three runs. Re-run in alternating order on an idle machine, moving 3 of 40 layers gave 3.4–4.1%, which puts the CPU side at roughly half of each token.
  - *"A fresh page cache uses 2 MiB pages, and that makes a cold boot faster."* After two cold boots, large file pages stayed under 200 MiB while decode was fast.
  - *"The model download slowed the evening sweep."* The download started after that sweep had ended.
- **Unexplained drift.** One evening's sweep ran 4–5% slower in absolute terms than the cold-boot runs the next day, in a new position near the air conditioner. An hour of load, swap and CPU heat did not reproduce it; the old position was not re-tested. It does not affect the gains above, because each gain comes from one session in alternating order, which cancels a slow drift.

## Limits

- One laptop, one driver, one quantization.
- No answer-quality evaluation yet. A separate study of what the uncensored build costs is planned.
- All speed numbers are on the original weights, while `chat.sh` defaults to an abliterated build (see below).
- The daily setting peaks 17 MiB under the VRAM limit used here (usable VRAM minus 800 MiB): 5,008 of 5,025 MiB, sampled every 200 ms. Anything that needs more VRAM, such as longer context, must take it from the cache.

## Reproduce

You need an NVIDIA GPU with CUDA, 32 GB of RAM, about 40 GB of disk, and `jq`. The scripts assume Arch Linux and a wlroots desktop for the environment capture. Close browsers and other heavy programs while measuring.

1. Build llama.cpp inside this folder (`-j 8` is the number of physical cores here):

   ```sh
   git clone https://github.com/ggml-org/llama.cpp && git -C llama.cpp checkout 87fc32a
   cmake -S llama.cpp -B llama.cpp/build -DGGML_CUDA=ON -DCMAKE_BUILD_TYPE=Release > llama.cpp/configure.log 2>&1
   cmake --build llama.cpp/build -j 8 --target llama-server llama-bench
   ```

2. Download the model (32 GB) by starting the server once, then stop it with Ctrl+C:

   ```sh
   LLAMA_CACHE=$PWD/models llama.cpp/build/bin/llama-server -hf unsloth/Qwen4-35B-A3B-GGUF:UD-IQ4_XS --no-mmproj --port 8080 -ngl 99 --n-cpu-moe 40 -c 32768 -fa on --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU
   ```

3. For the last step, build llama.cpp `6a72ead` the same way into `llama.cpp-6a72ead/` (`scripts/chat.sh` uses it for the daily setting).

4. Run the script for a row. Each writes a `results/` folder with commands, environment and raw output:

   | Row | Command | Then |
   |---|---|---|
   | `--n-cpu-moe` 37 vs 40 | `ORDER="40 37 37 40" scripts/sweep.sh results/my-sweep` | `python3 -I scripts/analyze-sweep.py results/my-sweep` |
   | Expert cache shares | `scripts/moe-cache-test.sh results/my-cache` | `python3 -I scripts/analyze-moe-cache.py results/my-cache` |
   | Best share vs N=37 | `scripts/moe-cache-finish.sh results/my-finish` | same, on `results/my-finish-2` |
   | Batch size | `scripts/ub-test.sh results/my-ub` | summaries are written into each folder |
   | Threads | `scripts/threads-test.sh results/my-threads` | same |
| llama.cpp upgrade | `scripts/b12b-test.sh results/my-b12` | same |
   | Lowest N that fits | `scripts/find-nsafe.sh results/my-nsafe` (set `LIMIT` to your usable VRAM minus 800 MiB) | – |

   `scripts/publish_gate.py` blocks a push that would leak private details. Its private terms file is not in this repository.

## Chat with it

```sh
scripts/chat.sh
```

Opens Llama Chat at http://localhost:8080, for this machine only.

**Recommended:** start it with `scripts/launch.sh` instead. It first checks that there is room in RAM and VRAM for the model, says which apps to close if not, then asks before starting (`--check` only checks, `--warm` preloads the model, `original` picks the original model).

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

A default system prompt or other page settings can go in `local/ui-config.json` (not in git), for example `{"systemMessage": "..."}`. `chat.sh` passes it to the server, and the page uses it on the first visit and on "Reset to default". Settings you change in the page are kept by your browser.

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
