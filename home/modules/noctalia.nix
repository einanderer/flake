{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  swaymsg = lib.getExe' pkgs.sway "swaymsg";
  jq = lib.getExe pkgs.jq;
  systemctl = lib.getExe' pkgs.systemd "systemctl";

  nixpkgsLock = (lib.importJSON ../../flake.lock).nodes.nixpkgs;

  # Two active outputs with different timings pin the GPU memory clock at
  # its maximum, and DPMS standby on both does not release it. With a
  # single output left it drops, so all active outputs but one are
  # disabled before the remaining one goes to standby.
  idleOutputs = pkgs.writers.writeBash "sway-idle-outputs" ''
    state="$XDG_RUNTIME_DIR/sway-idle-outputs"
    case "$1" in
      off)
        ${swaymsg} -t get_outputs \
          | ${jq} -r '[.[] | select(.active)][1:][].name' >> "$state"
        while read -r output; do
          ${swaymsg} output "$output" disable
        done < "$state"
        ${swaymsg} "output * dpms off"
        ;;
      on)
        while read -r output; do
          ${swaymsg} output "$output" enable
        done < "$state"
        rm "$state"
        ${swaymsg} "output * dpms on"
        ;;
    esac
  '';

  # Failed system and user units, as status lines for the script widget.
  failedUnits = pkgs.writers.writeBash "failed-units-status" ''
    while :; do
      {
        ${systemctl} list-units --state=failed --plain --no-legend
        ${systemctl} --user list-units --state=failed --plain --no-legend
      } | ${jq} -cRn '
        [inputs | split(" ")[0]] as $units
        | if $units == [] then { text: "✓" }
          else { text: "✗ \($units | length)", class: "error", tooltip: ($units | join("\n")) }
          end
      ' || exit
      sleep 10
    done
  '';

  # A bar widget of the plugin in static/noctalia-plugins: it shows the JSON
  # status lines its command prints.
  scriptWidget = settings: { type = "anderer/script:status"; } // settings;
in
{
  options.anderer.home.workstation.noctalia = lib.mkOption {
    type = lib.types.bool;
    default = config.anderer.home.workstation.sway;
  };

  config = lib.mkIf config.anderer.home.workstation.noctalia {
    programs.noctalia = {
      enable = true;
      systemd.enable = true;
      # Defaults only: changes made in the settings window are stored in
      # ~/.local/state/noctalia/settings.toml and win over these.
      settings = {
        audio.enable_sounds = false;
        bar.default.start = [
          "launcher"
          "wallpaper"
          "workspaces"
          "sway_mode"
          "caffeine"
          "privacy"
          "failed_units"
          "temp"
          "nixos_channel"
        ];
        idle.behavior = {
          lock = {
            action = "lock";
            enabled = true;
            timeout = 120.0;
          };
          screen-off = {
            action = "command";
            command = "${idleOutputs} off";
            resume_command = "${idleOutputs} on";
            enabled = true;
            timeout = 180.0;
          };
        };
        plugins = {
          enabled = [ "anderer/script" ];
          source = [
            {
              name = "official";
              kind = "git";
              location = "https://github.com/noctalia-dev/official-plugins";
              enabled = true;
            }
            {
              name = "community";
              kind = "git";
              location = "https://github.com/noctalia-dev/community-plugins";
              enabled = true;
            }
            {
              name = "flake";
              kind = "path";
              location = "${../../static/noctalia-plugins}";
              enabled = true;
            }
          ];
        };
        shell = {
          launch_apps_as_systemd_services = true;
          polkit_agent = true;
          # The wizard would store its answers on top of these settings.
          setup_wizard_enabled = false;
        };
        wallpaper = {
          directory = "${../../static/wallpapers}";
          automation = {
            enabled = true;
            interval_seconds = 300;
          };
        };
        widget = {
          sway_mode = scriptWidget {
            command = "${swaymsg} -t subscribe -m '[\"mode\"]' | ${jq} --unbuffered -c '{ text: (if .change == \"default\" then \"\" else .change end), class: \"error\" }'";
          };
          failed_units = scriptWidget {
            command = "${failedUnits}";
          };
          nixos_channel = scriptWidget {
            glyph = "snowflake";
            command = lib.escapeShellArgs [
              (lib.getExe inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.nixos-channel)
              nixpkgsLock.original.ref
              nixpkgsLock.locked.rev
              (toString nixpkgsLock.locked.lastModified)
            ];
          };
        };
      };
    };

    # The shell of the sway session, started by both of its entry points.
    systemd.user.services.noctalia.Install.WantedBy = lib.mkForce [
      "wayland-session@sway.target"
      "sway-session.target"
    ];
  };
}
