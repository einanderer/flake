---
name: flake-nixos
description: Apply the NixOS flake (amateur, tentacle, trolllollo, bettenlager, odroid) through the self-admin MCP and `nh`. Apply sequence, dev workflow and boundaries. Use when building/switching/rolling back the flake, touching machines/, nixos/, home/, pkgs/ or doing any system-admin work in this flake.
---

# flake-nixos

Quick-start for working in this flake. Full detail: `AGENTS.md` (rules, host
inventory, repo layout), `docs/deployment.md` (what a switch does on each
host), `docs/mcp-self-admin.md` (MCP server and gate).

## Applying a configuration

**Agents (headless — the default assumption): always use the `self-admin` MCP
server, never `sudo`/TTY.** Tools are named by their bare MCP name; the prefix
in front of it depends on the harness.

```
1. os_status        # current vs latest generation, gate + allowlist
2. os_build         # build-only, no root, safe anytime (or skip —
                       os_switch builds if needed)
3. os_dryrun        # activation preview (build + planned unit changes,
                       nothing applied; root via the nh-admin-gate)
4. os_switch        # confirm: true; runs through the nh-admin-gate
                     (NOPASSWD sudo, no TTY required)
5. os_status        # verify latest == current, boot default updated
```

The MCP server handles the local host only, and only if its name is in
`NH_ADMIN_LOCAL_HOSTS` in `.omp/mcp.json` (omp) and `.pi/mcp.json` (pi —
trust-gated project wiring; the skills in `.omp/skills/` are loaded by Pi
when this project is trusted) (currently `amateur` and `trolllollo`). Remote hosts
are for humans only: agents must not run `nh` against them (see AGENTS.md,
NixOS Management; procedure in `docs/deployment.md`).

**Humans with a TTY** may use `nh os switch .` directly (sudo will prompt for
a password). Do NOT do this from an agent — it dead-ends on
"sudo: A terminal is required to authenticate".

## Hosts and repo layout

See AGENTS.md, "Host Inventory" and "Architecture & Structure".

## Dev workflow

- **Dev Shell:** `nix develop` — has `sops`, `ssh-to-age`, `nixos-anywhere`, treefmt, pre-commit.
- **Ad-hoc tools:** `nix shell nixpkgs#<package>` or `nix run nixpkgs#<package>`. Do not use imperative package managers for one-off tools.
- **Linting/Formatting:** `treefmt` via `git-hooks.nix` pre-commit hook. Format with the treefmt binary, not manually.
- **Commit discipline (hard rules, AGENTS.md):**
  1. Commit only after explicit approval; each verified change is its **own logical step**.
  2. Working directory is **clean** after every step — no WIP, no half-applied files, no unstaged verified changes.
  3. Never mix two steps into one commit.

## Boundaries

- MCP `os_switch`/`os_rollback` are **mutating** and gated (confirm + allowlisted host + gate).
- `os_dryrun` maps to `nh os dry-activate` — the real activation preview (build + planned unit changes, no apply; as root through the gate, no confirm). `nh os switch -n` is build-only in nh 4.5.x.
- Remote hosts are not handled by the MCP server. Agents must not run `nh` against them (see AGENTS.md).
