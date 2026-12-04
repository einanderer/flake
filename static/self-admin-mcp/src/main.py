"""self-admin-mcp — MCP stdio server for self-administering the local NixOS
flake through `nh` (nix-community/nh, replaces `nixos-rebuild` for this repo).

Tool surface (see docs/mcp-self-admin.md for the full contract):

  read:
    os_status          running, boot and latest generation, git state, gate
    os_generations     `nh os info --json` (newest system generations)
    search_packages    `nh search packages`  (read-only registry search)
    search_options     `nh search options`   (read-only option search)
  build-only (no activation, no boot entry, no root):
    os_build           `nh os build .#<host>`
  dry-run (root through the gate, nothing applied, no `confirm`):
    os_dryrun          `nh os dry-activate .#<host>` via elevation strategy
                       = gate (activation preview: planned unit changes)
  mutating (require `confirm: true` AND the elevated gate path to be set):
    os_switch          `nh os switch .#<host>` via elevation strategy = gate
    os_rollback        `nh os rollback [-t GEN]` via elevation strategy = gate

Security model (three independent layers, this is the OUTERMOST one only):
  1. Env allowlist (empty by default):
       NH_ADMIN_FLAKE_DIR   flake directory (cwd for all `nh` calls)
       NH_ADMIN_LOCAL_HOSTS names this box may have to be switchable
                            (separated by commas or whitespace)
     A host argument must be the local host name and be in that list;
     nothing else reaches nh.
  2. `confirm: true` is mandatory on mutating tools (model-visible 2nd ring).
  3. OS-level: os_dryrun and the mutating tools run only through an elevation
     strategy that is the gate binary named by `NH_ADMIN_GATE` (sudoers
     NOPASSWD rule on its stable path); the gate re-validates the argv and
     the derivation name itself. When `NH_ADMIN_GATE` is unset, they refuse.

Deliberately NOT exposed: `nh clean *` (destructive store cleanup),
`nh os boot`, `nh os test`, `nh home *` (this flake has no standalone
homeConfigurations — home manager lives inside the OS config), and any
remote target (humans deploy remote hosts, see docs/deployment.md).
"""

from __future__ import annotations

import json
import os
import re
import socket
import subprocess
import sys
import time

# ---------------------------------------------------------------------------
# config (all env-driven, empty defaults = read-only server)
# ---------------------------------------------------------------------------

FLAKE_DIR = os.environ.get("NH_ADMIN_FLAKE_DIR", "/home/anderer/flake")
LOCAL_HOSTS = frozenset(
    h for h in re.split(r"[,\s]+", os.environ.get("NH_ADMIN_LOCAL_HOSTS", "")) if h
)
LOCAL_HOSTS_TEXT = ", ".join(sorted(LOCAL_HOSTS))
GATE = os.environ.get("NH_ADMIN_GATE", "")

NH_BIN = os.environ.get("NH_ADMIN_NH_BIN", "/run/current-system/sw/bin/nh")

# Env hygiene for the launched `nh`:
#   `nh` FORWARDS parts of its own process env into the
#   elevation-strategy argv (nh os dry-activate/switch/rollback). The gate validates
#   every KEY=val in that argv against a strict allowlist — see
#   nh-admin-gate.sh (env-key allowlist). Any key OUTSIDE
#   that allowlist makes the gate REJECT the whole invocation (fail-closed,
#   correct behavior).
#   This module is driven by the agent harness and inherits
#   NH_ADMIN_*, PWD, USER,
#   SHELL, TERM, SHLVL, XDG_*, HOME, PATH, NIX_PATH (…). If we launched `nh`
#   with the full env, the gate would see NH_ADMIN_*, PWD, TERM, … and
#   reject (T2c attempt #1: REJECT: disallowed env key 'NH_ADMIN_LOCAL_HOSTS').
#   Hand `nh` ONLY the gate-allowlisted keys. The resulting env is a SUBSET of
#   the allowlist, so whatever nh forwards is already inside it. This keeps
#   the gate's own fail-closed allowlist as the single source of truth — we
#   don't loosen it, we just make our nh clean.
_NH_ENV_KEYS: tuple[str, ...] = (
    "USER", "LOCALE_ARCHIVE", "PATH", "NIX_PATH", "HOME", "TMPDIR",
)


