#!@BASH@/bin/bash
# nh-admin-gate — OS-level gate for `nh` self-admin mutations (layer 3 of the
# MCP self-admin security; see docs/mcp-self-admin.md).
#
# The MCP server drives nh as:
#     nh os switch|dry-activate .#<host> --elevation-strategy <path of this script>
#     nh os rollback [-t <gen>] --elevation-strategy <path of this script>
# nh then invokes THIS script (as the unprivileged user) as
#     nh-admin-gate env USER=... LOCALE_ARCHIVE=... PATH=... NIX_PATH=...
#         <NH>/bin/nh __privileged <JSON op>
# with <JSON op> = {"log_level":...,"op":{"<op>":{...}}} and <op> in
# {NixosActivate, NixosRollback}. Nothing else is accepted.
#
# The gate checks the env keys, the nh path, every field of the op and the
# name of the system derivation (`nixos-system-<this host>-*`). It then
# re-executes itself via `sudo -n` (the NOPASSWD sudoers rule names the stable
# path /run/current-system/sw/bin/nh-admin-gate) and, as root, execs the
# command in a fixed environment: the caller's env values are dropped.
#
# Nothing is looked up through the caller's PATH: this script uses store
# paths, and nh gets a fixed PATH as root.
set -euo pipefail

NIX=@NIX@/bin/nix
JQ=@JQ@/bin/jq
ENV=@ENV@/bin/env
READLINK=@READLINK@/bin/readlink
SUDO=/run/wrappers/bin/sudo
NH_LINK=/run/current-system/sw/bin/nh

# A store object, /nix/store/<hash>-<name>, without further path components.
STORE_RE='/nix/store/[0-9a-z]{32}-[A-Za-z0-9+._?=-]+'
PROFILE_RE='^/nix/var/nix/profiles/system-[0-9]+-link$'

read -r HOST </proc/sys/kernel/hostname
AUDIT() { printf '[nh-admin-gate] %s\n' "$*" >&2; }

[ "$#" -ge 3 ] || { AUDIT "REJECT: too few arguments"; exit 1; }
[ "$1" = "env" ] || { AUDIT "REJECT: argv[1]='$1' != 'env'"; exit 1; }

# --- split: env KEY=VALUE... <prog> <args...> --------------------------------
shift
ASGS=()
prog=""
ARGS=()
for a in "$@"; do
  if [ -z "$prog" ]; then
    if [[ "$a" == *"="* && "${a%%=*}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
      ASGS+=("$a")
    else
      [ "$a" = "" ] && { AUDIT "REJECT: empty argument"; exit 1; }
      prog="$a"
    fi
  else
    ARGS+=("$a")
  fi
done
[ -n "$prog" ] || { AUDIT "REJECT: no program in argv"; exit 1; }

# --- validate env assignments (allowlist) -------------------------------------
keylist=""
for a in "${ASGS[@]}"; do
  k="${a%%=*}"
  case "$k" in
    USER|LOCALE_ARCHIVE|PATH|NIX_PATH) : ;;
    *) AUDIT "REJECT: disallowed env key '$k'"; exit 1 ;;
  esac
  keylist="${keylist}${k},"
done
AUDIT "env keys (${#ASGS[@]}): ${keylist%?}"

# --- validate program -----------------------------------------------------------
# Accept exactly: <nh of the running system> __privileged <JSON op>. nh
# re-invokes its own store path, which is what the stable link resolves to.
nh_real=$("$READLINK" -f "$NH_LINK" 2>/dev/null || true)
[ -n "$nh_real" ] && [ "$prog" = "$nh_real" ] || { AUDIT "REJECT: program '$prog' is not the system nh '$nh_real'"; exit 1; }
[ "${#ARGS[@]}" -eq 2 ] || { AUDIT "REJECT: nh argv arity ${#ARGS[@]} != 2"; exit 1; }
[ "${ARGS[0]}" = "__privileged" ] || { AUDIT "REJECT: nh argv[0] '${ARGS[0]}' != '__privileged'"; exit 1; }
opjson="${ARGS[1]}"
jget() { printf '%s' "$opjson" | "$JQ" -r "$1" 2>/dev/null || true; }

