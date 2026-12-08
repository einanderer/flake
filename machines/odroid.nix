{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}:
let
  url = "http://localhost:8123";

  # Home Assistant needs a while to come up; start the browser only once the
  # frontend answers, otherwise the kiosk shows a connection error page.
  kiosk = pkgs.writeShellApplication {
    name = "kiosk";
    runtimeInputs = [
      pkgs.curl
      pkgs.chromium
    ];
    text = ''
      until curl --silent --fail --output /dev/null ${url}/manifest.json; do
        sleep 2
      done
      exec chromium --kiosk --no-first-run --noerrdialogs --ozone-platform=wayland ${url}
    '';
  };

  touch = pkgs.writers.writePython3Bin "vu7plus-touch" {
    libraries = [ pkgs.python3Packages.evdev ];
  } (builtins.readFile ./odroid-vu7plus-touch.py);
in
{
  imports = [ (modulesPath + "/installer/sd-card/sd-image.nix") ];

  system.stateVersion = "27.05";

  networking.hostName = "odroid";
  time.timeZone = "Europe/Berlin";

  # The options manpage would be built under emulation on every nixpkgs bump.
  documentation.nixos.enable = false;

  # The sd-image module pulls in linux-firmware (about 870 MiB). Nothing on
  # the board loads a blob from it, and the closure has to fit twice on the
  # eMMC during a nixpkgs bump.
  hardware.enableRedistributableFirmware = lib.mkForce false;

  boot = {
    loader.grub.enable = false;
    loader.generic-extlinux-compatible = {
      enable = true;
      configurationLimit = 5;
    };
    kernelParams = [
      "console=ttyAML0,115200n8"
      "console=tty0"
    ];
    kernelModules = [ "uinput" ];
    # The hub behind the four USB-A ports enumerates fine early in boot. Once
    # this driver loads it resets the hub, which then fails with "can't read
    # hub descriptor" and stays without ports (seen on 7.3.7).
    blacklistedKernelModules = [ "onboard_usb_dev" ];
  };

  # The display's touch controller is wired to the micro-USB port. Mainline
  # leaves that controller and its PHY disabled on the C2; host mode and the
  # supply are already described in the board's device tree.
  hardware.deviceTree = {
    filter = "meson-gxbb-odroidc2.dtb";
    overlays = [
      {
        name = "odroidc2-usb-otg-host";
        dtsText = ''
          /dts-v1/;
          /plugin/;
          / { compatible = "hardkernel,odroid-c2"; };
          &usb0_phy { status = "okay"; };
          &usb0 { status = "okay"; };
        '';
      }
    ];
  };

  # The panel sends vendor frames the kernel only exposes as hidraw; the
  # service turns them into a multitouch device (odroid-vu7plus-touch.py).
  services.udev.extraRules = ''
    SUBSYSTEM=="hidraw", ATTRS{idVendor}=="16b4", ATTRS{idProduct}=="0705", SYMLINK+="vu7plus_touch", TAG+="systemd", ENV{SYSTEMD_WANTS}+="vu7plus-touch.service"
  '';
  systemd.services.vu7plus-touch = {
    description = "ODROID-VU7 Plus touch panel";
    bindsTo = [ "dev-vu7plus_touch.device" ];
    after = [ "dev-vu7plus_touch.device" ];
    serviceConfig = {
      ExecStart = "${lib.getExe touch} /dev/vu7plus_touch";
      Restart = "on-failure";
      DevicePolicy = "closed";
      DeviceAllow = [
        "/dev/uinput rw"
        "char-hidraw r"
      ];
      NoNewPrivileges = true;
      PrivateNetwork = true;
      ProtectHome = true;
      ProtectSystem = "strict";
    };
  };

  sdImage = {
    compressImage = false;
    populateFirmwareCommands = "";
    populateRootCommands = ''
      mkdir -p ./files/boot
      ${config.boot.loader.generic-extlinux-compatible.populateCmd} -c ${config.system.build.toplevel} -d ./files/boot
    '';
    # Offsets from the ubootOdroidC2 flashing instructions; everything lands
    # in the gap before the first partition.
    postBuildCommands = ''
      dd if=${pkgs.ubootOdroidC2}/bl1.bin.hardkernel of=$img conv=fsync,notrunc bs=1 count=442
      dd if=${pkgs.ubootOdroidC2}/bl1.bin.hardkernel of=$img conv=fsync,notrunc bs=512 skip=1 seek=1
      dd if=${pkgs.ubootOdroidC2}/u-boot.gxbb of=$img conv=fsync,notrunc bs=512 seek=97
    '';
  };

  # The sd-image module takes the partition number from `lsblk -o MAJ:MIN`,
  # whose padded output sfdisk rejects, so the root partition would stay at
  # image size. Same steps, with the number read from PARTN.
  systemd.services.expand-root-partition = {
    path = [
      pkgs.util-linux
      pkgs.parted
      pkgs.e2fsprogs
    ];
    script = lib.mkForce ''
      rootPart=$(findmnt -n -o SOURCE /)
      bootDevice=$(lsblk -npo PKNAME "$rootPart")
      partNum=$(lsblk -no PARTN "$rootPart")

      echo ",+," | sfdisk -N"$partNum" --no-reread "$bootDevice"
      partprobe
      resize2fs "$rootPart"
    '';
  };

  services.home-assistant = {
    enable = true;
    extraComponents = [
      "default_config"
      "met"
      "shelly"
    ];
    config = {
      default_config = { };
      # The local display is logged in without a prompt; every other client
      # goes through the regular login.
      homeassistant.auth_providers = [
        {
          type = "trusted_networks";
          trusted_networks = [
            "127.0.0.1"
            "::1"
          ];
          allow_bypass_login = true;
        }
        { type = "homeassistant"; }
      ];
    };
  };
  networking.firewall.allowedTCPPorts = [ 8123 ];

  users.users.kiosk.isNormalUser = true;
  services.cage = {
    enable = true;
    user = "kiosk";
    program = lib.getExe kiosk;
    # Show the dashboard even when the touch panel is not detected.
    environment.WLR_LIBINPUT_NO_DEVICES = "1";
  };
  systemd.services."cage-tty1" = {
    after = [ "home-assistant.service" ];
    serviceConfig.Restart = "always";
  };
}