def _nh_env() -> dict[str, str]:
    """Curated env for the launched `nh`: exactly the gate-allowlisted keys.

    Any other key (NH_ADMIN_*, PWD, SHELL, TERM, SHLVL, XDG_*, …) is stripped.
    The values come from THIS process (the MCP server), so we see what nh
    sees. If a key is missing from the server env, it is simply absent (nh
    inherits the normal user-env contract of `nix`).
    """
    return {k: os.environ[k] for k in _NH_ENV_KEYS if k in os.environ}


OUT_LIMIT = 12000  # truncate tool output so agent context stays usable
JSON_LIMIT = 1_000_000  # `nh os info --json` must arrive whole to be parsed

TIMEOUTS = {
    "info": 60,
    "build": 3600,
    "dry": 900,
    "search": 120,
    "switch": 1800,
    "rollback": 600,
    "status": 30,
}


def _default_host() -> str:
    try:
        return socket.gethostname()
    except OSError:
        return ""


def _log_err(msg: str) -> None:
    sys.stderr.write(f"[self-admin-mcp] {msg}\n")


# ---------------------------------------------------------------------------
# validation
# ---------------------------------------------------------------------------


def _check_host(host: str) -> str | None:
    """Error text unless `host` (empty = this box) is the local host and that
    name is in NH_ADMIN_LOCAL_HOSTS."""
    local = _default_host()
    if host and host != local:
        return (
            f"host {host!r} is not this host ({local!r}); this server only "
            "handles the local host"
        )
    if local not in LOCAL_HOSTS:
        return (
            f"local host {local!r} not in NH_ADMIN_LOCAL_HOSTS "
            f"{LOCAL_HOSTS_TEXT!r}; reconfigure the server env before switching"
        )
    return None


def _gate_ok() -> bool:
    """True when NH_ADMIN_GATE names an executable."""
    return bool(GATE) and os.access(GATE, os.X_OK)


def _run(
    args: list[str],
    timeout: int,
    cwd: str | None = None,
    out_limit: int = OUT_LIMIT,
) -> dict:
    """Run a command; return a result envelope (never raises)."""
    started = time.monotonic()
    try:
        proc = subprocess.run(
            args,
            cwd=cwd or FLAKE_DIR,
            capture_output=True,
            text=True,
            timeout=timeout,
            # Launch `nh` with a CURATED env (only the gate-allowlisted keys);
            # see _nh_env() above. Full MCP-process env would leak NH_ADMIN_*,
            # PWD, SHELL, TERM, SHLVL, XDG_* into nh and thus into the gate
            # argv — REJECTing the switch (fail-closed, but blocks real ops).
            env=_nh_env(),
        )
        rc, stdout, stderr = proc.returncode, proc.stdout, proc.stderr
    except subprocess.TimeoutExpired:
        return {
            "ok": False,
            "error": f"timed out after {timeout}s",
            "cmd": " ".join(args),
        }
    except OSError as e:
        return {"ok": False, "error": str(e), "cmd": " ".join(args)}

    duration = time.monotonic() - started
    out = {
        "cmd": " ".join(args),
        "rc": rc,
        "ok": rc == 0,
        "duration_s": round(duration, 2),
        "stdout": stdout[:out_limit],
        "stderr": stderr[:out_limit],
    }
    if len(stdout) > out_limit or len(stderr) > out_limit:
        out["truncated"] = True
    return out


# ---------------------------------------------------------------------------
# tool implementations
# ---------------------------------------------------------------------------


def _os_info(timeout: int) -> tuple[dict | None, dict]:
    """`nh os info --json`: (generations newest first + running/boot numbers,
    run envelope). The first element is None when the call or the parse
    failed; the envelope then carries the error."""
    r = _run(
        [NH_BIN, "os", "info", "--json", "--elevation-strategy=none"],
        timeout,
        out_limit=JSON_LIMIT,
    )
    if not r["ok"]:
        return None, r
    try:
        doc = json.loads(r["stdout"])
        info = {
            "running": doc["runningGeneration"],
            "boot": doc["bootGeneration"],
            "generations": sorted(
                doc["generations"], key=lambda g: g["number"], reverse=True
            ),
        }
    except (ValueError, KeyError, TypeError) as e:
        r["ok"] = False
        r["error"] = f"cannot parse `nh os info --json`: {e!r}"
        return None, r
    return info, r


