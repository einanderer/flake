# AI Stack

Local AI stack: the **Strata** engines on the `amateur` workstation, serving local models over an OpenAI-compatible API on the one graphics card, and one custom **MCP** (Model Context Protocol) stdio server, `self-admin-mcp`, providing NixOS self-administration tools to the agent on `amateur` and `trolllollo`.

## Strata (`strata-*.service`)

[Strata](https://github.com/Niko1221/Strata) runs local models from `.strata` packs. Configured in `nixos/modules/workstation/ai.nix`, gated on `anderer.os.workstation.ai` (enabled only on `amateur`).

- Package. `packages.strata-bin` is upstream's release (0.2.35) for the RX 6000 cards (`gfx1030`): the archive with the main `strata` engine, which runs both Qwen4 packs, the archive with `strata-inkling` for Inkling-2-Mini (0.1.83 from release 0.2.33, the newest one upstream's feed names for these cards), and `strata-server`, the Python server that gives one engine an OpenAI-compatible API, from the release's source. Each archive has its own ROCm beside it and keeps its own directory; `autoPatchelfHook` sets the interpreter and library paths.
- One unit per model, because a Strata server holds one model. None starts at boot.

| Unit | Model ID | Backend port | Placement on the 16 GB card |
| :--- | :--- | :--- | :--- |
| `strata-qwen4-balanced` | `qwen4-35b-a3b-balanced` | 8196 | on the main engine with Strata's own arguments: 4,053 of the 10,240 experts on the card (8.47 GiB); the card is full with the model loaded |
| `strata-qwen4-compact` | `qwen4-35b-a3b-compact` | 8197 | the v3 pack on the main engine: the draft layer and 8,479 of the 10,240 experts on the card (9.59 GiB), the rest computed by the CPU from the file; the card is full with the model loaded |
| `strata-inkling` | `inkling-2-mini-sq-10` | 8198 | everything on the card |

