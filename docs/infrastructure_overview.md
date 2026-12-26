# Infrastructure Overview

This document provides a comprehensive overview of the managed NixOS infrastructure, including hosts, roles, networking, shared configurations, and the repository layout.

## 🖥️ Hosts & Roles

| Hostname | Type | Role | Hardware / OS Notes |
| :--- | :--- | :--- | :--- |
| `amateur` | Local Desktop | Core Deployment & Dev | AMD CPU/GPU, Gaming, Streaming, AI, Libvirt (see [amateur_hardware.md](./amateur_hardware.md)) |
| `trolllollo` | Notebook | Mobile Workstation | ThinkPad T470s, Remote Play enabled |
| `bettenlager` | Notebook | Mobile Workstation | ThinkPad X230, Remote Play enabled |
| `tentacle` | VPS (Hetzner) | VPN Gateway | Critical Infrastructure, WireGuard Hub (`ttvpn`) |
| `odroid` | SBC (Odroid C2) | Home Assistant Kiosk | aarch64, eMMC, 7" HDMI display; Home Assistant with the Shelly integration, shown by Chromium in kiosk mode under `cage` |
| `server` | QEMU VM (inactive) | Unused | Kept for reference; DHCP uplink module `nixos/modules/network/server-uplink.nix` retained |

All workstation hosts share the NixOS-side Home Manager setup (`home/anderer.nix` + `home/modules/*`), imported via `nixos/modules/home.nix`.

## 🌐 Network Architecture (ttvpn)

The infrastructure uses a private WireGuard network managed by `tentacle`.

- **IPv4 Range:** `10.111.101.0/24`
- **IPv6 Range:** `fd72:db04:ef1a::/48`
- **Hub:** `tentacle` (Listening on port `52342`)
- **Peers:**
    - `GL-AX1800`
    - `WSL2-spare`
    - `trolllollo`
    - `iPhone12`
- **Split tunnel by default:** a client routes only the VPN and home prefixes through `tentacle`.
- **Full tunnel on demand:** clients that set `anderer.network.ttvpn.client.fullTunnel` (`trolllollo`) switch with `ttvpn-full on|off|status`, without a password. On, all IPv4 and IPv6 traffic and DNS go through `tentacle`, the local network stays reachable, and nothing leaves the host while the tunnel is down. It is off after boot.

## 📂 Repository Layout

```
machines/     Host-specific NixOS configurations (one file per host, all built in machines/default.nix)
nixos/        Shared NixOS module tree, exposed as nixosModules.all (see below)
home/         Home Manager config: anderer.nix (entry) + per-topic modules/ + nixvim/ (LSP/editor setup)
pkgs/         Custom packages; pkgs/by-name/* auto-collected into packages.*
static/       Non-Nix source trees and assets (whisper-mcp source, Noctalia plugin, wallpapers, patches, ...)
scripts/      Local dev helpers (git-ignored; machine-local only)
secrets/      Per-host SOPS files (secrets.yaml is the shared/global one)
archived/     Retired modules preserved for reference (server monitoring stack, spotify-unfree)
docs/         This documentation (infrastructure overview, deployment, hardware specs, AI stack)
```

### NixOS module tree (`nixos/modules/`)

| Directory | Contents |
| :--- | :--- |
| `base/` | Cross-cutting modules: `networking`, `nginx`, `openssh` (PQ-only KEX), `postgresql`, `tools`, `zram` (aggressive tmpfs/swap tuning) |
| `hardware/` | CPU/GPU detection modules, ThinkPad per-model modules (t470s, x230) |
| `network/` | `server-uplink`, `tentacle-edge`, `ttvpn` (WireGuard hub/client) |
| `profiles/` | Workstation profiles: `workstation-base` (tz, boot, workstation role), `workstation-desktop`, `workstation-laptop` |
| `workstation/` | GUI/dev role modules: `ai.nix` (Strata model servers), audio, Bluetooth, boot, cursor, filesystems, fonts, gaming (streaming, Remote Play), nix, nvidia, programs, udev, uxplay, virtualisation, wayland |
| `default/` | Self-administration: `nh-admin-gate` (sudo gate for `nh os switch`), `self-admin-mcp` (MCP binary on the stable system path) |
| (top level) | `all.nix` (imports every module), `core.nix` (nix, nixpkgs, sops, nixos-version), `home.nix` (user + Home Manager), `secureboot.nix` (Lanzaboote), `nixpkgs.nix` (unfree allow-lists) |

Machines select from this tree via options under `anderer.*` (e.g. `anderer.profiles.workstationDesktop.enable`, `anderer.os.workstation.ai`, `anderer.hardware.thinkpad.t470s`).

## 📦 Custom Packages

