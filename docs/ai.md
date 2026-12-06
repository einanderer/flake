# AI Stack

Local AI stack on the `amateur` workstation: a **llama.cpp** `llama-server` (ROCm build) serving local models over an OpenAI-compatible API, and one custom **MCP** (Model Context Protocol) stdio server, `self-admin-mcp`, providing NixOS self-administration tools to the agent.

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
| `--models-preset` | `/var/lib/llama-cpp/gguf/presets.ini` | per-model flags; the MTP model gets `spec-type = draft-mtp`, `spec-draft-n-max = 4` |
| `--models-max` | `1` | one model in VRAM at a time; switching unloads the previous one |
| `--flash-attn` | `on` | attention memory savings |
| `--no-webui` | | no built-in web UI |
| `--host` / `--port` | `127.0.0.1` / `8081` | localhost only; the proxy owns 8080 |

Not set, on purpose: context size (`--fit` picks the largest context that fits each model), KV cache type (llama.cpp default f16), aliases. Speculative decoding is set only per model in the preset. `--models-memory-margin` is not used: the fork's router rejects the flag.

Pi reads `~/.pi/agent/models.json` and `settings.json`, which live outside this repo and are edited by hand. They define provider `llama-cpp` with explicit model IDs at `http://127.0.0.1:8080/v1` (`openai-completions`). Pi's built-in llama.cpp provider is not used: it needs `/login`, and `/model` lists only models the router has already loaded.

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
