# AI Stack

Local AI stack on the `amateur` workstation: a **llama.cpp** `llama-server` (ROCm build) serving local models over an OpenAI-compatible API, and one custom **MCP** (Model Context Protocol) stdio server, `self-admin-mcp`, providing NixOS self-administration tools to the agent.

## llama.cpp (`services.llama-cpp`)

Configured in `nixos/modules/workstation/ai.nix`, gated on `anderer.os.workstation.ai` (enabled only on `amateur`).

- Package: `pkgs.llama-cpp-rocm` (AMD ROCm backend; the machine has no NVIDIA GPU).
- Mode: router (`--models-dir`). The unit names no model.
- Model directory: `/home/anderer/llama-models`, in the user's home, so files are managed without sudo. The service sees it read-only through `BindReadOnlyPaths`. Create it once with `mkdir ~/llama-models` before the first start, otherwise the bind fails.
- Model IDs: every `*.gguf` in the directory is listed under its file name without `.gguf`. A model loads on the first request that names it (`model` field in the JSON body).
- Bind: `127.0.0.1:8081` (localhost only, no firewall port). Clients use `127.0.0.1:8080`, which is `llama-idle-proxy` (see below).
- On demand only: not started at boot. `llama-idle-proxy` starts it on the first request and stops it after 300 s idle to free VRAM.
- OpenAI-compatible API under `/v1`.

| Flag | Value | Why |
| :--- | :--- | :--- |
| `--models-dir` | `/home/anderer/llama-models` | scanned on start |
| `--models-max` | `1` | one model in VRAM at a time; switching unloads the previous one |
| `--models-memory-margin` | `1024` | MiB kept free per GPU, the desktop shares the card |
| `--flash-attn` | `on` | attention memory savings |
| `--no-webui` | | no built-in web UI |
| `--host` / `--port` | `127.0.0.1` / `8081` | localhost only; the proxy owns 8080 |

Not set, on purpose: context size (`--fit` picks the largest context that fits each model), KV cache type (llama.cpp default f16), speculative decoding (no draft model), aliases, per-model presets.

Agent clients use the local API endpoint `http://127.0.0.1:8080/v1` and the file-name model IDs above. Client configs (`~/.pi/agent/models.json`, `settings.json`) are outside this repo and must be updated by hand.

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
