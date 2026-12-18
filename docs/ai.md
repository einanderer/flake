# AI Stack

Local AI stack on the `amateur` workstation: a **llama.cpp** `llama-server` (ROCm build) and the **Strata** engines, both serving local models over an OpenAI-compatible API and sharing the one graphics card, and one custom **MCP** (Model Context Protocol) stdio server, `self-admin-mcp`, providing NixOS self-administration tools to the agent.

## llama.cpp (`services.llama-cpp`)

Configured in `nixos/modules/workstation/ai.nix`, gated on `anderer.os.workstation.ai` (enabled only on `amateur`).

- Package: `packages.llama-cpp-prism` (PrismML fork, prebuilt ROCm 7.2 build, `llama-prism-b12232`). Upstream `pkgs.llama-cpp-rocm` refuses the PQ2_0 packing and the MTP head (unknown tensor type), so the fork is used for all models.
- Mode: router (`--models-dir`). The unit names no model.
- Model directory: `/home/anderer/llama-models`, in the user's home, so files are managed without sudo. The service sees it read-only at `/var/lib/llama-cpp/gguf` through `BindReadOnlyPaths`: `/home/anderer` is `0700`, so the dynamic user cannot traverse to the source path. Create it once with `mkdir ~/llama-models` before the first start, otherwise the bind fails.
- Model IDs: every `*.gguf` in the directory is listed under its file name without `.gguf`. A model loads on the first request that names it (`model` field in the JSON body).
- `presets.ini` in the same directory sets per-model flags (`[<model id>]` sections). It is not a GGUF and is not listed as a model.
- `Ternary-Bonsai-2.5-27B-PQ2_0-mtp` loads with the fork. Its MTP head is inside the GGUF (`blk.64.nextn.*`), so the preset needs no draft file.
- Bind: `127.0.0.1:8081` (localhost only, no firewall port). Clients use `127.0.0.1:8080`, which is `llama-idle-proxy` (see below).
- On demand only: not started at boot. `llama-idle-proxy` starts it on the first request and stops it after 300 s idle to free VRAM.
- OpenAI-compatible API under `/v1`.

| Flag | Value | Why |
| :--- | :--- | :--- |
| `--models-dir` | `/var/lib/llama-cpp/gguf` | scanned on start (bind target of `~/llama-models`) |
| `--models-preset` | `/var/lib/llama-cpp/gguf/presets.ini` | per-model flags: `ctx-size` for both models (57344 for the MTP model, 98304 for Q2_0); the MTP model also gets `spec-type = draft-mtp`, `spec-draft-n-max = 4` |
| `--models-max` | `1` | one model in VRAM at a time; switching unloads the previous one |
| `--flash-attn` | `on` | attention memory savings |
| `--no-webui` | | no built-in web UI |
| `--host` / `--port` | `127.0.0.1` / `8081` | localhost only; the proxy owns 8080 |

Context size is set per model in the preset, not on the unit, and Pi's `contextWindow` in `models.json` names the same values. Left to itself, `--fit` chose a different context on each load (58368 to 58880 for the MTP model, 100864 to 117248 for Q2_0); the preset values sit just below the smallest. With the context fixed, `--fit` keeps its margin by moving layers to the CPU when the card is fuller than that.

Not set, on purpose: KV cache type (llama.cpp default f16), aliases. Speculative decoding is set only per model in the preset. `--models-memory-margin` is not used: the fork's router rejects the flag.

Pi reads `~/.pi/agent/models.json` and `settings.json`, which live outside this repo and are edited by hand. They define provider `llama-cpp` with explicit model IDs at `http://127.0.0.1:8080/v1` and provider `strata` at `http://127.0.0.1:8095/v1` (both `openai-completions`). Pi's built-in llama.cpp provider is not used: it needs `/login`, and `/model` lists only models the router has already loaded.

## Strata (`strata-*.service`)