# The store path must belong to a derivation named `nixos-system-<this host>-*`
# (a name check). `nix derivation show <path>` answers
# {"derivations":{"<drv-basename>.drv":{...}}} — take that key and re-assemble
# the full drv store path.
check_system_drv() {
  local drvkey drv
  drvkey=$("$NIX" derivation show "$1" 2>/dev/null | "$JQ" -r '(.derivations | keys | .[0]) // empty' 2>/dev/null || true)
  drv="/nix/store/${drvkey}"
  case "$drv" in
    /nix/store/*-nixos-system-"$HOST"-*) AUDIT "drv ok: $drv" ;;
    *) AUDIT "REJECT: '$1' is not a nixos-system-$HOST derivation (drv='$drv')"; exit 1 ;;
  esac
}

# --- validate the op field by field ---------------------------------------------
# The op is the only description of what gets activated.
opname=$(jget '(.op | keys | .[0]) // empty')
case "$opname" in
  NixosActivate)
    action=$(jget '.op.NixosActivate.action // empty')
    case "$action" in
      Switch|DryActivate) : ;;
      *) AUDIT "REJECT: NixosActivate action '$action' not allowed"; exit 1 ;;
    esac
    [ "$(jget '.op.NixosActivate.install_bootloader')" = "false" ] || { AUDIT "REJECT: install_bootloader must be false"; exit 1; }
    [ "$(jget '.op.NixosActivate.continue_on_activation_failure')" = "false" ] || { AUDIT "REJECT: continue_on_activation_failure must be false"; exit 1; }
    [ "$(jget '.op.NixosActivate.nix_args | length // 0')" -eq 0 ] || { AUDIT "REJECT: NixosActivate nix_args must be empty"; exit 1; }
    system=$(jget '.op.NixosActivate.system // empty')
    s2c=$(jget '.op.NixosActivate.switch_to_configuration // empty')
    [ -n "$system" ] && [ -n "$s2c" ] || { AUDIT "REJECT: NixosActivate missing system/switch_to_configuration"; exit 1; }
    [[ "$system" =~ ^${STORE_RE}$ ]] || { AUDIT "REJECT: system '$system' is not a store path"; exit 1; }
    [ "$s2c" = "$system/bin/switch-to-configuration" ] || { AUDIT "REJECT: s2c '${s2c}' != '<system>/bin/switch-to-configuration'"; exit 1; }
    check_system_drv "$system"
    AUDIT "nh NixosActivate ok: action=$action systemd_run=$(jget '.op.NixosActivate.systemd_run // empty')"
    ;;
  NixosRollback)
    tp=$(jget '.op.NixosRollback.target_profile // empty')
    pp=$(jget '.op.NixosRollback.previous_profile // empty')
    s2c=$(jget '.op.NixosRollback.switch_to_configuration // empty')
    [[ "$tp" =~ $PROFILE_RE ]] || { AUDIT "REJECT: target_profile '$tp' is not a system-<gen>-link profile"; exit 1; }
    [ -L "$tp" ] || { AUDIT "REJECT: target_profile '$tp' does not exist"; exit 1; }
    # nh points the system profile back at previous_profile when the rollback
    # activation fails; it sends a system-<gen>-link or nothing.
    if [ -n "$pp" ]; then
      [[ "$pp" =~ $PROFILE_RE ]] || { AUDIT "REJECT: previous_profile '$pp' is not a system-<gen>-link profile"; exit 1; }
      [ -L "$pp" ] || { AUDIT "REJECT: previous_profile '$pp' does not exist"; exit 1; }
    fi
    tpr=$("$READLINK" "$tp")
    [[ "$tpr" =~ ^${STORE_RE}$ ]] || { AUDIT "REJECT: target_profile '$tp' does not resolve to a store path"; exit 1; }
    [ "$s2c" = "$tp/bin/switch-to-configuration" ] || { AUDIT "REJECT: s2c '${s2c}' != '<target_profile>/bin/switch-to-configuration'"; exit 1; }
    check_system_drv "$tpr"
    AUDIT "nh NixosRollback ok: target=$tp previous=${pp:-none}"
    ;;
  *) AUDIT "REJECT: unknown nh op '${opname}'"; exit 1 ;;
esac

# --- elevate (re-exec self via sudo) or run as root --------------------------------
# `sudo -n` never prompts: the NOPASSWD rule (nixos/modules/default/
# nh-admin-gate.nix) names /run/current-system/sw/bin/nh-admin-gate.
# $0 is the path nh invoked us with (NH_ADMIN_GATE, that same stable path);
# the re-executed copy re-runs this whole script as root and hits the
# env-exec below.
if [ "$EUID" -ne 0 ]; then
  AUDIT "re-exec via sudo (euid=$EUID)"
  exec "$SUDO" -n "$0" env "$@"
fi

# --- run as root: exec the validated command in a fixed environment ---------------
# The caller's values are dropped. nh resolves systemd-run, nix and ln through
# PATH as root, so PATH must not come from the caller.
exec "$ENV" -i \
  PATH=/run/current-system/sw/bin \
  LOCALE_ARCHIVE=/run/current-system/sw/lib/locale/locale-archive \
  HOME=/root USER=root \
  "$prog" "${ARGS[@]}"
