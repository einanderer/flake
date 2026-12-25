{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.anderer.os.workstation;
in
{
  config = lib.mkIf cfg.enable {
    services.greetd = {
      enable = true;
      settings.default_session.command = "${lib.getExe pkgs.tuigreet} --remember-session";
      useTextGreeter = true;
    };

    programs.uwsm = {
      enable = true;
      waylandCompositors = {
        sway = {
          prettyName = "Sway";
          comment = "Sway (UWSM)";
          binPath = "/run/current-system/sw/bin/sway";
        };
      };
    };

    xdg.portal = {
      config = {
        preferred = {
          default = [
            "gnome"
            "gtk"
          ];
          "org.freedesktop.impl.portal.Access" = "gtk";
          "org.freedesktop.impl.portal.FileChooser" = "gtk";
          "org.freedesktop.impl.portal.Notification" = "gtk";
        };
      };
      wlr = {
        enable = true;
        settings = {
          screencast = {
            max_fps = 30;
            chooser_type = "dmenu";
            chooser_cmd = "${lib.getExe pkgs.fuzzel} -d";
          };
        };
      };
    };

    security = {
      pam.services = {
        swaylock = { };
      };
    };

    programs.sway = {
      enable = true;
      extraPackages = [ ];
    };

    programs.niri = lib.mkIf cfg.niri {
      enable = true;
      # File chooser through the gtk portal, as in the sway session.
      useNautilus = false;
    };

    qt = {
      enable = true;
      platformTheme = "qt5ct";
      style = "adwaita-dark";
    };
  };
}
