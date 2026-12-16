{
  config,
  pkgs,
  ...
}:

{

  system.stateVersion = "25.05";

  hardware.firmware = [
    pkgs.linux-firmware
    pkgs.alsa-firmware
  ];

  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "ahci"
    "usbhid"
    "usb_storage"
    "sd_mod"
  ];
  boot.kernelParams = [ "acpi_enforce_resources=lax" ];
  boot.kernelModules = [
    "kvm-amd"
    "coretemp"
    "it87"
  ];
  # Out-of-tree it87: with the in-kernel driver the firmware keeps overriding SYS_FAN4 on the second chip (IT87952E).
  boot.extraModulePackages = [ config.boot.kernelPackages.it87 ];

  fileSystems."/" = {
    device = "/dev/disk/by-uuid/91848f23-e272-42ff-8120-5d052957a589";
    fsType = "ext4";
    # The LUKS passphrase prompt has no time limit of its own; the default 90 s here ended it in emergency mode.
    options = [ "x-systemd.device-timeout=0" ];
  };

  boot.initrd.luks.devices."luks-483d78a4-d8f1-431f-a4ae-41bee539ad16" = {
    device = "/dev/disk/by-uuid/483d78a4-d8f1-431f-a4ae-41bee539ad16";
    allowDiscards = true;
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/BAD7-EBB1";
    fsType = "vfat";
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };

  fileSystems."/games/fast" = {
    device = "/dev/disk/by-uuid/84135f66-7293-49fc-bb1a-0fdcccd45b04";
    fsType = "ext4";
    # nofail: a missing games disk must not stop the boot.
    options = [
      "noatime"
      "nofail"
    ];
  };

  fileSystems."/games/bulk" = {
    device = "/dev/disk/by-uuid/b4ae02c9-845d-42af-be13-f6f773489b19";
    fsType = "ext4";
    options = [
      "noatime"
      "nofail"
    ];
  };

  # /data: btrfs RAID1 over two LUKS devices. The key file lives on the encrypted root, so no second passphrase prompt.
  environment.etc.crypttab.text = ''
    data-a UUID=761d464d-65ac-47d4-ba76-20a2bcbf76d8 /var/lib/luks-keys/data.key luks,discard,nofail
    data-b UUID=31dce346-c993-4995-b54b-53fff3f9fb46 /var/lib/luks-keys/data.key luks,discard,nofail
  '';

  fileSystems."/data" = {
    device = "/dev/disk/by-uuid/16aaa40e-0df9-4011-a00a-9206796d8b41";
    fsType = "btrfs";
    options = [
      "noatime"
      "compress=zstd"
      "nofail"
    ];
  };

  services.btrfs.autoScrub = {
    enable = true;
    fileSystems = [ "/data" ];
  };

  # Snapshots of /data: 7 daily and 4 weekly, older ones are removed.
  services.snapper.configs.data = {
    SUBVOLUME = "/data";
    ALLOW_USERS = [ "anderer" ];
    SYNC_ACL = true;
    TIMELINE_CREATE = true;
    TIMELINE_CLEANUP = true;
    TIMELINE_LIMIT_HOURLY = 0;
    TIMELINE_LIMIT_DAILY = 7;
    TIMELINE_LIMIT_WEEKLY = 4;
    TIMELINE_LIMIT_MONTHLY = 0;
    TIMELINE_LIMIT_YEARLY = 0;
  };

  networking.hostName = "amateur";

  anderer.profiles.workstation.enable = true;
  anderer.profiles.workstationDesktop.enable = true;

  # Self-administration through the MCP server; only this host runs an agent.
  anderer.security.nhAdminGate.enable = true;
  anderer.mcp.selfAdminMcp.enable = true;

  programs.coolercontrol.enable = true;
  services.lact.enable = true;

  home-manager.sharedModules = [
    {
      programs.waybar.settings.mainBar.temperature = {
        hwmon-path-abs = "/sys/devices/pci0000:00/0000:00:18.3/hwmon";
        input-filename = "temp1_input";
        warning-threshold = 80;
        critical-threshold = 90;
      };
    }
  ];

  environment.systemPackages = with pkgs; [
    llmfit
    amdgpu_top
    #taskwarrior3
    hardinfo2
    liquidctl
    qpwgraph
    openscad-unstable
    element-desktop
    legcord
    kdePackages.qtsvg
    kdePackages.dolphin
  ];

  anderer.hardware.cpu.amd = true;
  anderer.hardware.gpu.amd = true;

  anderer.os.workstation = {
    ai = true;
    libvirt = true;
    offloadBuilds = false;
    ytdlVideoCodec = "av01";
    ytdlMaxRes = 2160;
    gaming = {
      enable = true;
      streaming.enable = true;
      extraPackages = with pkgs; [
        dosbox-x
        ryubing
      ];
    };
  };
}