[Strata](https://github.com/Niko1221/Strata) runs models that llama.cpp does not load (`.strata` packs). Configured in the same module, gated on the same option.

- Packages. `packages.strata-bin` is upstream's release (0.2.33): the engine archive for the RX 6000 cards (`gfx1030`, with its own ROCm beside it, the interpreter and library paths set by `autoPatchelfHook`) and `strata-server`, the Python server that gives one engine an OpenAI-compatible API, from the same release's source. It serves Compact on the main `strata` engine. `packages.strata-hip` is the earlier build from source at a pinned commit against nixpkgs' ROCm, with the engines `strata-q4-lite` (Balanced) and `strata-inkling` (Inkling-2-Mini); it is in no binary cache, a change to it or to ROCm rebuilds it (three to four minutes).
- One unit per model, because a Strata server holds one model. None starts at boot.

| Unit | Model ID | Backend port | Placement on the 16 GB card |
| :--- | :--- | :--- | :--- |
| `strata-qwen4-balanced` | `qwen4-35b-a3b-balanced` | 8196 | about 58 % of the experts on the card, the rest pinned in RAM |
| `strata-qwen4-compact` | `qwen4-35b-a3b-compact` | 8197 | the v3 pack on the main engine: the draft layer and most of the experts on the card, the rest computed by the CPU from the file; 2 GiB of the card stay free |
| `strata-inkling` | `inkling-2-mini-sq-10` | 8198 | everything on the card |

- Clients use `127.0.0.1:8095`, a second `llama-idle-proxy` (`strata-idle-proxy.service`) with one `--route` per model: the `model` field of a request picks the unit. `GET /v1/models` lists the three IDs without starting anything; an unknown model gets 404.
- One model on the card at a time: the three units and `llama-cpp.service` conflict with each other in systemd, so starting one stops the others. A request to `:8080` therefore ends a Strata model that is answering, and a request to `:8095` ends llama.cpp. Between two Strata models the proxy waits for the running requests of the other model before it switches.
- The proxy stops the unit after 300 s idle and waits up to 300 s for a start (Balanced takes over a minute to load). A unit that crashes is not restarted; the next request starts it.
- Out of memory: the model servers run with `OOMScoreAdjust=1000` (the three Strata units and `llama-cpp.service`), and the module sets `vm.oom_kill_allocating_task` to 0 where `core.nix` sets 1. The kernel then picks its victim by size and that value, which is the engine; the request in flight fails and the next one starts the unit again. Not yet seen in a real out-of-memory case. With the value 1 the kernel ended whatever process asked for memory: on 2026-12-18, beside a test engine holding 17 GiB, that was three terminals, Steam, Sunshine and journald, and the engine went on.
- Model directory: `/home/anderer/strata-models`, bound read-only to `/var/lib/strata/models` like the llama.cpp one. Create it before the first start. Layout: `qwen4-35b-a3b/` (the `.strata` packs `Qwen4-35B-A3B-Balanced.strata` and `Qwen4-35B-A3B-Compact-v3.strata`, `Qwen4-35B-A3B-PLE-Q4.gguf`, the draft layers `Qwen4-35B-A3B-MTP.strata` for Balanced and `Qwen4-35B-A3B-MTP-ptq-e45bb9529f2e.strata` (Qwen's update of 2026-12-07) for Compact, `tokenizer/`, `tokenizer-hf/`) and `inkling-2-mini/` (`Inkling-2-Mini-SQ-10.strata`, `dflash2.safetensors`, `tokenizer/`). Each `tokenizer/` is the directory Strata's tools convert from the model's Hugging Face tokenizer files (`vocab.json`, `merges.txt`, `chat_template.jinja`), not the raw files; `tokenizer-hf/` holds the raw files, which the conversion for the main engine reads.
- State: `/var/lib/strata` (the `strata-q4-lite` expert usage profile; `converted/`, the main engine's form of Compact, 5 GB), `/var/cache/strata` (ROCm's compiled kernels), `/var/log/strata/` (engine output, one file per unit: `qwen4-balanced.log`, `qwen4-compact.log`, `inkling.log`; the server's own lines are in the journal).
- Run settings are in the module, written to a JSON run config per unit: context 131072, Qwen4 with int8 K/V, Balanced with the MTP draft file and `--ram-reserve-mib 20000`, Inkling with the DFlash 2 drafter and `--vram-reserve-mib 3072`. Without the RAM reserve `strata-q4-lite` plans all RAM but 2 GiB for pinned experts and the lookup table.
- Compact runs on the main engine since 2026-12-18. The engine does not read a `.strata` pack as it is: `ExecStartPre` runs `strata-prepare` (`static/strata-prepare.py`), which has Strata's own setup code convert the pack into `/var/lib/strata/converted` (the dense part as a GGUF, an engine pack, the expert profile, the draft layer; the experts stay in the pack) and writes the run config to `/run/strata-qwen4-compact/config.json` with the arguments that code chooses plus the module's `extra_args`. The conversion takes two to three minutes at the first start and is skipped afterwards; a pack file that changed is converted again. To convert from scratch, stop the unit and remove `/var/lib/strata/converted/main/compact`.
- Why the main engine: it sets a checkpoint every 16384 tokens of a prompt and keeps up to four conversations parked in RAM (sized from the free RAM, up to 8 GiB). A new question on the same 48K-token document read 12K tokens (11 s) where `strata-q4-lite` read all of it (42 to 46 s), on 112K tokens 12 s against 101 to 113 s; a return to a parked conversation took 11 s. A turn after a reply in other tokens (upstream #8166, #9193) read only the new part (465 to 834 tokens in a four-turn test), without a patch. The engine allocates the K/V for the whole context at its start; upstream turned its growth off on AMD after a ROCm fault in one start of 15 to 33.
- Compact's settings, each measured on 2026-12-18 with a cold 48K-token prompt and four answers of 400 to 700 tokens (tokens per second: reading, writing on average; experts on the card of 10,240):

| Setting | Experts | Reading | Writing |
| :--- | ---: | ---: | ---: |
| Strata's arguments as written | 9,212 | 997 to 1,090 | 58 |
| `--kv-resident 32768` | 10,217 | 1,048 to 1,070 | 62 |
| the draft layer on as well (`qwen4_mtp_mode = "on"`) | 9,758 | 1,041 to 1,077 | 81 to 86 |
| Qwen's draft layer of 2026-12-07 instead of the first | 9,791 | 1,079 | 88 |

- The unit is the last row plus `--vram-reserve-mib 2048` (since 2026-12-18, not measured): the engine fills what is free on the card at its start except 700 MiB, which left 864 MiB with everything loaded, and what the desktop needs after that the driver moves into RAM. With the reserve fewer experts fit the card than in the table. Under `auto` Strata leaves the draft layer off on a 16 GB card. With it the model wrote 104 to 107 tokens per second on code and 68 to 76 after a 112K-token prompt (58 without); the answers had the same length to the token. No gain, and left at the default: `--prefill 8192` (reading 1,017), `--prompt-cache-tail`, `STRATA_SELECT_SIMT=1` (112K tokens read at 1,075 against 1,077), `STRATA_HC_PERSIST=1` (writing 87, other answers), `--suffix-draft 0` (writing 61 without the draft layer). `strata-q4-lite` from `strata-hip` read the same prompt at 1,149 to 1,157 and wrote 68 to 80 without its draft layer.
- Balanced keeps 7.0 GiB of experts pinned in RAM. With a reserve of 12288 the engine also locked the lookup table (10.7 GiB) in RAM: 17.7 GiB locked beside a desktop of about 17 GiB, which went into the zram swap. On 2026-12-12 Balanced read a 40K-token prompt at 179 tokens per second that way and at 395 with a reserve of 20000, where the table stays on the drive; writing was about 10 % slower with the table on the drive (44 and 29 against 49 and 34 tokens per second). The v3 pack of Balanced (24.87 GB) pins 9.1 GiB and read 256 tokens per second: not used.
- The K/V of `strata-q4-lite` grows with the conversation (the engine's default); where the experts do not all fit the card it takes its space from them. From 2026-12-11 to 2026-12-12 both units ran with `--max-ctx 65536 --kv-init-cells 65536` (the whole K/V mapped at the start), after the engine had died twice in a GPU page fault during that growth on Balanced. It did not help: the engine died twice more on 2026-12-12 with the K/V mapped at the start (Compact v3 and Balanced), and once in a run without any growth. Every fault was on a pack with experts in host RAM; the first Compact pack, all on the card, never had one. The cause is open. The smaller window cost more than the faults: Pi compacted 24 times in 4.5 hours and the session ended when the context after a compaction no longer fit.
- Compact is the v3 pack (`Qwen4-35B-A3B-Compact-v3.strata`, 15.26 GB, upstream 2026-12-10) instead of the first one (11.49 GB, still in the model directory). Against Balanced on 8,967 teacher-forced positions (36 German, English and code tasks) it picks the same next token in 87.7 % of them, the first pack in 77.2 %; a token Balanced gives 90 % or more changes in 1.6 % against 6.6 %. On `strata-q4-lite` it read a 40K-token prompt at 1,021 tokens per second (first pack: 1,090) and wrote 63 to 98 (first pack: 74 to 122). The first pack wrote Chinese characters into a German answer and looped in its thinking on long agent runs.
- Prompt cache of Balanced: `strata-q4-lite` continues a conversation only when the new prompt extends its own tokens exactly. A reply the model sampled in a token split the tokenizer would not choose comes back as other tokens (upstream #8166, #9193), and the engine then read the whole conversation again: two of three steps above 40K tokens, 4.4 hours of reading from 2026-12-07 to 2026-12-11. `static/strata-q4lite-prompt-ckpt.patch` is upstream PR #9153 ported to the pinned commit. With `STRATA_Q4_PROMPT_CKPT=1`, set for the units, the engine keeps its recurrent state at the end of each prompt (the last 4, in host RAM) and returns to it: only the reply and what follows are read again (3.7 s instead of about 2 minutes at 54K tokens on Balanced). A change before the end of the previous prompt still reads everything: another thinking level (it is in the system header), a compaction, another tool list.

## Supporting tools

- **`amdgpu_top`**: GPU monitoring, installed from `machines/amateur.nix`.

## MCP Servers (`pkgs/by-name/`)

One hand-rolled MCP stdio server is packaged (`self-admin-mcp`, build rule in `pkgs/by-name/`). It assembles a python wrapper at build time by mirroring the `mcp` package's bootstrap (shebang + `addsitedir` line) so `import mcp.server` resolves without a venv.

| Package | Purpose | Notes |
| :--- | :--- | :--- |
| `whisper-mcp` (source only, not packaged) | Audio transcription via `whisper-cpp` (`whisper-cli`) | Source in `static/whisper-mcp/src/`; package rule removed in `4d9fd6f`. |
| `self-admin-mcp` | NixOS self-administration via `nh` (see `docs/mcp-self-admin.md`) | Plain `subprocess`-driven server (`static/self-admin-mcp/src/main.py`); 8 tools split read/build-only/dry-run/mutating; local-host allowlist + gate binary at a stable system path (`NH_ADMIN_GATE`) |

## NixOS Channel Monitor

`nixos-channel` (custom package, `pkgs/by-name/nixos-channel.nix`) compares the nixpkgs revision this flake is locked to with the head of its channel, as reported by the NixOS prometheus API (`prometheus.nixos.org`). The waybar module `custom/nixos-channel` (`home/modules/waybar.nix`) passes channel, revision and commit date from `flake.lock` and runs the script for as long as waybar runs: it polls every 30 minutes, and every minute while the API is unreachable.

| Bar | Class | Meaning |
| :--- | :--- | :--- |
| `✓` | `ok` (green) | The system is on the channel head. |
| `↑ 3d` | `behind` (default colour) | The channel head is newer; the locked commit is up to 7 days older than the last channel update. |
| `↑ 12d` | `stale` (yellow) | The same, more than 7 days. |
| `?` | `offline` | No channel data. |

A trailing `!` means the channel's Hydra job is failing, so the channel is not advancing. The tooltip shows both revisions, the commit date of the locked nixpkgs and the age of the last channel update.
