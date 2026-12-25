{
  lib,
  config,
  osConfig,
  pkgs,
  ...
}:
let
  systemdPackage = osConfig.systemd.package or pkgs.systemd;
in
{
  options.anderer.home.workstation.swaylock = lib.mkOption {
    type = lib.types.bool;
    default = config.anderer.home.workstation.sway;
  };

  config = lib.mkIf config.anderer.home.workstation.swaylock {
    services.systemd-lock-handler.enable = true;

    programs.swaylock.enable = true;

    systemd.user.services.swayidle.Install.WantedBy = [
      "sway-session.target"
    ];

    services.swayidle =
      let
        swaymsg = lib.getExe' pkgs.sway "swaymsg";
        # Two active outputs with different timings pin the GPU memory clock at
        # its maximum, and DPMS standby on both does not release it. With a
        # single output left it drops, so all active outputs but one are
        # disabled before the remaining one goes to standby.
        idleOutputs = pkgs.writers.writeBash "sway-idle-outputs" ''
          state="$XDG_RUNTIME_DIR/sway-idle-outputs"
          case "$1" in
            off)
              ${swaymsg} -t get_outputs \
                | ${lib.getExe pkgs.jq} -r '[.[] | select(.active)][1:][].name' >> "$state"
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
      in
      {
        enable = true;
        systemdTargets = [ "wayland-session@sway.target" ];
        timeouts = [
          {
            timeout = 120;
            command = "${lib.getExe' systemdPackage "loginctl"} lock-session";
          }
          {
            timeout = 180;
            command = "${idleOutputs} off";
            resumeCommand = "${idleOutputs} on";
          }
        ];
      };

    systemd.user.services.swaylock = {
      Unit = {
        Description = "wayland screen locker";
        PartOf = [ "lock.target" ];
        After = [ "lock.target" ];
        OnSuccess = [ "unlock.target" ];
        # lock.target is reached in every session; other sessions bring their
        # own locker.
        ConditionEnvironment = [
          "WAYLAND_DISPLAY"
          "XDG_CURRENT_DESKTOP=sway"
        ];
      };
      Service = {
        Type = "forking";
        ExecStart = "${lib.getExe pkgs.swaylock} -f";
        Restart = "on-failure";
        RestartSec = 0;
      };
      Install.WantedBy = [ "lock.target" ];
    };
  };
}
