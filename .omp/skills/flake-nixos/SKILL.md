---
name: flake-nixos
description: Manage the 4-host NixOS flake (amateur, tentacle, trolllollo, bettenlager) via `nh` commands. Repo layout, host inventory, dev workflow and commit discipline. Use when building/switching/rolling back the flake, touching machines/, nixos/, home/, pkgs/ or doing any system-admin work in this flake.
---

# flake-nixos

This flake manages 4 NixOS hosts. Read `AGENTS.md` and `docs/nh-cli-map.md` for full detail; this skill is the quick-start.

## Applying a configuration

**Agents (headless — the default assumption): always use the `self-admin` MCP
server (tools: `mcp__self_admin__*`), never `sudo`/TTY:**

```
1. os_status        # current vs latest generation, gate + allowlists
2. os_build         # build-only, no root, safe anytime (or skip —
                       os_switch builds if needed)
3. os_dryrun        # activation preview (build + planned unit changes,
                       nothing applied, no root — nh os dry-activate)
4. os_switch        # confirm: true; runs through the nh-admin-gate
                     (NOPASSWD sudo, no TTY required)
5. os_status        # verify latest == current, boot default updated
```

Hosts the local MCP instance may switch: see `NH_ADMIN_LOCAL_HOSTS` in
`~/.pi/agent/mcp.json` (currently `amateur`). Remote hosts are **not** in the
MCP allowlist — remote switches run via Bash:

```bash
# Remote apply (interactive terminal or NOPASSWD remote, e.g. tentacle)
nh os switch .#HOSTNAME --target-host HOSTNAME
# Remote dry-run for agent context without the MCP server
# (switch -n is build-only in nh 4.5.0):
nh os dry-activate .#HOSTNAME --target-host HOSTNAME
```

**Humans with a TTY** may use `nh os switch .` directly (sudo will prompt for
a password). Do NOT do this from an agent — it dead-ends on
"sudo: A terminal is required to authenticate".

## Host inventory

| Hostname | Type | Role | Notes |
|---|---|---|---|
| `amateur` | Local Desktop | Gaming, Streaming Server, Dev, Multimedia | **Core Deployment Machine**. Remote builds happen here. |
| `tentacle` | External VPS (Hetzner) | VPN Gateway | **Critical Infrastructure**. SSH or Hetzner Web Console. |
| `trolllollo` | Local Notebook | Multimedia, Gaming, Streaming, Dev | **Critical**. High priority. |
| `bettenlager` | Local Notebook | Multimedia, Streaming Client | Non-critical consumer device. |

## Repo structure

- `machines/` — host-specific NixOS configurations
- `nixos/` — system-wide modules/profiles (`base/`, `hardware/`, `network/`, `profiles/`, `workstation/`)
- `home/` — Home Manager (incl. `nixvim/`)
- `pkgs/by-name/` — auto-collected custom packages
- `secrets/` — SOPS-encrypted (see `sops-secrets` skill)
- `docs/` — infra overview, hardware specs, AI stack
- `static/` — non-Nix sources/assets
- `scripts/` — local dev helpers, git-ignored, machine-local only

## Dev workflow

- **Dev Shell:** `nix develop` — has `sops`, `ssh-to-age`, `nixos-anywhere`, treefmt, pre-commit.
- **Ad-hoc tools:** `nix shell -p <package>` or `nix run nixpkgs#<package>`. Do not use imperative package managers for one-off tools.
- **Linting/Formatting:** `treefmt` via `git-hooks.nix` pre-commit hook. Format with the treefmt binary, not manually.
- **Commit discipline (hard rules):**
  1. Commit each verified change as its **own logical step** the moment it is verified (build/test/read-back).
  2. Working directory is **clean** after every step — no WIP, no half-applied files, no unstaged verified changes.
  3. Never mix two steps into one commit.

## Boundaries

- MCP `os_switch`/`os_rollback` are **mutating** and gated (confirm + allowlisted host + gate).
- `os_dryrun` maps to `nh os dry-activate` — the real activation preview (build + planned unit changes, no apply, no root). `nh os switch -n` is build-only in nh 4.5.0.
- Remote hosts are **not** in the MCP allowlist — remote switches run via Bash `nh os switch .#HOST --target-host HOST`.

