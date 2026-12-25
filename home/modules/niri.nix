{
  osConfig,
  config,
  lib,
  pkgs,
  ...
}:
let
  colors = config.lib.stylix.colors.withHashtag;
  terminal = lib.getExe config.anderer.home.workstation.terminal.default;

  noctalia = args: {
    spawn = [
      "noctalia"
      "msg"
    ]
    ++ args;
  };
  whenLocked = action: action // { _props.allow-when-locked = true; };
  cooldown = action: action // { _props.cooldown-ms = 150; };

  # Left and right act on columns, up and down on the windows of a column.
  directions = [
    {
      keys = [
        "Left"
        "H"
      ];
      dir = "left";
      unit = "column";
    }
    {
      keys = [
        "Down"
        "J"
      ];
      dir = "down";
      unit = "window";
    }
    {
      keys = [
        "Up"
        "K"
      ];
      dir = "up";
      unit = "window";
    }
    {
      keys = [
        "Right"
        "L"
      ];
      dir = "right";
      unit = "column";
    }
  ];
  perDirection =
    mods: action:
    lib.listToAttrs (
      lib.concatMap (
        d: map (key: lib.nameValuePair "${mods}+${key}" { ${action d} = { }; }) d.keys
      ) directions
    );
  perWorkspace =
    mods: action:
    lib.listToAttrs (
      lib.genList (i: lib.nameValuePair "${mods}+${toString (i + 1)}" { ${action} = i + 1; }) 9
    );

  binds =
    perDirection "Mod" (d: "focus-${d.unit}-${d.dir}")
    // perDirection "Mod+Shift" (d: "move-${d.unit}-${d.dir}")
    // perDirection "Mod+Ctrl" (d: "focus-monitor-${d.dir}")
    // perDirection "Mod+Shift+Ctrl" (d: "move-column-to-monitor-${d.dir}")
    // perDirection "Mod+Shift+Alt" (d: "move-workspace-to-monitor-${d.dir}")
    // perWorkspace "Mod" "focus-workspace"
    // perWorkspace "Mod+Shift" "move-column-to-workspace"
    // {
      "Mod+Shift+Slash".show-hotkey-overlay = { };

      "Mod+Return".spawn = terminal;
      "Mod+T".spawn = terminal;
      "Mod+D" = noctalia [
        "panel-open"
        "launcher"
      ];
      "Mod+Space" = noctalia [
        "panel-toggle"
        "launcher"
      ];
      "Mod+S" = noctalia [
        "panel-toggle"
        "control-center"
      ];
      "Mod+P".spawn = lib.getExe pkgs.tessen;
      "Mod+Shift+D".spawn = lib.getExe pkgs.emoji-picker;
      "Mod+Shift+E".spawn = "wleave";

      "Mod+Alt+L" = noctalia [
        "session"
        "lock"
      ];
      "Mod+E" = noctalia [
        "session"
        "lock"
      ];
      "Ctrl+Alt+Delete".quit = { };

      XF86AudioRaiseVolume = whenLocked (noctalia [ "volume-up" ]);
      XF86AudioLowerVolume = whenLocked (noctalia [ "volume-down" ]);
      XF86AudioMute = whenLocked (noctalia [ "volume-mute" ]);
      "Mod+XF86AudioRaiseVolume" = whenLocked (noctalia [ "mic-volume-up" ]);
      "Mod+XF86AudioLowerVolume" = whenLocked (noctalia [ "mic-volume-down" ]);
      "Mod+XF86AudioMute" = whenLocked (noctalia [ "mic-mute" ]);
      XF86AudioMicMute = whenLocked (noctalia [ "mic-mute" ]);
      XF86MonBrightnessUp = noctalia [ "brightness-up" ];
      XF86MonBrightnessDown = noctalia [ "brightness-down" ];

      "Mod+Q".close-window = { };
      "Mod+Shift+Q".close-window = { };

      "Mod+Home".focus-column-first = { };
      "Mod+End".focus-column-last = { };
      "Mod+Shift+Home".move-column-to-first = { };
      "Mod+Shift+End".move-column-to-last = { };

      "Mod+Page_Down".focus-workspace-down = { };
      "Mod+Page_Up".focus-workspace-up = { };
      "Mod+U".focus-workspace-down = { };
      "Mod+I".focus-workspace-up = { };
      "Mod+Ctrl+Page_Down".move-column-to-workspace-down = { };
      "Mod+Ctrl+Page_Up".move-column-to-workspace-up = { };
      "Mod+Ctrl+U".move-column-to-workspace-down = { };
      "Mod+Ctrl+I".move-column-to-workspace-up = { };
      "Mod+Shift+Page_Down".move-workspace-down = { };
      "Mod+Shift+Page_Up".move-workspace-up = { };
      "Mod+Shift+U".move-workspace-down = { };
      "Mod+Shift+I".move-workspace-up = { };

      "Mod+WheelScrollDown" = cooldown { focus-workspace-down = { }; };
      "Mod+WheelScrollUp" = cooldown { focus-workspace-up = { }; };
      "Mod+Ctrl+WheelScrollDown" = cooldown { move-column-to-workspace-down = { }; };
      "Mod+Ctrl+WheelScrollUp" = cooldown { move-column-to-workspace-up = { }; };
      "Mod+WheelScrollRight".focus-column-right = { };
      "Mod+WheelScrollLeft".focus-column-left = { };
      "Mod+Ctrl+WheelScrollRight".move-column-right = { };
      "Mod+Ctrl+WheelScrollLeft".move-column-left = { };
      "Mod+Shift+WheelScrollDown".focus-column-right = { };
      "Mod+Shift+WheelScrollUp".focus-column-left = { };
      "Mod+Ctrl+Shift+WheelScrollDown".move-column-right = { };
      "Mod+Ctrl+Shift+WheelScrollUp".move-column-left = { };

      "Mod+Tab".toggle-overview = { };
      # Caps Lock is the compose key.
      "Mod+Multi_key".focus-workspace-previous = { };

      "Mod+BracketLeft".consume-or-expel-window-left = { };
      "Mod+BracketRight".consume-or-expel-window-right = { };
      "Mod+Comma".consume-window-into-column = { };
      "Mod+Period".expel-window-from-column = { };

      "Mod+R".switch-preset-column-width = { };
      "Mod+Shift+R".switch-preset-window-height = { };
      "Mod+Ctrl+R".reset-window-height = { };
      "Mod+F".maximize-column = { };
      "Mod+Shift+F".fullscreen-window = { };
      "Mod+Ctrl+Shift+F".toggle-windowed-fullscreen = { };
      "Mod+Ctrl+F".expand-column-to-available-width = { };
      "Mod+C".center-column = { };

      "Mod+Ctrl+C".set-dynamic-cast-window = { };
      "Mod+Alt+C".set-dynamic-cast-monitor = { };
      "Mod+Shift+C".clear-dynamic-cast-target = { };

      "Mod+Minus".set-column-width = "-5%";
      "Mod+Equal".set-column-width = "+5%";
      "Mod+Shift+Minus".set-window-height = "-5%";
      "Mod+Shift+Equal".set-window-height = "+5%";

      "Mod+V".toggle-window-floating = { };
      "Mod+Shift+V".switch-focus-between-floating-and-tiling = { };
      "Mod+W".toggle-column-tabbed-display = { };

      "Print".screenshot = { };
      "Mod+Ctrl+Home".screenshot = { };
      "Ctrl+Print".screenshot-screen = { };
      "Alt+Print".screenshot-window = { };

      "Mod+Escape" = {
        _props.allow-inhibiting = false;
        toggle-keyboard-shortcuts-inhibit = { };
      };

      "Mod+Shift+P".power-off-monitors = { };
    };

  floating = matches: {
    window-rule._children = map (m: { match._props = m; }) matches ++ [ { open-floating = true; } ];
  };
