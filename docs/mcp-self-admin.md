# self-admin-mcp — Local NixOS Self-Administration

MCP stdio server that lets the agent administer the local NixOS flake through
`nh` (nix-community/nh; replaces `nixos-rebuild` for this repo): read-only
state, build-only checks, a dry-run preview, and — strictly gated — mutating
`switch`/`rollback`.

Companion reading: `docs/deployment.md` (what a switch does on each host, end
to end, including the remote hosts this server does not handle).

**nh version:** `nh` is not pinned separately; it follows `nixpkgs`. This
document describes the elevation contract in place since `nh` 4.5.0, checked
against 4.5.2. Mutating tools do not hand individual
`switch-to-configuration`/`nix build`/`ln` steps to the elevation program —
`nh` elevates **once** per mutation and re-invokes its own store path as
`nh __privileged <JSON op>` (op ∈ {NixosActivate, NixosRollback}); the gate
validates that op JSON field by field before re-elevating via `sudo -n` (see
§Security model). `os_dryrun` points at `nh os dry-activate` — the real
activation preview (build + planned unit changes, no apply). It takes the
same elevation path, because `switch-to-configuration dry-activate` only runs
as root; `switch -n` is only **build-only**.

## Build & wiring

- Source: `static/self-admin-mcp/src/main.py` (single file; stdio MCP server
  driven by plain `subprocess`, no venv).
- Build rule: `pkgs/by-name/self-admin-mcp.nix`. The generated
  `bin/self-admin-mcp` wrapper mirrors the python `mcp` package bootstrap
  (shebang+coding lines, then one `addsitedir` line, then the entry point
  `import main; main.main()`) so `mcp.server` resolves without a venv.
- **Stable install (GC-proof)**: the NixOS module
  `nixos/modules/default/self-admin-mcp.nix` (option
  `anderer.mcp.selfAdminMcp.enable`, default `false`, enabled in
  `machines/amateur.nix` and `machines/trolllollo.nix`) puts the package
  into `environment.systemPackages`, so the binary lives at
  `/run/current-system/sw/bin/self-admin-mcp` — the same mechanism as
  `nh-admin-gate` (`nixos/modules/default/nh-admin-gate.nix`). Harness
  configs reference that stable path, never a volatile `/nix/store` path,
  so flake rebuilds can't leave the MCP server pointing at a GC'd
  derivation.
- Harness wiring: the server is registered under the name `self-admin`.
  `.omp/mcp.json` in this repo is the working example for omp. Pi loads the
  same wiring from `.pi/mcp.json` in this repo (trust-gated project wiring,
  so the server only loads when Pi runs in this directory). This document
  names tools by their bare MCP name (`os_status`, `os_switch`, …); the
  prefix an agent sees in front of it depends on the harness.

  `command` and `NH_ADMIN_GATE` are **stable system paths**: a flake
  rebuild that changes either package needs **no config edits** — the next
  `nh os switch` delivers the new binary under the same path, and GC can
  never break the link.

  The client timeout in `.omp/mcp.json` is 40 min (`timeout: 2400000`).
  Pi's `.pi/mcp.json` uses the same 40 min in seconds (`timeout: 2400`).
  The server allows `os_build` 60 min, so the client cuts off a longer
  build first.

## Environment configuration

All config is env-driven; empty defaults make the server read-only.

| Variable | Meaning | Default |
| :--- | :--- | :--- |
| `NH_ADMIN_FLAKE_DIR` | flake dir; `cwd` for every `nh` call | `/home/anderer/flake` |
| `NH_ADMIN_LOCAL_HOSTS` | names this box may have to be switchable, separated by commas or whitespace | `""` → no switch possible |
| `NH_ADMIN_GATE` | gate binary path (stable: `/run/current-system/sw/bin/nh-admin-gate`); mutating tools **refuse** when unset or not executable (no fallback) | `""` → read-only server |
| `NH_ADMIN_NH_BIN` | the `nh` binary; must resolve to the system `nh`, or the gate rejects `os_dryrun`/`os_switch`/`os_rollback` | `/run/current-system/sw/bin/nh` |

A host argument must be empty or the local host name, and the local host
name must be in `NH_ADMIN_LOCAL_HOSTS` (exact match); anything else is
rejected inside the server before `nh` is ever spawned. The checked-in
wiring lists `amateur` and `trolllollo`, so each of them can switch itself
and nothing else.

The server starts `nh` with only `USER`, `LOCALE_ARCHIVE`, `PATH`, `NIX_PATH`,
`HOME` and `TMPDIR` from its own environment. `nh` passes parts of its
environment on in the gate's argv (never `HOME` or `TMPDIR`), and the gate
rejects every key other than `USER`, `LOCALE_ARCHIVE`, `PATH` and `NIX_PATH`.
`NH_FLAKE`, `NH_OS_FLAKE` and `NH_ELEVATION_STRATEGY` never reach `nh`, so
they cannot influence a call made by the server.

## Tool surface

| Tool | Class | nh call | Params |
| :--- | :--- | :--- | :--- |
| `os_status` | read | `nh os info --json --elevation-strategy=none` + `git status` | — |
| `os_generations` | read | `nh os info --json --elevation-strategy=none` | `limit` (10, max 50) |
| `os_build` | build-only (no activation, no root) | `nh os build .#<host> --elevation-strategy=none` | `hostname` (empty = local) |
| `os_dryrun` | dry-run (activation preview, root via gate) | `nh os dry-activate .#<host> --elevation-strategy <gate>` | `hostname` |
| `search_packages` | read | `nh search packages <query>` | `query`, `limit` (15, max 50) |
| `search_options` | read | `nh search options <query>` | `query`, `limit` (15, max 50) |
| `os_switch` | **mutating** | `nh os switch .#<host> --elevation-strategy <gate>` | `hostname`, `confirm: bool` |
| `os_rollback` | **mutating** (recovery) | `nh os rollback -t <GEN> --elevation-strategy <gate>` | `hostname`, `generation` (0 = previous), `confirm: bool` |

