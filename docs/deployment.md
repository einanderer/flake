# Deployment

How a configuration gets from this repo onto a host. Who may run what is in
[AGENTS.md](../AGENTS.md); the MCP server and its gate are specified in
[mcp-self-admin.md](./mcp-self-admin.md).

## What is deployed

`machines/default.nix` defines six `nixosConfigurations`: `amateur`,
`trolllollo`, `bettenlager`, `tentacle`, `odroid` and `server` (inactive).
Each one is `nixosModules.all` (every module under `nixos/modules/`) plus
`machines/<host>.nix`. Modules are always imported; a host switches them on
through `anderer.*` options.

Flakes evaluate tracked files only. A new file needs `git add` before any
build sees it. Changes to tracked files count without a commit.

## Paths

| Host | Who | Command | Elevation |
| :--- | :--- | :--- | :--- |
| `amateur`, `trolllollo` | agent, on the host | MCP tools `os_status` → `os_dryrun` → `os_switch` | `nh-admin-gate`, no password |
| `amateur`, `trolllollo` | human, on the host | `nh os switch .` | `sudo`, password prompt |
| `trolllollo`, `bettenlager`, `tentacle`, `odroid` | human, on `amateur` | `nh os switch .#<host> --target-host <host>` | `sudo` on the target, password asked locally |
| `server` | nobody | not deployed | |

A local deploy starts in `/home/anderer/flake` on the host itself, a remote
one in the same directory on `amateur`. `nh` (nix-community/nh) replaces
`nixos-rebuild`. It is installed on workstations only (`programs.nh.enable`
in `nixos/modules/workstation/programs.nix`), so `tentacle` has no `nh` and
is only ever a target.

## Local switch (`amateur`, `trolllollo`)

`nh os switch` (checked against nh 4.5.2):

1. Evaluates and builds the system as the calling user.
2. Prints the package diff against `/run/current-system`.
3. Checks the closure, elevates once and re-runs its own binary as
   `nh __privileged <JSON op>`. As root:
   1. `switch-to-configuration test` activates the new system.
   2. `nix build --no-link --profile /nix/var/nix/profiles/system <system>`
      creates the new generation.
   3. `switch-to-configuration boot` writes the boot entry.

If 3.1 fails, nh stops there: no new generation, no boot entry. Units that
were already restarted stay on the new configuration until the next switch or
reboot.

Agent and human differ only in the elevation program of step 3: the MCP
server passes `--elevation-strategy <gate>`, a human gets `sudo` and its
password prompt.

The other commands stop earlier:

- `os_build` / `nh os build` ends after step 2. It leaves a `result` symlink
  in the flake directory (git-ignored), which is a GC root for that build.
- `os_dryrun` / `nh os dry-activate` runs steps 1 and 2, then elevates like
  step 3 and runs `switch-to-configuration dry-activate` as root: it lists
  the units that would stop, start or restart and changes nothing.
- `nh os switch --dry` ends after step 2 and shows no unit plan.

## Rollback

`os_rollback` / `nh os rollback [-t <generation>]`, as root: point
`/nix/var/nix/profiles/system` at `system-<N>-link`, then
`switch-to-configuration switch`. If that activation fails, nh points the
profile back.

`os_generations` / `nh os info` lists what exists. Two settings limit how far
back that reaches:

- `nix.gc` runs weekly with `--delete-older-than 7d`
  (`nixos/modules/core.nix`). A generation that was replaced more than seven
  days ago is gone after the next run.
- `boot.loader.systemd-boot.configurationLimit = 10`: the boot menu of the
  workstations offers the ten newest generations.

A host that no longer boots or has lost its network is recovered from the
boot menu. `tentacle` has no local console; use the Hetzner web console.

## Remote switch (`trolllollo`, `bettenlager`, `tentacle`, `odroid`)

Humans only. nh asks for the remote `sudo` password on the local terminal, so
this needs a TTY.

```sh
nh os dry-activate .#<host> --target-host <host>   # preview
nh os switch .#<host> --target-host <host>
```

1. Open an ssh connection to the target; an unreachable target fails here,
   before the build. `~/.ssh/config` on `amateur` maps the host names:
   `tentacle` by public DNS, the notebooks by LAN address, `ext_trolllollo`
   for `trolllollo` through `ttvpn`. User is `anderer`, key
   `deployment_ed25519`. That key is authorized for `anderer` and `root` on
   every host (`nixos/modules/home.nix`, `nixos/modules/core.nix`).
   `odroid` has no entry there: it gets its address by DHCP, so pass the
   name or address the router assigned.
2. Evaluate and build on `amateur`.
3. Copy the closure into the target's store over that connection.
4. Print the diff and check the closure on the target.
5. Ask for the `sudo` password of `anderer` on the target (its hash is
   `anderer-password` in `secrets.yaml`), then run over ssh, each through
   `sudo`:
   1. `switch-to-configuration switch`
   2. `nix-env --profile /nix/var/nix/profiles/system --set <system>`
   3. `switch-to-configuration boot`