def _t_os_status() -> dict:
    """Read: running, boot and latest generation + repo state + gate state."""
    result = {
        "host": _default_host(),
        "flake_dir": FLAKE_DIR,
        "local_allowlist": LOCAL_HOSTS_TEXT,
        "gate": GATE or "(unset — os_dryrun and mutating tools disabled)",
        "gate_ok": _gate_ok(),
    }
    info, r = _os_info(TIMEOUTS["status"])
    if info is not None:
        gens = info["generations"]
        result["current_system_generation"] = info["running"]
        result["boot_generation"] = info["boot"]
        result["latest_generation"] = gens[0]["number"] if gens else None
    else:
        result["generation_error"] = (r.get("error") or r.get("stderr", ""))[:500]
    git = _run(
        [
            "git",
            "-C",
            FLAKE_DIR,
            "status",
            "--porcelain",
            "--branch",
        ],
        TIMEOUTS["status"],
    )
    if git["ok"]:
        git_lines = git["stdout"].strip().splitlines()
        branch = git_lines[0] if git_lines else ""
        result["git_branch"] = branch.removeprefix("## ").split(" ")[0]
        result["git_dirty_files"] = len(git_lines) - 1
    return result


def _t_os_generations(limit: int = 10) -> dict:
    """Read: the newest `limit` system generations (`nh os info --json`)."""
    limit = max(1, min(int(limit or 10), 50))
    info, r = _os_info(TIMEOUTS["info"])
    if info is None:
        return r
    del r["stdout"]
    r["running_generation"] = info["running"]
    r["boot_generation"] = info["boot"]
    r["generations"] = info["generations"][:limit]
    return r


def _t_os_build(hostname: str = "") -> dict:
    """Build-only: compiles the system derivation, touches nothing (no root)."""
    err = _check_host(hostname)
    if err:
        return {"ok": False, "error": err}
    host = hostname or _default_host()
    args = [NH_BIN, "os", "build", f".#{host}", "--elevation-strategy=none"]
    r = _run(args, TIMEOUTS["build"])
    r["class"] = "build-only"
    return r


def _t_os_dryrun(hostname: str = "") -> dict:
    """Dry run: `nh os dry-activate` — build + preview the activation (which
    units would stop/reload/start) without applying or changing the boot
    default. `switch-to-configuration dry-activate` needs root, so the preview
    takes the gate like a mutation; it changes nothing and needs no `confirm`.
    """
    err = _check_host(hostname)
    if err:
        return {"ok": False, "error": err}
    host = hostname or _default_host()
    if not _gate_ok():
        return {
            "ok": False,
            "error": (
                "NH_ADMIN_GATE unset or not executable — the activation "
                "preview needs root. Use os_build for a build-only check."
            ),
        }
    args = [
        NH_BIN,
        "os",
        "dry-activate",
        f".#{host}",
        "--elevation-strategy",
        GATE,
    ]
    r = _run(args, TIMEOUTS["dry"])
    r["class"] = "dry-run"
    return r


def _t_search_packages(query: str, limit: int = 15) -> dict:
    """Read: live package search (search.nixos.org) via `nh search packages`."""
    limit = max(1, min(int(limit or 15), 50))
    r = _run(
        [NH_BIN, "search", "packages", query, "--limit", str(limit)],
        TIMEOUTS["search"],
    )
    r["class"] = "read"
    return r


def _t_search_options(query: str, limit: int = 15) -> dict:
    """Read: live option search (NixOS + home-manager) via `nh search options`."""
    limit = max(1, min(int(limit or 15), 50))
    r = _run(
        [NH_BIN, "search", "options", query, "--limit", str(limit)],
        TIMEOUTS["search"],
    )
    r["class"] = "read"
    return r


def _os_mutate(mode: str, hostname: str, confirm: bool, generation: int = 0) -> dict:
    """Shared path for os_switch / os_rollback.

    mode in {"switch", "rollback"}. Both REQUIRE:
      - allowlisted host
      - confirm=True
      - NH_ADMIN_GATE set + executable (else refusal, do NOT fall back)
    """
    err = _check_host(hostname)
    if err:
        return {"ok": False, "error": err}
    host = hostname or _default_host()
    if not confirm:
        return {
            "ok": False,
            "error": "confirm=true required for this mutating operation; "
            "show the user the dry-run (os_dryrun) first",
        }
    if not _gate_ok():
        return {
            "ok": False,
            "error": (
                "NH_ADMIN_GATE unset or not executable — this environment is "
                "configured read-only. No fallback to non-elevated mutation."
            ),
        }

    i_generation = int(generation or 0)
    if i_generation < 0:
        return {"ok": False, "error": "generation must be >= 0"}

    # The gate is the only elevation strategy; there is no fallback.
    common = ["--elevation-strategy", GATE]
    if mode == "switch":
        args = [NH_BIN, "os", "switch", f".#{host}", *common]
        timeout = TIMEOUTS["switch"]
    else:  # rollback
        if i_generation > 0:
            common = common + ["-t", str(i_generation)]
        args = [NH_BIN, "os", "rollback", *common]
        timeout = TIMEOUTS["rollback"]

    r = _run(args, timeout)
    r["class"] = "mutating"
    r["host"] = host
    return r