- Clients use `127.0.0.1:8095` (localhost only, no firewall port), which is `packages.strata-idle-proxy` (`strata-idle-proxy.service`) with one `--route` per model: the `model` field of a request picks the unit. `GET /v1/models` lists the three IDs without starting anything; an unknown model gets 404. OpenAI-compatible API under `/v1`.
- Pi reads `~/.pi/agent/models.json` and `settings.json`, which live outside this repo and are edited by hand. They define provider `strata` at `http://127.0.0.1:8095/v1` (`openai-completions`) with the three model IDs.
- One model on the card at a time: the three units conflict with each other in systemd, so starting one stops the others. The proxy waits for the running requests of the other model before it switches.
- The proxy stops the unit after 300 s idle and waits up to 300 s for a start (Balanced takes about two minutes to load). A unit that crashes is not restarted; the next request starts it.
- Out of memory: the model servers run with `OOMScoreAdjust=1000`, and the module sets `vm.oom_kill_allocating_task` to 0 where `core.nix` sets 1. The kernel then picks its victim by size and that value, which is the engine; the request in flight fails and the next one starts the unit again. Not yet seen in a real out-of-memory case. With the value 1 the kernel ended whatever process asked for memory: on 2026-12-18, beside a test engine holding 17 GiB, that was three terminals, Steam, Sunshine and journald, and the engine went on.
- Model directory: `/home/anderer/strata-models`, in the user's home, so files are managed without sudo. The services see it read-only at `/var/lib/strata/models` through `BindReadOnlyPaths`: `/home/anderer` is `0700`, so the dynamic user cannot traverse to the source path. Create it before the first start, otherwise the bind fails. Layout: `qwen4-35b-a3b/` (the `.strata` packs `Qwen4-35B-A3B-Balanced.strata` and `Qwen4-35B-A3B-Compact-v3.strata`, `Qwen4-35B-A3B-PLE-Q4.gguf`, the draft layer `Qwen4-35B-A3B-MTP-ptq-e45bb9529f2e.strata` (Qwen's update of 2026-12-07), `tokenizer-hf/`) and `inkling-2-mini/` (`Inkling-2-Mini-SQ-10.strata`, `dflash2.safetensors`, `tokenizer/`). Inkling's `tokenizer/` is the directory Strata's tools convert from the model's Hugging Face tokenizer files (`vocab.json`, `merges.txt`, `chat_template.jinja`), not the raw files; Qwen4's `tokenizer-hf/` holds the raw files, which the conversion for the main engine reads.
- State: `/var/lib/strata` (`converted/`, the main engine's form of the Qwen4 packs; Compact takes 5 GB), `/var/cache/strata` (ROCm's compiled kernels), `/var/log/strata/` (engine output, one file per unit: `qwen4-balanced.log`, `qwen4-compact.log`, `inkling.log`; the server's own lines are in the journal).
- Run settings are in the module, written to a JSON run config per unit: context 131072, Qwen4 with int8 K/V and `--vram-reserve-mib 2048`, Compact also with `--kv-resident 32768` and the draft layer on, Inkling with the DFlash 2 drafter and `--vram-reserve-mib 3072`.
- The Qwen4 packs run on the main engine (Compact since 2026-12-18, Balanced since 2026-12-19). The engine does not read a `.strata` pack as it is: `ExecStartPre` runs `strata-prepare` (`static/strata-prepare.py`), which has Strata's own setup code convert the pack into `/var/lib/strata/converted` (the dense part as a GGUF, an engine pack, the expert profile, the draft layer; the experts stay in the pack) and writes the run config to `/run/strata-<unit name>/config.json` with the arguments that code chooses plus the module's `extra_args`. The conversion takes two to three minutes at the first start (Balanced on 2026-12-19: 100 s) and is skipped afterwards; a pack file that changed is converted again. To convert a pack from scratch, stop the unit and remove its folder, `/var/lib/strata/converted/main/compact` or `/var/lib/strata/converted/main/balanced`.
- Why the main engine: it sets a checkpoint every 16384 tokens of a prompt and keeps up to four conversations parked in RAM (sized from the free RAM, up to 8 GiB). A new question on the same 48K-token document read 12K tokens (11 s) where `strata-q4-lite` read all of it (42 to 46 s), on 112K tokens 12 s against 101 to 113 s; a return to a parked conversation took 11 s. A turn after a reply in other tokens (upstream #8166, #9193) read only the new part (465 to 834 tokens in a four-turn test), without a patch. The engine allocates the K/V for the whole context at its start; upstream turned its growth off on AMD after a ROCm fault in one start of 15 to 33.
- Compact's settings, each measured on 2026-12-18 with a cold 48K-token prompt and four answers of 400 to 700 tokens (tokens per second: reading, writing on average; experts on the card of 10,240):

| Setting | Experts | Reading | Writing |
| :--- | ---: | ---: | ---: |
| Strata's arguments as written | 9,212 | 997 to 1,090 | 58 |
| `--kv-resident 32768` | 10,217 | 1,048 to 1,070 | 62 |
| the draft layer on as well (`qwen4_mtp_mode = "on"`) | 9,758 | 1,041 to 1,077 | 81 to 86 |
| Qwen's draft layer of 2026-12-07 instead of the first | 9,791 | 1,079 | 88 |

- The unit is the last row plus `--vram-reserve-mib 2048` (since 2026-12-18): the engine fills what is free on the card at its start except 700 MiB, which left 864 MiB with everything loaded, and what the desktop needs after that the driver moves into RAM. With the reserve fewer experts fit the card than in the table: 8,479 on 2026-12-19 (release 0.2.35). The reserve did not keep 2 GiB of the card free: with the model loaded, amdgpu's `mem_info_vram_used` showed 15.77 of 15.98 GiB, where the desktop alone holds about 2 GiB. Under `auto` Strata leaves the draft layer off on a 16 GB card. With it the model wrote 104 to 107 tokens per second on code and 68 to 76 after a 112K-token prompt (58 without); the answers had the same length to the token. No gain, and left at the default: `--prefill 8192` (reading 1,017), `--prompt-cache-tail`, `STRATA_SELECT_SIMT=1` (112K tokens read at 1,075 against 1,077), `STRATA_HC_PERSIST=1` (writing 87, other answers), `--suffix-draft 0` (writing 61 without the draft layer).
- Balanced runs with the arguments Strata's setup code chooses, `--vram-reserve-mib 2048` and the draft layer on `auto`. Its speed is not measured on this card; one start and one short request on 2026-12-19 (release 0.2.35): the model loaded in 112 s and wrote a 36-token answer at 69 tokens per second, with an expert cache hit rate of 84.3 %. With the model loaded `mem_info_vram_used` showed 15.74 of 15.98 GiB. While it loaded, the zram swap grew from 0.8 to 7.5 GiB with 10 GiB of RAM still available; 5.2 GiB were still in swap after the unit had stopped.
- Compact is the v3 pack (`Qwen4-35B-A3B-Compact-v3.strata`, 15.26 GB, upstream 2026-12-10) instead of the first one (11.49 GB, still in the model directory). Against Balanced on 8,967 teacher-forced positions (36 German, English and code tasks) it picks the same next token in 87.7 % of them, the first pack in 77.2 %; a token Balanced gives 90 % or more changes in 1.6 % against 6.6 %. On `strata-q4-lite` it read a 40K-token prompt at 1,021 tokens per second (first pack: 1,090) and wrote 63 to 98 (first pack: 74 to 122). The first pack wrote Chinese characters into a German answer and looped in its thinking on long agent runs.

## Supporting tools

- **`amdgpu_top`**: GPU monitoring, installed from `machines/amateur.nix`.

## MCP Servers (`pkgs/by-name/`)

One hand-rolled MCP stdio server is packaged (`self-admin-mcp`, build rule in `pkgs/by-name/`). It assembles a python wrapper at build time by mirroring the `mcp` package's bootstrap (shebang + `addsitedir` line) so `import mcp.server` resolves without a venv.

| Package | Purpose | Notes |
| :--- | :--- | :--- |
| `whisper-mcp` (source only, not packaged) | Audio transcription via `whisper-cpp` (`whisper-cli`) | Source in `static/whisper-mcp/src/`; package rule removed in `4d9fd6f`. |
| `self-admin-mcp` | NixOS self-administration via `nh` (see `docs/mcp-self-admin.md`) | Plain `subprocess`-driven server (`static/self-admin-mcp/src/main.py`); 8 tools split read/build-only/dry-run/mutating; local-host allowlist + gate binary at a stable system path (`NH_ADMIN_GATE`) |

## NixOS Channel Monitor

`nixos-channel` (custom package, `pkgs/by-name/nixos-channel.nix`) compares the nixpkgs revision this flake is locked to with the head of its channel, as reported by the NixOS prometheus API (`prometheus.nixos.org`). The Noctalia bar widget `nixos_channel` (`home/modules/noctalia.nix`) passes channel, revision and commit date from `flake.lock` and runs the script for as long as the bar runs: it polls every 30 minutes, and every minute while the API is unreachable.

| Bar | Class | Meaning |
| :--- | :--- | :--- |
| `✓` | `ok` (default colour) | The system is on the channel head. |
| `↑ 3d` | `behind` (default colour) | The channel head is newer; the locked commit is up to 7 days older than the last channel update. |
| `↑ 12d` | `stale` (highlighted) | The same, more than 7 days. |
| `?` | `offline` (dimmed) | No channel data. |

A trailing `!` means the channel's Hydra job is failing, so the channel is not advancing. The tooltip shows both revisions, the commit date of the locked nixpkgs and the age of the last channel update.
