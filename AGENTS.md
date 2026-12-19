# 🤖 Agent Instructions

## 🛠️ Core Commands

### NixOS Management
- **Apply configuration (agent / headless — ALWAYS):** via the `self-admin` MCP
  server: `os_status` → `os_dryrun` →
  `os_switch` (`confirm: true`, runs through the `nh-admin-gate`, no TTY).
  See `docs/deployment.md` for what each step does, `docs/mcp-self-admin.md`
  for the server and gate, and the `flake-nixos` skill for the exact sequence.
- **If the `self-admin` MCP is unavailable:** do not run any `nh os` command via bash. Stop, and report the MCP error to the user.
- **Naming:** the MCP server is `self-admin`; binary and package are `self-admin-mcp`. Docs name tools by their bare MCP name (`os_status`); the prefix in front of it depends on the harness.
- **Harness wiring:** `.pi/mcp.json` (pi, trust-gated project wiring — the server only loads when Pi runs in this repo) and `.omp/mcp.json` (omp).
- **Remote host (human with a TTY only):** `nh os switch .#HOSTNAME --target-host HOSTNAME`
  — asks for the remote sudo password on the local terminal (procedure in `docs/deployment.md`). The MCP server handles the local host only; agents must not run this (same TTY/sudo problem as local switch).
- **Humans with a TTY only:** `nh os switch .` (sudo prompts for a password)
  — never use this from an agent, it dead-ends on "sudo: A terminal is
  required to authenticate".

### Secrets Management (SOPS)
- **Add new machine:**
  1. `ssh-to-age < /etc/ssh/ssh_host_ed25519_key.pub`
  2. Edit `.sops.yaml`: add the new key, and a `path_regex` rule for `secrets/<host>.yaml` if the host has its own secrets file.
  3. Run `sops updatekeys <file>` for every affected file (e.g. `secrets.yaml`, `secrets/<host>.yaml`). Without this the new host cannot decrypt.
- **Update SOPS keys:** `sops updatekeys secrets.yaml`
- **Edit secrets:** `sops edit <file>`
- **Decrypt secrets:** `sops decrypt <file>`

## 🏗️ Architecture & Structure
- **`machines/`**: Host-specific NixOS configurations.
- **`nixos/`**: System-wide NixOS modules and profiles (`nixos/modules/`, subtrees: `base/`, `default/`, `hardware/`, `network/`, `profiles/`, `workstation/`).
- **`home/`**: Home Manager configurations (user environment), incl. `nixvim/` LSP setup.
- **`pkgs/`**: Custom package definitions (`pkgs/by-name/*` auto-collected into `packages.*`).
- **`secrets/`**: Per-host SOPS-encrypted files (`secrets/<host>.yaml`).
- **`secrets.yaml`** (repo root): shared SOPS-encrypted file, referenced by `nixos/modules/`.
- **`docs/`**: Documentation (infrastructure overview, deployment, hardware specs, AI stack; see `docs/infrastructure_overview.md`).
- **`static/`**: Non-Nix sources & assets (MCP server code, wallpapers, patches).
- **`scripts/`**: Local dev helpers — **git-ignored, machine-local only**.

## 🌐 Host Inventory

| Hostname | Type | Role | Notes |
| :--- | :--- | :--- | :--- |
| `amateur` | Local Desktop | Gaming, Streaming Server, Dev, Multimedia | **Core Deployment Machine**. Remote builds happen here. |
| `tentacle` | External VPS (Hetzner) | VPN Gateway | **Critical Infrastructure**. Accessible via SSH or Hetzner Web Console. |
| `trolllollo` | Local Notebook | Multimedia, Gaming, Streaming, Dev | **Critical**. High priority, similar importance to `amateur`. |
| `bettenlager` | Local Notebook | Multimedia, Streaming Client | Non-critical consumer device. |
| `odroid` | Local SBC (Odroid C2) | Home Assistant Kiosk | aarch64, built on `amateur` under emulation. First install by SD image (`docs/deployment.md`). |
| `server` | QEMU VM | Unused | Legacy from refactoring, currently not in use. Configuration (`machines/server.nix`) is kept. |

## 📝 Development Workflow
- **Linting/Formatting:** `nix fmt` runs treefmt (nixfmt, deadnix, nixf-diagnose). `git-hooks.nix` provides the pre-commit hooks inside `nix develop`; `.pre-commit-config.yaml` is a generated symlink, do not edit it.
- **Dev Shell:** Use `nix develop` to enter a shell with `sops`, `ssh-to-age`, `nix-fast-build`, and `nixos-anywhere`.
- **Ad-hoc Tools:** For temporary tools not in the dev shell, use `nix shell nixpkgs#<package>` or `nix run nixpkgs#<package>` instead of imperative package managers.

## 🔒 Approval Before Changes
- No file edits, commits, reverts, `git reset`, deletions (files, reflog, Nix store, links), or deploys without explicit approval in chat.
- Before any change, show the plan in chat: affected files, exact change, and every decision with impact (breaking changes, removed IDs, options, or aliases). Wait for an explicit "yes".

## 📦 Commit Discipline
- Commit only after explicit approval; see Approval Before Changes.
- The **working directory is clean** after every step: no WIP, no half-applied files, no unstaged verified changes.
- Never mix two steps into one commit.
- **Exception, lock update:** `nix flake update --commit-lock-file` (full update) is one commit for all inputs. Workflow in skill `flake-lock`.
- **Push:** do not push unless the user asks. At the end of a task, report how many local commits are ahead of `origin/main`.
