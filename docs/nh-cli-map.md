# `nh` CLI Map — for the NixOS self-admin MCP

Which `nh` (`nix-community/nh`) commands the `self-admin-mcp` server may run,
split into read and mutating. Server: `static/self-admin-mcp/src/main.py`.
Policy and gate: `docs/mcp-self-admin.md`.

`nh` is not version-pinned here. The gate recognizes the elevation contract by
store path, not by version string.

## Tool classes

| MCP tool | nh call | Class | Root | Exposed |
|---|---|---|---|---|
| `os_generations` | `nh os info` | read | no | yes |
| `os_build` | `nh os build .#<host>` | build only, no activation | no | yes |
| `os_dryrun` | `nh os dry-activate .#<host>` | activation preview, nothing applied | no | yes |
| `os_switch` | `nh os switch` | mutating, sets boot default | yes | gated |
| `os_rollback` | `nh os rollback -t <GEN>` | mutating, recovery | yes | gated |
| `os_boot`, `os_test` | `nh os boot` / `nh os test` | mutating | yes | no |
| `home_switch` | `nh home switch` | mutating, user profile | no | no |
| `search_packages`, `search_options` | `nh search packages` / `options` | read, live network | no | yes |
| `nh clean *` | garbage collection | destructive | yes | never |

"Gated" means: host allowlisted, `confirm: true`, and gate env set.

## Dry-run semantics

- `nh os switch -n` / `--dry` builds only. It does not activate.
- `nh os dry-activate` is the activation preview: planned unit start/stop list
  and diff, nothing applied. `os_dryrun` uses this.

## Elevation (`amateur`)

- User `anderer` is in `wheel`. There is no passwordless sudo: `sudo -n` fails
  with "A terminal is required to authenticate".
- The only NOPASSWD rule covers the `nh-admin-gate` store path
  (`anderer.security.nhAdminGate.enable`, `nixos/modules/default/nh-admin-gate.nix`).
- Mutating calls pass `--elevation-strategy <gate store path>`. `nh` elevates
  once and re-invokes itself as `nh __privileged <JSON op>`. The gate validates
  the op JSON field by field, then re-execs via `sudo -n` as root. The legacy
  per-step argv forms (`switch-to-configuration`, `nix`, `ln`) are still
  validated as defense-in-depth.
- Read and build calls pass `--elevation-strategy=none` and never prompt.
- Mutating tools refuse to run when the gate env is unset.

## Remote targets

- `nh` supports `--target-host` and `--build-host`. The MCP does not use them.
- `NH_ADMIN_REMOTE_HOSTS` stays empty in the harness configs.
- **Open:** remote activation from the MCP is untested. It needs a
  target-side elevation strategy and an SSH key. The default stays a hard
  allowlist, empty until configured.
- Remote deploys (`tentacle`, `trolllollo`) are done by a human with a TTY.
  See `AGENTS.md`.

## Environment

- `cwd` must be the flake dir (`/home/anderer/flake`), so `nh os switch .`
  resolves `.#amateur`.
- `NH_FLAKE` / `NH_OS_FLAKE` pin the installable.
- `NH_ELEVATION_STRATEGY` overrides `-e` per process.