in
{
  options.anderer.home.workstation.niri = lib.mkOption {
    type = lib.types.bool;
    default = osConfig.programs.niri.enable;
  };

  config = lib.mkIf config.anderer.home.workstation.niri {
    wayland.windowManager.niri = {
      enable = true;
      # The NixOS module installs the session units and the portals.
      systemd.enable = false;
      portalPackage = null;

      settings = {
        input = {
          keyboard = {
            xkb = {
              layout = "eu";
              options = "compose:caps";
            };
            repeat-delay = 400;
            repeat-rate = 40;
          };
          touchpad = {
            tap = { };
            dwt = { };
            dwtp = { };
            natural-scroll = { };
            accel-speed = 0.5;
            accel-profile = "adaptive";
          };
          trackpoint = {
            accel-speed = 0.8;
            accel-profile = "flat";
            middle-emulation = { };
          };
          # logind handles the power key, as in the sway session.
          disable-power-key-handling = { };
          warp-mouse-to-focus = { };
          focus-follows-mouse._props.max-scroll-amount = "33%";
          workspace-auto-back-and-forth = { };
        };

        layout = {
          gaps = 8;
          # The noctalia backdrop shows through in the overview.
          background-color = "transparent";
          center-focused-column = "never";
          preset-column-widths._children = map (proportion: { inherit proportion; }) [
            0.33333
            0.5
            0.66667
          ];
          preset-window-heights._children = map (proportion: { inherit proportion; }) [
            0.33333
            0.5
            0.66667
          ];
          default-column-width.proportion = 0.5;
          focus-ring.off = { };
          border = {
            width = 1;
            active-color = colors.base0D;
            inactive-color = colors.base03;
            urgent-color = colors.base08;
          };
          shadow = {
            on = { };
            softness = 20;
            spread = 5;
            offset._props = {
              x = 0;
              y = 0;
            };
            color = "#000c";
          };
        };

        environment = {
          QT_QPA_PLATFORM = "wayland";
          _JAVA_AWT_WM_NONREPARENTING = "1";
          EGL_PLATFORM = "wayland";
          NIXOS_OZONE_WL = "1";
        };

        cursor = {
          xcursor-theme = config.home.pointerCursor.name;
          xcursor-size = config.home.pointerCursor.size;
        };

        prefer-no-csd = { };
        screenshot-path = "~/Pictures/Screenshot %Y-%m-%d %H-%M-%S.png";
        hotkey-overlay.skip-at-startup = { };
        gestures.hot-corners.off = { };

        # Lets noctalia activate windows from notification actions.
        debug.honor-xdg-activation-with-invalid-serial = { };

        inherit binds;

        _children = [
          (floating [
            {
              app-id = "librewolf$";
              title = "^LibreWolf - (Choose User Profile|Sharing Indicator)$";
            }
            {
              app-id = "librewolf$";
              title = "^Extension:";
            }
            {
              app-id = "firefox$";
              title = "^Firefox - (Choose User Profile|Sharing Indicator)$";
            }
            { app-id = "^qemu$"; }
            { app-id = "^xdg-desktop-portal-gtk$"; }
            { app-id = ''^org\.keepassxc\.KeePassXC$''; }
          ])
          {
            window-rule = {
              match._props.app-id = ''^org\.keepassxc\.KeePassXC$'';
              block-out-from = "screencast";
            };
          }
          {
            window-rule = {
              geometry-corner-radius = 4;
              clip-to-geometry = true;
            };
          }
          {
            # The noctalia settings window.
            window-rule = {
              match._props.app-id = ''^dev\.noctalia\.Noctalia$'';
              open-floating = true;
              default-column-width.fixed = 1080;
              default-window-height.fixed = 920;
            };
          }
          {
            layer-rule = {
              match._props.namespace = "^noctalia-backdrop";
              place-within-backdrop = true;
            };
          }
        ];
      };
    };

    programs.noctalia = {
      enable = true;
      systemd.enable = true;
      settings = {
        audio.enable_sounds = false;
        backdrop.enabled = true;
        # Same timeouts as swayidle in the sway session.
        idle.behavior = {
          lock = {
            action = "lock";
            enabled = true;
            timeout = 120.0;
          };
          screen-off = {
            action = "screen_off";
            enabled = true;
            timeout = 180.0;
          };
        };
        shell = {
          launch_apps_as_systemd_services = true;
          niri_overview_type_to_launch_enabled = true;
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
      };
    };

    # The shell belongs to the niri session only; sway has waybar, fnott,
    # swayosd, wpaperd and swaylock.
    systemd.user.services.noctalia.Install.WantedBy = lib.mkForce [ "niri.service" ];
  };
}
