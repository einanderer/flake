---
name: flake-lock
description: Update flake inputs and flake.lock for the NixOS flake in this repo. One input per commit, or a full update as one lock commit via `nix flake update --commit-lock-file`. build/dry-run verification through the self-admin MCP, nixpkgs dedup check. Use when bumping, pinning or reviewing flake inputs, or when `flake.lock` changes.
---

# flake-lock

Updates `flake.lock` for this repo. Read `AGENTS.md` first; this skill covers only the lock workflow.

## Inputs in this flake

Source: `flake.nix`, block `inputs`.

- `nixpkgs`: `github:NixOS/nixpkgs/nixos-unstable-small`. The only nixpkgs source.
- Follow `nixpkgs` (`inputs.nixpkgs.follows`): `treefmt-nix`, `git-hooks`, `sops-nix`, `disko`, `nixos-anywhere`, `home-manager`, `nix-index-database`, `nixvim`, `lanzaboote`, `stylix`, `bad_gateway`, `spicetify-nix`.
- `nixos-anywhere` also follows `nixos-stable` to `nixpkgs` and `disko` / `treefmt-nix` to the top-level inputs.
- `flake-parts`: `nixpkgs-lib` follows `nixpkgs`. `nixvim` and `stylix` follow `flake-parts`.
- No nixpkgs input of its own: `flake-root`, `flake-compat`.
- `potatofox`: `flake = false`, a plain git source from codeberg.
- `lanzaboote`: `url` tracks the `master` branch. Each update moves it.
- `chaotic` is commented out in `flake.nix`. Do not re-enable it without a separate review.

## Workflow

1. **Preflight.** `git status` clean. `flake.lock` is tracked. Otherwise stop and report.
2. **Current state.** `nix flake metadata` shows the locked revision of every input.
3. **Update.** Two ways:
   - One input: `nix flake update --commit-lock-file <input>`.
   - Full update, the default for "update" without an input: `nix flake update --commit-lock-file`. One commit for all inputs; Nix lists the changes in the commit message. Changes every host at once.
4. **Check the lock.** `nix flake check --no-build`. This is an eval-only pass and shows errors quickly.
5. **Dedup check.** Exactly one nixpkgs node may exist in the lock:
   `jq -r '.nodes | keys[] | select(startswith("nixpkgs"))' flake.lock`
   Expected output: `nixpkgs` only (verified on the current lock). A `nixpkgs_2` or higher means a second nixpkgs was pulled in, usually a missing `follows`. Fix it in `flake.nix` before committing; after a full-update commit, revert it first (step 8).
6. **Build and dry-run through the MCP.** Only for the local host, and only if the `self-admin` server may switch it (`amateur`, `trolllollo`):
   - `os_build` (build only, no root).
   - `os_dryrun` (activation preview, nothing applied).
   For other hosts: report that the human must check them with `nh` on a TTY. Agents do not run `nh` against remote hosts (AGENTS.md).
7. **Apply only on request.** `os_switch` with `confirm: true` only when the user asks. Afterwards `os_status` must show latest == current.
8. **Commit.** One input: `flake.lock` (and `flake.nix` only if it changed) in its own commit. Subject names the input, e.g. `flake: update nixpkgs`. Bullets give the old and new `rev` from `git diff flake.lock`. Full update: the commit already exists from step 3; run steps 4-6 on it. If they fail, `git revert --no-edit HEAD`, then fix the cause and redo the update. Never mix a lock bump with other changes.

## Pitfalls

- Flakes evaluate tracked files only. A new file in the flake needs `git add` before `nix flake check`.
- A `nixpkgs` bump changes all six hosts (`amateur`, `bettenlager`, `odroid`, `server`, `tentacle`, `trolllollo`). Check at least the local host with the dry-run.
- `stylix`, `nixvim` and `lanzaboote` are coupled to `nixpkgs`. Updating `nixpkgs` alone can break them. Run `nix flake check --no-build` after every `nixpkgs` bump.
- `lanzaboote` follows `master`. Its changes are not pinned to a release.

## Rollback

- Not yet switched: `git revert <sha>` on the lock commit, then `nix flake check --no-build`.
- Already switched: `os_rollback` through the MCP (`generation: 0` for the previous generation). Then revert the lock commit.
