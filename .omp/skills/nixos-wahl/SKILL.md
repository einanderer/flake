---
name: nixos-wahl
description: "Guided NixOS operation selection: pick host (amateur/tentacle/trolllollo/bettenlager) and action (status/dryrun/build/switch/rollback) via questionnaire, then run the matching self-admin MCP tool. Use for NixOS operations where the host or action is not fully specified."
---

# nixos-wahl — guided NixOS operations

For NixOS operations (status, dry-run, build, switch, rollback) on the 4-host flake.
Asks host + action via `questionnaire`, then runs the matching `self-admin` MCP
tool (prefix `mcp__self_admin__`). See the `flake-nixos` skill for repo layout,
host inventory and boundaries.

## When to use

- The user requests a NixOS operation without a fully specified host + action
  pair (e.g. "switch the flake", "check the system", "roll it back").
- Do **not** ask if both are already given — just proceed.

## Step 1 — pick host + action

One `questionnaire`, two questions (both required):

1. **Host**
   - `amateur` — local desktop, **MCP-managed**
   - `tentacle` — Hetzner VPS (VPN gateway)
   - `trolllollo` — notebook
   - `bettenlager` — notebook
2. **Action**
   - `status` — generations, gate + allowlist state
   - `dryrun` — activation preview: build + planned unit changes, nothing applied, no root
   - `build` — build only: no activation, no root, safe any time
   - `switch` — **mutating**: activate the flake, sets boot default
   - `rollback` — **mutating** (recovery): activate a previous generation

## Step 2 — route by host

### `amateur` (MCP-managed)

| Action | Tool sequence |
|---|---|
| status | `os_status` (+ `os_generations` if generations needed) |
| dryrun | `os_dryrun` |
| build | `os_build` |
| switch | `os_status` → `os_dryrun` → confirm rollback target (below) → `os_switch(confirm: true)` → `os_status` |
| rollback | `os_generations` → pick target (below) → `os_rollback(generation: N, confirm: true)` → `os_status` |

- **switch** — before the mutation, state the fallback target and get an
  explicit yes: *"Rollback-Ziel bei Fehlschlag: Generation N (aktuell)"*
  (N from `os_status`, i.e. the generation a rollback would restore).
- **rollback** — offer the recent generations from `os_generations` as
  questionnaire options (id + date). `generation: 0` means "previous".
- **After every mutation**: verify via `os_status` (latest == current, boot
  default updated). Never report a mutation as done without that read-back.

### Other hosts (tentacle, trolllollo, bettenlager)

Not in the MCP allowlist (`NH_ADMIN_LOCAL_HOSTS=amateur`). The agent can only:

- **build** — `nh os build .#<host>` (local build, no ssh, no mutation).

Everything else is **not possible headlessly** — hand the user the exact
command for their interactive terminal (build machine):

```bash
# preview (activation), then activate:
nh os dry-activate .#<host> --target-host <host>
nh os switch .#<host> --target-host <host>
```

Remote status: on the host itself, `nh os info` (via ssh; tentacle also
Hetzner web console).

## Hard rules

- Mutating operations (`switch`/`rollback`): explicit user confirmation, and the
  MCP's `confirm: true` + `nh-admin-gate` gate. **Never** bypass the gate with
  raw `sudo`/`nh` bash — it dead-ends without a TTY anyway.
- `dryrun` is the required preview before `switch` — always run it first and
  show the planned unit changes.
- Stay inside `os_*` tools for these operations; no ad-hoc `nix`/`git` here
  (those belong to the flake dev workflow, see `flake-nixos`).