`os_status` reports `current_system_generation` (running), `boot_generation`
(boot default) and `latest_generation`. `os_generations` returns
`running_generation`, `boot_generation` and the newest `limit` entries as a
list.

Server-side timeouts: `os_status` 30 s, `os_generations` 60 s, search 120 s,
`os_dryrun` 15 min, `os_rollback` 10 min, `os_switch` 30 min, `os_build`
60 min.

Mutating tools require **all three**: allowlisted host, `confirm: true`, and a
set+executable `NH_ADMIN_GATE` — and `nh` is invoked with
`--elevation-strategy <NH_ADMIN_GATE>`, so any mutation rides layer 3 below:
a **single** elevation invocation per mutation (`nh __privileged <JSON op>`,
not one per step). Run `os_dryrun` before `os_switch` — it is the true
activation preview (`switch -n` would only build).

`os_dryrun` requires the allowlisted host and the gate, but no `confirm`: it
rides the same layer 3 with `action = DryActivate` and changes nothing.

## Remote operation

The server handles the local host only; it has no `--target-host` path.
Remote hosts are deployed by a human with a TTY; the procedure is in
`docs/deployment.md`.

## Security model (three layers)

1. **Env allowlist** (empty by default) — host validation in the server;
   nothing else reaches `nh`.
2. **`confirm: true`** — model-visible second ring on mutating tools.
3. **OS-level gate** (`nh-admin-gate`) — the innermost layer, the last check
   before root; see below.

The layers are no privilege boundary against the user `anderer`. The gate
limits the form of an operation (the system `nh`, one validated op, a system
named `nixos-system-<host>-*`), not its content:

- Whoever can write the flake tree decides what a switch activates as root.
- The derivation check is a name check; any derivation with that name passes.
- `os_dryrun` runs the `switch-to-configuration` of the freshly built tree as
  root without `confirm`. It changes nothing as long as no module defines
  activation scripts with `supportsDryActivation`; none does today.

### `nh-admin-gate`

- Build: `pkgs/by-name/nh-admin-gate.nix`; the bash source is
  `static/self-admin-gate/nh-admin-gate.sh` (plain shell, no nix-string
  escaping — store paths injected via `@BASH@`/`@NIX@`/`@JQ@`/`@ENV@`/
  `@READLINK@`). It looks nothing up through `PATH`.
- Activation: option `anderer.security.nhAdminGate.enable` (default `false`,
  enabled in `machines/amateur.nix` and `machines/trolllollo.nix`) in
  `nixos/modules/default/nh-admin-gate.nix` installs a single
  `security.sudo-rs.extraRules` entry: user `anderer`, host `ALL`, option
  `NOPASSWD`, command = `/run/current-system/sw/bin/nh-admin-gate`, the
  stable path. The rule names no other command and does not restrict
  arguments; checking them is the gate's job. It is the only `NOPASSWD`
  sudo rule: any other `sudo -n` fails with "A terminal is required to
  authenticate".
- Runtime: **contract since nh 4.5.0** — `nh` elevates once per mutation
  and invokes the gate as
  `nh-admin-gate env USER=… LOCALE_ARCHIVE=… PATH=… NIX_PATH=… <nh>
  __privileged <JSON op>`; nothing else is accepted. `<nh>` must be the
  store path that `/run/current-system/sw/bin/nh` resolves to; any other
  `nh` is rejected. The op is `{NixosActivate:{action:"Switch",
  switch_to_configuration, system, continue_on_activation_failure:false,
  install_bootloader:false, systemd_run, nix_args:[]}}` or
  `{NixosRollback:{target_profile, previous_profile, switch_to_configuration,
  systemd_run}}`. The gate validates the **op JSON field by field** (op
  name, action = `Switch` or, for `os_dryrun`, `DryActivate`, `install_bootloader`/
  `continue_on_activation_failure` must be `false`, empty `nix_args`,
  `system` must be a bare store path, exact
  `switch_to_configuration` = `<system>/bin/switch-to-configuration` or
  `<target_profile>/bin/switch-to-configuration`, `target_profile` must be
  an existing `/nix/var/nix/profiles/system-<gen>-link` symlink,
  `previous_profile` must be absent or one too) — and then
  checks the derivation name: `nix derivation show` on the system path must
  yield a derivation named `nixos-system-<this host>-*`.
- Runtime: the env-prefix argv before the program is re-validated by key
  (allowlist `USER|LOCALE_ARCHIVE|PATH|NIX_PATH`); the gate re-executes
  itself via `sudo -n` (non-interactive; no fallback to a non-elevated run,
  which is also the server's policy). As root it drops the caller's env
  values and execs the validated `nh` command under `env -i` with a fixed
  `PATH=/run/current-system/sw/bin`, the system `LOCALE_ARCHIVE`,
  `HOME=/root` and `USER=root`; `nh` resolves `systemd-run`, `nix` and `ln`
  through `PATH`.

Every rejection exits 1 **before** the `sudo` re-exec.

## Deliberately NOT exposed

- `nh clean *` — destructive store GC; never on the MCP hot path.
- `nh os boot` / `nh os test` — activation paths not needed for this setup;
  `rollback` is the recovery path that IS exposed.
- `nh home *` — this flake has no standalone `homeConfigurations` (home
  manager lives inside the OS config); `nh home switch` would be a no-op.
- Any remote target — see the "Remote operation" section above.
