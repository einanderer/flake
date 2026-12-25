---
name: nixos-wahl
description: "Guided NixOS operation selection: pick host (amateur/tentacle/trolllollo/bettenlager/odroid) and action (status/dryrun/build/switch/rollback) via ask, then run the matching self-admin MCP tool. Use for NixOS operations where the host or action is not fully specified."
---

# nixos-wahl — guided NixOS operations

For NixOS operations (status, dry-run, build, switch, rollback) on this flake.
Asks host + action via `ask`, then runs the matching `self-admin` MCP
tool (named here by its bare MCP name; the prefix depends on the harness).
See the `flake-nixos` skill for the apply sequence and boundaries, AGENTS.md
for host inventory and repo layout.

## When to use

- The user requests a NixOS operation without a fully specified host + action
  pair (e.g. "switch the flake", "check the system", "roll it back").
- Do **not** ask if both are already given — just proceed.

## Step 1 — pick host + action

One `ask` call, two questions (both required):

1. **Host**
   - `amateur` — local desktop, **MCP-managed** when the agent runs on it
   - `tentacle` — Hetzner VPS (VPN gateway)
   - `trolllollo` — notebook, **MCP-managed** when the agent runs on it
   - `bettenlager` — notebook
   - `odroid` — Odroid C2 (Home Assistant kiosk)
2. **Action**
   - `status` — generations, gate + allowlist state
   - `dryrun` — activation preview: build + planned unit changes, nothing applied; root through the gate, no confirm
   - `build` — build only: no activation, no root, safe any time
   - `switch` — **mutating**: activate the flake, sets boot default
   - `rollback` — **mutating** (recovery): activate a previous generation

## Step 2 — route by host

### The local host (`amateur` or `trolllollo`, MCP-managed)

`os_status` names the local host (`host`) and the hosts the server may
switch (`local_allowlist`).

| Action | Tool sequence |
|---|---|
| status | `os_status` (+ `os_generations` if generations needed) |
| dryrun | `os_dryrun` |
| build | `os_build` |
| switch | `os_status` → `os_dryrun` → confirm rollback target (below) → `os_switch(confirm: true)` → `os_status` |
| rollback | `os_generations` → pick target (below) → `os_rollback(generation: N, confirm: true)` → `os_status` |

- **switch** — before the mutation, state the fallback target and get an
  explicit yes: *"Fallback target on failure: generation N (current)"*
  (N from `os_status`, i.e. the generation a rollback would restore).
- **rollback** — offer the recent generations from `os_generations` as
  ask options (id + date). `generation: 0` means "previous".
- **After every mutation**: verify via `os_status` (latest == current, boot
  default updated). Never report a mutation as done without that read-back.

### Every other host

The `self-admin` server handles the local host only. The agent does not run
any `nh` command for another host, not even `build`. Tell the user the operation is
not possible headlessly and that they run it in their own interactive terminal;
the remote commands are in AGENTS.md (NixOS Management). Do not run them yourself.

## Hard rules

- Mutating operations (`switch`/`rollback`): explicit user confirmation, and the
  MCP's `confirm: true` + `nh-admin-gate` gate. **Never** bypass the gate with
  raw `sudo`/`nh` bash — it dead-ends without a TTY anyway.
- `dryrun` is the required preview before `switch` — always run it first and
  show the planned unit changes.
- Stay inside `os_*` tools for these operations; no ad-hoc `nix`/`git` here
  (those belong to the flake dev workflow, see `flake-nixos`).