| Package | Purpose |
| :--- | :--- |
| `emoji-picker` | Wayland emoji picker: fuzzel selection, typed via `wtype`, falls back to `wl-copy`. Emoji data is fetched at build time from emojilib v4.0.2. Bound to `Mod4+Shift+d` in `home/modules/sway.nix`. |
| `nh-admin-gate` | Elevation gate for `nh` mutations started by the MCP server; target of the one `NOPASSWD` sudo rule. See [mcp-self-admin.md](./mcp-self-admin.md). |
| `nixos-channel` | Bash script that compares the locked nixpkgs revision with the head of its channel on `prometheus.nixos.org` and reports the lag and the channel's Hydra status; feeds the `nixos_channel` widget of the Noctalia bar. See [ai.md](./ai.md). |
| `self-admin-mcp` | MCP stdio server for NixOS self-administration through `nh`. See [mcp-self-admin.md](./mcp-self-admin.md). |
| `strata-bin` | Upstream's released Strata engines for Radeon RX 6000 cards and `strata-server`, their OpenAI-compatible server; behind the `strata-*` units. See [ai.md](./ai.md). |
| `strata-idle-proxy` | Reverse proxy in front of the Strata servers: starts the unit of the model a request names, stops it after 300 s idle to free GPU VRAM. Listens on 127.0.0.1:8095. Configured in `nixos/modules/workstation/ai.nix`. |

## 🤖 AI Stack

Local AI stack: the **Strata** model servers on the `amateur` workstation, started on demand, and the **MCP (Model Context Protocol)** stdio server `self-admin-mcp`, built in `pkgs/by-name/` and enabled on `amateur` and `trolllollo`. The `ddg-mcp` and `whisper-mcp` packages were removed in `4d9fd6f`.

Configured in `nixos/modules/workstation/ai.nix`, `machines/amateur.nix` and `machines/trolllollo.nix`. Details, env-var rationale, and the MCP packages: **[ai.md](./ai.md)**.

## 🎨 Shared Configurations

### User Profiles (`anderer`)
Workstations share common profiles and aesthetic settings via Home Manager and Stylix.

- **Stylix Theme:** Base16 `chalk.yaml` (Dark Mode)
- **Fonts:**
    - Monospace: `CommitMono`
    - Sans-Serif: `Inter`
    - Serif: `Noto Serif`
- **Desktop session:** greetd with tuigreet starts sway (through UWSM). Noctalia is the shell of the session (`home/modules/noctalia.nix`): bar, launcher, notifications, OSD, wallpaper, lock screen, idle, session menu and polkit agent. shikane arranges the outputs; fuzzel is the menu for tessen, the emoji picker and the screencast chooser.
- **Noctalia settings:** the flake sets defaults. Changes made in Noctalia's settings window are stored in `~/.local/state/noctalia/settings.toml` and win over them.
- **Bar status widgets:** the local plugin `static/noctalia-plugins/script` shows the status lines a command prints as JSON (`{ text, tooltip, class }`, one object per line). It carries `nixos-channel`, the failed systemd units and the sway mode.
- **File manager:** Luciole, also the file dialog of the sway session (FileChooser portal).
- **Terminal:** `tmux` (configured), `btop`/`bottom` (monitoring), `eza` (ls replacement).
- **Editor:** [nixvim](https://github.com/nix-community/nixvim) (built as `packages.nvim` with the shared `home/nixvim/` module set).

### System-Wide Standards
- **Secrets Management:** Managed via `sops-nix`.
- **Package Management:** Nix Flakes.
- **Versioning:** system version suffix encodes nixpkgs rev + this repo's git rev (see `core.nix`, `system.nixos.*`).
- **Update visibility:** `nixos-channel` (custom package) shows in the Noctalia bar how far the locked nixpkgs is behind its channel.
- **Local names:** workstations announce themselves through Avahi and resolve `.local` names through nss-mdns (IPv4).

## 🏗️ CI & Development Workflow

- **Deployment:** how a configuration reaches each host is in [deployment.md](./deployment.md).
- **Dev Shell** (`nix develop`): `sops`, `ssh-to-age`, `nix-fast-build`, `nixos-anywhere`, plus treefmt and pre-commit inputs from `flake-root`.
- **CI** (`.github/workflows/check.yaml`): runs on PRs and pushes to `main` — installs **Lix**, then runs `nix-fast-build` flake checks.
- **Linting/Formatting:** `treefmt.nix` plus `git-hooks.nix` pre-commit hooks.
- **Ad-hoc Tools:** For temporary tools not in the dev shell, use `nix shell nixpkgs#<package>` (or `nix run nixpkgs#<package>`) instead of imperative package managers.
