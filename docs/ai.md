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

- **`amdgpu_top`** + **`taskwarrior3`** — supporting tools from the same machine file (GPU monitoring / task management).

## MCP Servers (`pkgs/by-name/`)

One hand-rolled MCP stdio server is packaged (`self-admin-mcp`, build rule in `pkgs/by-name/`). It assembles a python wrapper at build time by mirroring the `mcp` package's bootstrap (shebang + `addsitedir` line) so `import mcp.server` resolves without a venv.

| Package | Purpose | Notes |
| :--- | :--- | :--- |
| `whisper-mcp` (source only, not packaged) | Audio transcription via `whisper-cpp` (`whisper-cli`) | Source in `static/whisper-mcp/src/`; package rule removed in `4d9fd6f`. |
| `self-admin-mcp` | NixOS self-administration via `nh` (see `docs/mcp-self-admin.md`) | Plain `subprocess`-driven server (`static/self-admin-mcp/src/main.py`); 8 tools split read/build-only/mutating; host allowlists + content-addressed gate binary (`NH_ADMIN_GATE`) |

## NixOS Channel Monitor

`nixos-channel` (custom package, `pkgs/by-name/nixos-channel.nix`) is a small bash script that queries the NixOS prometheus API (`prometheus.nixos.org`) for the pinned channel (`nixos-unstable-small` by default, override via `NIXOS_CHANNEL`) and reports the channel rev, channel-update age, Hydra build status, and whether the local system build is up to date. Waybar display: the status line is `SYM lokal <loc7> | up <rem7> <WORD>` with per-state CSS classes — `ok` `✓ lokal … | up … OK` (green), `update` `↑ lokal … | up … NEW` (yellow), `fail` `✗ lokal … | up … FAIL` (red), `offline` `? lokal … | up -` (muted); `<loc7>` is the 7-char local system rev, `<rem7>` the remote channel rev (offline: `-`). Output is consumed by the waybar module `custom/nixos-channel` (`home/modules/waybar.nix`).
