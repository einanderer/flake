{
  osConfig,
  config,
  lib,
  pkgs,
  ...
}:
let
  oscfg = osConfig.anderer.os.workstation;
in
{
  options.anderer.home.workstation.wayland = lib.mkOption {
    type = lib.types.bool;
    default = config.anderer.home.workstation.enable;
  };

  config = lib.mkIf config.anderer.home.workstation.wayland {
    home.packages = [
      pkgs.libnotify
      pkgs.wdisplays
      pkgs.swaybg
      pkgs.grim
      pkgs.slurp
      pkgs.waypipe
      pkgs.wev
      pkgs.wf-recorder
      pkgs.wl-clipboard
      pkgs.wl-mirror
      pkgs.wlr-randr
      pkgs.wtype
      pkgs.tessen
      pkgs.emoji-picker
      pkgs.bzmenu
      pkgs.shikane
    ];

    # Menu for tessen, the emoji picker and the screencast chooser.
    programs.fuzzel = {
      enable = true;
      settings = {
        main = {
          launch-prefix = "systemd-run --user --scope --slice=app";
          terminal = "${lib.getExe config.anderer.home.workstation.terminal.default} -e";
          dpi-aware = false;
          icon-theme = config.gtk.iconTheme.name;
          show-actions = true;
          use-bold = true;
        };
      };
    };

    systemd.user.services.shikane = {
      Unit = {
        X-Restart-Triggers = [ config.xdg.configFile."shikane/config.toml".source ];
      };
    };

    services.shikane = {
      enable = true;
      settings =
        let
          internalDisplay = [ "n=${oscfg.internalDisplay}" ];
          allOutputs = [ "n/HDMI-[A-Z]-[1-9]+" ];
          homeLeft = [
            "v=BNQ"
            "m=BenQ EL2870U"
            "s=38L05701SL0"
          ];
          homeRight = [
            "v=BNQ"
            "m=BenQ EX2780Q"
            "s=E7M05692019"
          ];
          homeTV = [
            "v=Samsung Electric Company"
            "m=SAMSUNG"
            "s=0x00000001"
          ];
          muccc1 = [
            "v=AOC"
            "m=U2790B"
            "s=0x0000579E"
          ];
          muccc2 = [
            "v=Dell Inc."
            "m=DELL U2713HM"
            "s=GK0KD2AC662L"
          ];
        in
        {
          profile = [
            {
              name = "homeBenQ28";
              output = [
                {
                  search = homeLeft;
                  enable = true;
                  position.x = 0;
                  position.y = 0;
                }
              ];
            }
            {
              name = "homeBenQ27";
              output = [
                {
                  search = homeRight;
                  enable = true;
                  position.x = 0;
                  position.y = 0;
                }
              ];
            }
            {
              name = "homeBenQAll";
              output = [
                {
                  search = homeLeft;
                  enable = true;
                  scale = 1.5;
                  position.x = 0;
                  position.y = 0;
                }
                {
                  search = homeRight;
                  enable = true;
                  position.x = 2560;
                  position.y = 0;
                }
              ];
            }
            {
              name = "homeTV";
              output = [
                {
                  search = homeLeft;
                  enable = true;
                  scale = 1.5;
                  position.x = 1920;
                  position.y = 0;
                }
                {
                  search = homeTV;
                  enable = true;
                  position.x = 0;
                  position.y = 0;
                }
              ];
            }

          ]
          ++ lib.optionals (oscfg.internalDisplay != null) [
            {
              name = "builtin-and-external-default";
              output = [
                {
                  search = allOutputs;
                  enable = true;
                  mode.width = 1920;
                  mode.height = 1080;
                  position.x = 0;
                  position.y = 0;
                }
                {
                  search = internalDisplay;
                  enable = true;
                  scale = lib.mkIf (!isNull oscfg.displayScale) oscfg.displayScale;
                  position.x = 1920;
                  position.y = 0;
                }
              ];
            }
            {
              name = "builtin-only";
              output = [
                {
                  search = internalDisplay;
                  enable = true;
                  scale = lib.mkIf (!isNull oscfg.displayScale) oscfg.displayScale;
                  position.x = 0;
                  position.y = 0;
                }
              ];
            }
            {
              name = "builtin-home";
              output = [
                {
                  search = homeLeft;
                  enable = true;
                  mode.width = 3840;
                  mode.height = 2160;
                  scale = 1.25;
                  position.x = 1920;
                  position.y = 0;
                }
                {
                  search = internalDisplay;
                  enable = true;
                  scale = lib.mkIf (!isNull oscfg.displayScale) oscfg.displayScale;
                  position.x = 0;
                  position.y = 0;
                }
              ];
            }
            {
              name = "muccc-hauptraum1";
              output = [
                {
                  search = muccc1;
                  enable = true;
                  position.x = 0;
                  position.y = 0;
                  mode.width = 2560;
                  mode.height = 1440;
                }
                {
                  search = internalDisplay;
                  enable = true;
                  position.x = 0;
                  position.y = 1440;
                  scale = lib.mkIf (!isNull oscfg.displayScale) oscfg.displayScale;
                }
              ];
            }
            {
              name = "muccc-hauptraum2";
              output = [
                {
                  search = muccc2;
                  enable = true;
                  position.x = 0;
                  position.y = 0;
                  mode.width = 2560;
                  mode.height = 1440;
                }
                {
                  search = internalDisplay;
                  enable = true;
                  position.x = 0;
                  position.y = 1440;
                  scale = lib.mkIf (!isNull oscfg.displayScale) oscfg.displayScale;
                }
              ];
            }
          ];
        };
    };

  };
}