# ---------------------------------------------------------------------------
# server
# ---------------------------------------------------------------------------


def main() -> None:
    from mcp.server.mcpserver import MCPServer

    _log_err(f"imported mcp.server.mcpserver.MCPServer (host={_default_host()!r})")
    server = MCPServer("self-admin-mcp")

    @server.tool(
        name="os_status",
        title="NixOS flake self-admin status",
        description=(
            "Read-only status of the local NixOS flake: current vs latest "
            "system generation, git branch/dirty state, and which "
            "hosts/mutations this server may perform (allowlists + gate). "
            "Call this FIRST in a self-admin task."
        ),
    )
    def tool_os_status() -> dict:
        return _t_os_status()

    @server.tool(
        name="os_generations",
        title="List system generations",
        description="Read-only `nh os info`: system generations with dates, kernel and config revision.",
    )
    def tool_os_generations(limit: int = 10) -> dict:
        return _t_os_generations(limit)

    @server.tool(
        name="os_build",
        title="Build the system configuration (no activation)",
        description=(
            "Build-only: compiles the system derivation for the given host. "
            "Does NOT activate, does NOT touch the boot entry, needs no root. "
            "Safe to run any time; good as an evaluation check before os_switch."
        ),
    )
    def tool_os_build(hostname: str = "") -> dict:
        return _t_os_build(hostname)

    @server.tool(
        name="os_dryrun",
        title="Dry run of os switch (activation preview)",
        description=(
            "Runs `nh os dry-activate` — builds the configuration and previews "
            "the activation (planned unit stop/reload/start actions) WITHOUT "
            "applying or changing the boot default. The preview runs as root "
            "through the elevated gate and changes nothing, so it needs no "
            "confirm. ALWAYS run this before os_switch and show its output to "
            "the user."
        ),
    )
    def tool_os_dryrun(hostname: str = "") -> dict:
        return _t_os_dryrun(hostname)

    @server.tool(
        name="search_packages",
        title="Search NixOS packages (read-only)",
        description=(
            "Live package search against search.nixos.org (network). "
            "Use for hallucination-proof package discovery."
        ),
    )
    def tool_search_packages(query: str, limit: int = 15) -> dict:
        return _t_search_packages(query, limit)

    @server.tool(
        name="search_options",
        title="Search NixOS / home-manager options (read-only)",
        description=(
            "Live option search (NixOS + home-manager) against search.nixos.org. "
            "Use before touching a NixOS option path."
        ),
    )
    def tool_search_options(query: str, limit: int = 15) -> dict:
        return _t_search_options(query, limit)

    @server.tool(
        name="os_switch",
        title="Switch the NixOS configuration (MUTATING)",
        description=(
            "MUTATING: builds + activates the flake for the given host and "
            "sets the boot default. Requires confirm=true, an allowlisted "
            "host, and the elevated gate to be configured. ALWAYS run os_dryrun "
            "first and show its output to the user."
        ),
    )
    def tool_os_switch(hostname: str = "", confirm: bool = False) -> dict:
        return _os_mutate("switch", hostname, confirm)

    @server.tool(
        name="os_rollback",
        title="Roll back to a previous generation (MUTATING)",
        description=(
            "MUTATING (recovery path): activates a previous system generation. "
            "generation=0 means 'previous'. Requires confirm=true, allowlisted "
            "host, and the elevated gate. Use os_generations to pick a target."
        ),
    )
    def tool_os_rollback(hostname: str = "", generation: int = 0, confirm: bool = False) -> dict:
        return _os_mutate("rollback", hostname, confirm, generation)

    _log_err("self-admin-mcp ready (stdio)")
    server.run(transport="stdio")


if __name__ == "__main__":
    main()