Unlike the local case, 5.1 is a full `switch`: `switch-to-configuration`
runs the boot loader installer first and activates afterwards. If the
activation fails, nh stops before 5.2. The profile is unchanged, but the
boot loader has already been rewritten for a system that is no generation:
GRUB on `tentacle` then boots the new system by default, systemd-boot on the
notebooks falls back to its newest existing entry. Fix the cause and switch
again before the next reboot. `nh os boot` instead of `switch` skips 5.1;
the change takes effect at the next boot.

The notebooks are reachable only while they are running and in the home
network (`trolllollo` also through `ttvpn`).

`tentacle` is the VPN hub and is reached only by ssh on its public address.
Run `dry-activate` first. A change that breaks ssh or the firewall
(`nixos/modules/network/tentacle-edge.nix`) has to be repaired through the
Hetzner web console.

The MCP server does none of this; see "Remote operation" in
[mcp-self-admin.md](./mcp-self-admin.md).

## Builds

- Substituter: `cache.nixos.org` only.
- The notebooks have `distributedBuilds = true` with one build machine,
  `ssh-ng://nix-build@10.0.0.50` (`nixos/modules/workstation/nix.nix`,
  option `anderer.os.workstation.offloadBuilds`, default `true`).
  `10.0.0.50` is `amateur`, which sets the option to `false` and builds
  locally. The notebooks offload builds to it while they are in the home
  network; Nix builds locally when the builder is unreachable. The user
  `nix-build` exists on every host (`nixos/modules/core.nix`).
- `odroid` is `aarch64-linux`. `amateur` builds it under binfmt emulation
  (`boot.binfmt.emulatedSystems` in `nixos/modules/workstation/boot.nix`).
  Most of its closure comes from the substituter; Home Assistant is built
  locally, because the selected components change its derivation.
- CI (`.github/workflows/check.yaml`) runs the flake checks `treefmt` and
  `pre-commit`. It builds no host. `nix flake check --no-build` evaluates all
  six configurations locally.

## Secrets at activation

sops-nix decrypts during activation with the host's own key
(`sops.age.sshKeyPaths` is `/etc/ssh/ssh_host_ed25519_key`). A host can only
decrypt a file whose rule in `.sops.yaml` lists its age key. Shared secrets
(`anderer-password`, `smb-secrets`, `wifi`) are in `secrets.yaml`; `tentacle`
and `trolllollo` have their own file under `secrets/`. Adding a host or a key:
AGENTS.md, "Secrets Management".

## Version string

`nixos-version` ends in `.<nixpkgs shortRev>-<repo rev>`
(`nixos/modules/core.nix`). The repo part is the first eight characters of
the commit, or `dirty` when the tree had uncommitted changes at build time. A
change that is switched first and committed afterwards therefore runs as
`dirty` until the next switch.

## Boot loader

- Workstations: systemd-boot (`nixos/modules/profiles/workstation-base.nix`).
- `tentacle`: GRUB on `/dev/sda`, BIOS.
- `odroid`: U-Boot with extlinux
  (`boot.loader.generic-extlinux-compatible`), five generations in the menu.
  U-Boot itself is only written by the first install; a switch does not
  update it.
- Secure Boot (`anderer.secureboot`, Lanzaboote) is off on every host.

## First install

`amateur`, the notebooks and `tentacle`: not covered by this repo.
`nixos-anywhere` is in the dev shell and the disko module is imported, but no
host defines a disko layout; these hosts mount by UUID from a manual
installation.

### `odroid`

`odroid` is installed by writing an image to its eMMC module, which is
attached to `amateur` through a USB adapter. `machines/odroid.nix` imports
the NixOS `sd-image` module: the image holds the complete system and U-Boot
for the C2 in the gap before the first partition. On first boot the root
partition (label `NIXOS_SD`) grows to the size of the module.

1. Build the image; it ends up in `result/sd-image/`:

   ```sh
   nix build .#nixosConfigurations.odroid.config.system.build.sdImage
   ```

2. Write it to the module. This needs `sudo`, so a human runs it:

   ```sh
   sudo dd if=result/sd-image/<image>.img of=/dev/<module> bs=4M oflag=direct conv=fsync status=progress
   ```

3. Before the first boot, mount the root partition and copy the SSH host
   key pair to `etc/ssh/ssh_host_ed25519_key` (mode `600`) and
   `etc/ssh/ssh_host_ed25519_key.pub`. Its age key is the `odroid` entry in
   `.sops.yaml`. With any other key the host cannot decrypt
   `anderer-password`, and `anderer` has no password for `sudo`.

The private host key is not in this repo; after the install it exists only
on the device. To reinstall, copy it from the running device first, or
generate a new one and enroll it (AGENTS.md, "Secrets Management").

Home Assistant keeps its users, devices and dashboards in `/var/lib/hass`
on the device. They are set up in its web interface and are not part of this
repo; writing a new image removes them.

## USB-A ports on `odroid`

The hub behind the four USB-A ports suspends as soon as nothing is attached,
and plugging a device in does not wake it: the device stays undetected. Plug
it in first, then wake the hub with any USB query:

```sh
ssh anderer@odroid.lan lsusb
```

The device stays attached until it is unplugged; the next one needs the same
call. The display's touch panel is on the micro-USB port and is not
affected.
